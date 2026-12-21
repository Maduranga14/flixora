package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"regexp"
	"strings"
	"syscall"
	"time"
)

const (
	DefaultTimeout          = 8 * time.Second
	DefaultMaxRedirects     = 3
	DefaultMaxResponseBytes = 64 * 1024
)

var (
	blockedSuffixRe = regexp.MustCompile(`(?i)\.(localhost|local|internal|arpa|home|lan|corp)$`)
	hexIPv4LabelRe  = regexp.MustCompile(`(?i)(^|\.)0x[0-9a-f]+`)
	numericHostRe   = regexp.MustCompile(`^[0-9]+(\.[0-9]+)*$`)
	strictIPv4Re    = regexp.MustCompile(`^[0-9]{1,3}(\.[0-9]{1,3}){3}$`)
	octalSegmentRe  = regexp.MustCompile(`(^|\.)0[0-9]+`)
)

// DNSResolver abstracts hostname resolution for deterministic testing.
type DNSResolver interface {
	LookupNetIP(ctx context.Context, network, host string) ([]netip.Addr, error)
}

type systemDNSResolver struct{}

func (systemDNSResolver) LookupNetIP(ctx context.Context, network, host string) ([]netip.Addr, error) {
	return net.DefaultResolver.LookupNetIP(ctx, network, host)
}

// ProbeResult is the only payload returned to callers; response bodies are never returned.
type ProbeResult struct {
	OK     bool   `json:"ok"`
	Status int    `json:"status,omitempty"`
	Reason string `json:"reason,omitempty"`
}

// Prober performs DNS-pinned, SSRF-hardened HTTPS HEAD probes.
type Prober struct {
	Timeout          time.Duration
	MaxRedirects     int
	MaxResponseBytes int64
	Resolver         DNSResolver
	IPAllowed        func(netip.Addr) bool
	AllowedPorts     map[string]bool
	Method           string
	RootCAs          *x509.CertPool
}

func NewProber() *Prober {
	return &Prober{
		Timeout:          DefaultTimeout,
		MaxRedirects:     DefaultMaxRedirects,
		MaxResponseBytes: DefaultMaxResponseBytes,
		Resolver:         systemDNSResolver{},
		IPAllowed:        IsPublicIP,
		AllowedPorts:     map[string]bool{"443": true},
		Method:           http.MethodHead,
	}
}

var blockedIPv4Prefixes = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("127.0.0.0/8"),
	netip.MustParsePrefix("169.254.0.0/16"),
	netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.0.0.0/24"),
	netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("198.51.100.0/24"),
	netip.MustParsePrefix("203.0.113.0/24"),
	netip.MustParsePrefix("224.0.0.0/4"),
	netip.MustParsePrefix("240.0.0.0/4"),
}

var blockedIPv6Prefixes = []netip.Prefix{
	netip.MustParsePrefix("::/128"),
	netip.MustParsePrefix("::1/128"),
	netip.MustParsePrefix("fe80::/10"),
	netip.MustParsePrefix("fc00::/7"),
	netip.MustParsePrefix("ff00::/8"),
	netip.MustParsePrefix("::ffff:0:0/96"),
	netip.MustParsePrefix("::/96"),
	netip.MustParsePrefix("100::/64"),
	netip.MustParsePrefix("fec0::/10"),
	netip.MustParsePrefix("2001:db8::/32"),
}

// IsPublicIP returns true only for globally routable public unicast IPv4/IPv6 addresses.
func IsPublicIP(addr netip.Addr) bool {
	if !addr.IsValid() || addr.IsUnspecified() || addr.IsLoopback() ||
		addr.IsMulticast() || addr.IsLinkLocalUnicast() || addr.IsLinkLocalMulticast() ||
		addr.IsPrivate() {
		return false
	}
	if addr.Is4In6() {
		return false
	}
	if addr.Is4() {
		for _, p := range blockedIPv4Prefixes {
			if p.Contains(addr) {
				return false
			}
		}
		return addr.IsGlobalUnicast()
	}
	if addr.Is6() {
		for _, p := range blockedIPv6Prefixes {
			if p.Contains(addr) {
				return false
			}
		}
		return addr.IsGlobalUnicast()
	}
	return false
}

type validatedTarget struct {
	URL      *url.URL
	Hostname string
	Port     string
	PinnedIP netip.Addr
}

func (p *Prober) validateAndResolve(ctx context.Context, rawURL string) (*validatedTarget, string) {
	trimmed := strings.TrimSpace(rawURL)
	if trimmed == "" || strings.Contains(trimmed, "\\") {
		return nil, "Malformed or unsafe URL characters."
	}
	for _, r := range trimmed {
		if r <= 0x20 || r == 0x7f {
			return nil, "Malformed or unsafe URL characters."
		}
	}

	parsed, err := url.Parse(trimmed)
	if err != nil || !parsed.IsAbs() {
		return nil, "Invalid URL syntax."
	}
	if !strings.EqualFold(parsed.Scheme, "https") {
		return nil, "Only HTTPS URLs are permitted."
	}
	if parsed.User != nil {
		return nil, "Embedded URL credentials are not permitted."
	}

	host := strings.ToLower(parsed.Hostname())
	if host == "" || strings.HasSuffix(host, ".") || strings.Contains(host, "..") ||
		host == "localhost" || blockedSuffixRe.MatchString(host) {
		return nil, "Blocked internal or non-public hostname."
	}

	port := parsed.Port()
	if port == "" {
		port = "443"
	}
	allowedPorts := p.AllowedPorts
	if allowedPorts == nil {
		allowedPorts = map[string]bool{"443": true}
	}
	if !allowedPorts[port] {
		return nil, "Only HTTPS port 443 is permitted."
	}

	ipCheck := p.IPAllowed
	if ipCheck == nil {
		ipCheck = IsPublicIP
	}

	// Literal IP check (IPv4 or IPv6)
	if numericHostRe.MatchString(host) || strings.Contains(host, ":") {
		if numericHostRe.MatchString(host) && (!strictIPv4Re.MatchString(host) || octalSegmentRe.MatchString(host)) {
			return nil, "Blocked private or reserved IP address."
		}
		addr, parseErr := netip.ParseAddr(host)
		if parseErr != nil || !ipCheck(addr) {
			return nil, "Blocked private or reserved IP address."
		}
		return &validatedTarget{
			URL:      parsed,
			Hostname: host,
			Port:     port,
			PinnedIP: addr,
		}, ""
	}

	if len(host) > 253 || !strings.Contains(host, ".") || hexIPv4LabelRe.MatchString(host) {
		return nil, "Invalid or non-public hostname."
	}

	addrs, err := p.Resolver.LookupNetIP(ctx, "ip", host)
	if err != nil || len(addrs) == 0 {
		return nil, "Hostname failed DNS resolution."
	}

	// Reject if ANY resolved IP is private, loopback, link-local, or reserved.
	for _, addr := range addrs {
		if !ipCheck(addr) {
			return nil, "DNS resolved to a private, loopback, or reserved IP."
		}
	}

	// Prefer IPv4 when available, otherwise use the first validated IPv6 address.
	chosen := addrs[0]
	for _, addr := range addrs {
		if addr.Is4() {
			chosen = addr
			break
		}
	}

	return &validatedTarget{
		URL:      parsed,
		Hostname: host,
		Port:     port,
		PinnedIP: chosen,
	}, ""
}

// Probe performs an authenticated, DNS-pinned HTTPS HEAD check with manual
// redirect validation and strict timeout and response-size limits.
func (p *Prober) Probe(ctx context.Context, initialURL string) ProbeResult {
	timeout := p.Timeout
	if timeout <= 0 {
		timeout = DefaultTimeout
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	maxRedirects := p.MaxRedirects
	if maxRedirects < 0 {
		maxRedirects = DefaultMaxRedirects
	}
	maxBytes := p.MaxResponseBytes
	if maxBytes <= 0 {
		maxBytes = DefaultMaxResponseBytes
	}

	ipCheck := p.IPAllowed
	if ipCheck == nil {
		ipCheck = IsPublicIP
	}

	currentURL := initialURL
	for hop := 0; hop <= maxRedirects; hop++ {
		target, errReason := p.validateAndResolve(ctx, currentURL)
		if errReason != "" {
			return ProbeResult{OK: false, Reason: errReason}
		}

		dialer := &net.Dialer{
			Timeout: timeout,
			Control: func(_network, address string, _c syscall.RawConn) error {
				ipStr, _, splitErr := net.SplitHostPort(address)
				if splitErr != nil {
					return errors.New("invalid dial address")
				}
				dialAddr, parseErr := netip.ParseAddr(ipStr)
				if parseErr != nil || !ipCheck(dialAddr) {
					return errors.New("blocked non-public dial address")
				}
				return nil
			},
		}

		pinnedAddr := net.JoinHostPort(target.PinnedIP.String(), target.Port)
		transport := &http.Transport{
			Proxy:             nil,
			DisableKeepAlives: true,
			DialContext: func(dialCtx context.Context, network, _addr string) (net.Conn, error) {
				// Connect strictly to the pre-validated IP; no second DNS lookup occurs.
				return dialer.DialContext(dialCtx, network, pinnedAddr)
			},
			TLSClientConfig: &tls.Config{
				ServerName: target.Hostname,
				MinVersion: tls.VersionTLS12,
				RootCAs:    p.RootCAs,
			},
		}

		client := &http.Client{
			Transport: transport,
			CheckRedirect: func(_req *http.Request, _via []*http.Request) error {
				return http.ErrUseLastResponse
			},
		}

		method := p.Method
		if method == "" {
			method = http.MethodHead
		}
		req, err := http.NewRequestWithContext(ctx, method, target.URL.String(), nil)
		if err != nil {
			transport.CloseIdleConnections()
			return ProbeResult{OK: false, Reason: "Invalid request URL."}
		}

		resp, err := client.Do(req)
		if err != nil {
			transport.CloseIdleConnections()
			if errors.Is(ctx.Err(), context.DeadlineExceeded) {
				return ProbeResult{OK: false, Reason: "Request timed out."}
			}
			var certErr x509.CertificateInvalidError
			var hostErr x509.HostnameError
			var unknownAuthErr x509.UnknownAuthorityError
			if errors.As(err, &hostErr) || errors.As(err, &certErr) || errors.As(err, &unknownAuthErr) {
				return ProbeResult{OK: false, Reason: "TLS certificate verification failed."}
			}
			return ProbeResult{OK: false, Reason: "Network connection failed."}
		}

		limited := io.LimitReader(resp.Body, maxBytes+1)
		n, readErr := io.Copy(io.Discard, limited)
		_ = resp.Body.Close()
		transport.CloseIdleConnections()

		if readErr != nil {
			if errors.Is(ctx.Err(), context.DeadlineExceeded) {
				return ProbeResult{OK: false, Reason: "Request timed out."}
			}
			return ProbeResult{OK: false, Reason: "Network connection failed."}
		}
		if n > maxBytes {
			return ProbeResult{OK: false, Reason: "Response body exceeded size limit."}
		}

		if resp.StatusCode >= 300 && resp.StatusCode < 400 {
			loc := resp.Header.Get("Location")
			if loc == "" {
				return ProbeResult{
					OK:     false,
					Status: resp.StatusCode,
					Reason: fmt.Sprintf("Redirect (%d) missing Location header.", resp.StatusCode),
				}
			}
			nextURL, parseErr := target.URL.Parse(loc)
			if parseErr != nil {
				return ProbeResult{OK: false, Reason: "Invalid redirect URL."}
			}
			currentURL = nextURL.String()
			continue
		}

		return ProbeResult{OK: true, Status: resp.StatusCode}
	}

	return ProbeResult{OK: false, Reason: "Exceeded maximum redirect limit."}
}
