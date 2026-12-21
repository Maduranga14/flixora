package main

import (
	"bytes"
	"context"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type staticDNS map[string][]netip.Addr

func (s staticDNS) LookupNetIP(_ context.Context, _network, host string) ([]netip.Addr, error) {
	addrs, ok := s[host]
	if !ok {
		return nil, fmt.Errorf("no records for %s", host)
	}
	return addrs, nil
}

type rotatingDNS struct {
	calls atomic.Int32
	first []netip.Addr
	next  []netip.Addr
}

func (r *rotatingDNS) LookupNetIP(_ context.Context, _network, _host string) ([]netip.Addr, error) {
	if r.calls.Add(1) == 1 {
		return r.first, nil
	}
	return r.next, nil
}

func testCertPool(srv *httptest.Server) *x509.CertPool {
	pool := x509.NewCertPool()
	pool.AddCert(srv.Certificate())
	return pool
}

func TestIsPublicIPRejectsPrivateAndReservedRanges(t *testing.T) {
	blocked := []string{
		"0.0.0.0",
		"10.0.0.1",
		"100.64.0.1",
		"127.0.0.1",
		"169.254.169.254",
		"172.16.0.1",
		"192.0.0.1",
		"192.0.2.1",
		"192.168.1.1",
		"198.18.0.1",
		"198.51.100.1",
		"203.0.113.1",
		"224.0.0.1",
		"240.0.0.1",
		"::",
		"::1",
		"fe80::1",
		"fc00::1",
		"ff02::1",
		"::ffff:127.0.0.1",
		"::127.0.0.1",
		"100::1",
		"fec0::1",
		"2001:db8::1",
	}
	for _, raw := range blocked {
		addr := netip.MustParseAddr(raw)
		if IsPublicIP(addr) {
			t.Fatalf("expected %s to be rejected by IsPublicIP", raw)
		}
	}

	allowed := []string{"8.8.8.8", "93.184.216.34", "2606:4700:4700::1111"}
	for _, raw := range allowed {
		addr := netip.MustParseAddr(raw)
		if !IsPublicIP(addr) {
			t.Fatalf("expected %s to be allowed by IsPublicIP", raw)
		}
	}
}

func TestValidateAndResolveBlocksMixedAndPrivateDNS(t *testing.T) {
	p := NewProber()
	p.Resolver = staticDNS{
		"mixed.example": {
			netip.MustParseAddr("93.184.216.34"),
			netip.MustParseAddr("127.0.0.1"),
		},
		"private.example": {
			netip.MustParseAddr("10.0.0.5"),
		},
		"v6local.example": {
			netip.MustParseAddr("fe80::1"),
		},
	}

	for _, target := range []string{
		"http://mixed.example/",
		"https://127.0.0.1/",
		"https://169.254.169.254/latest/meta-data/",
		"https://[::1]/",
		"https://localhost/",
		"https://api.internal/",
		"https://mixed.example/",
		"https://private.example/",
		"https://v6local.example/",
	} {
		if _, reason := p.validateAndResolve(context.Background(), target); reason == "" {
			t.Fatalf("expected %s to be rejected", target)
		}
	}
}

func TestProbePublicHTTPSSuccessAndDNSRebindingProtection(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead {
			t.Fatalf("expected HEAD, got %s", r.Method)
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	u, _ := url.Parse(srv.URL)
	port := u.Port()

	// Test-scoped IP checker: allows only the local test server's 127.0.0.1
	// while still rejecting 10.0.0.5 / 169.254.169.254 / ::1.
	loopback := netip.MustParseAddr("127.0.0.1")
	p := NewProber()
	p.RootCAs = testCertPool(srv)
	p.AllowedPorts = map[string]bool{port: true}
	p.IPAllowed = func(a netip.Addr) bool {
		return a == loopback || IsPublicIP(a)
	}

	// Simulate DNS rebinding: 1st lookup returns 127.0.0.1 (valid test server),
	// 2nd lookup (if one ever occurred) would return 10.0.0.5 (blocked).
	rot := &rotatingDNS{
		first: []netip.Addr{loopback},
		next:  []netip.Addr{netip.MustParseAddr("10.0.0.5")},
	}
	p.Resolver = rot

	res := p.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/health", port))
	if !res.OK || res.Status != http.StatusOK {
		t.Fatalf("expected OK=true, Status=200, got %+v", res)
	}
	if rot.calls.Load() != 1 {
		t.Fatalf("expected exactly 1 DNS lookup (no TOCTOU re-lookup), got %d", rot.calls.Load())
	}
}

func TestProbeTLSHostnameMismatchRejected(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	u, _ := url.Parse(srv.URL)
	loopback := netip.MustParseAddr("127.0.0.1")

	p := NewProber()
	p.RootCAs = testCertPool(srv)
	p.AllowedPorts = map[string]bool{u.Port(): true}
	p.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	p.Resolver = staticDNS{"wrong-host.example": {loopback}}

	// httptest cert is valid for 127.0.0.1 / example.com, NOT wrong-host.example.
	res := p.Probe(context.Background(), fmt.Sprintf("https://wrong-host.example:%s/", u.Port()))
	if res.OK || res.Reason != "TLS certificate verification failed." {
		t.Fatalf("expected TLS verification failure, got %+v", res)
	}
}

func TestProbeBlocksRedirectToPrivateIPAndEnforcesRedirectLimit(t *testing.T) {
	loopback := netip.MustParseAddr("127.0.0.1")

	redirectToMeta := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "https://169.254.169.254/latest/meta-data/", http.StatusFound)
	}))
	defer redirectToMeta.Close()
	uMeta, _ := url.Parse(redirectToMeta.URL)

	p := NewProber()
	p.RootCAs = testCertPool(redirectToMeta)
	p.AllowedPorts = map[string]bool{uMeta.Port(): true}
	p.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	p.Resolver = staticDNS{"example.com": {loopback}}

	resMeta := p.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/start", uMeta.Port()))
	if resMeta.OK || resMeta.Reason != "Blocked private or reserved IP address." {
		t.Fatalf("expected redirect to metadata IP to be blocked, got %+v", resMeta)
	}

	// Redirect loop (>3 hops)
	loopSrv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "/loop", http.StatusFound)
	}))
	defer loopSrv.Close()
	uLoop, _ := url.Parse(loopSrv.URL)
	p.RootCAs = testCertPool(loopSrv)
	p.AllowedPorts = map[string]bool{uLoop.Port(): true}

	resLoop := p.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/loop", uLoop.Port()))
	if resLoop.OK || resLoop.Reason != "Exceeded maximum redirect limit." {
		t.Fatalf("expected redirect limit error, got %+v", resLoop)
	}
}

func TestProbeEnforcesTimeoutAndResponseSizeLimit(t *testing.T) {
	loopback := netip.MustParseAddr("127.0.0.1")

	slowSrv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		time.Sleep(300 * time.Millisecond)
		w.WriteHeader(http.StatusOK)
	}))
	defer slowSrv.Close()
	uSlow, _ := url.Parse(slowSrv.URL)

	p := NewProber()
	p.Timeout = 80 * time.Millisecond
	p.RootCAs = testCertPool(slowSrv)
	p.AllowedPorts = map[string]bool{uSlow.Port(): true}
	p.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	p.Resolver = staticDNS{"example.com": {loopback}}

	resSlow := p.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/slow", uSlow.Port()))
	if resSlow.OK || resSlow.Reason != "Request timed out." {
		t.Fatalf("expected timeout error, got %+v", resSlow)
	}

	// Oversized response body (> MaxResponseBytes)
	bigSrv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(bytes.Repeat([]byte("A"), 2048))
	}))
	defer bigSrv.Close()
	uBig, _ := url.Parse(bigSrv.URL)

	p2 := NewProber()
	p2.MaxResponseBytes = 1024
	p2.Method = http.MethodGet
	p2.RootCAs = testCertPool(bigSrv)
	p2.AllowedPorts = map[string]bool{uBig.Port(): true}
	p2.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	p2.Resolver = staticDNS{"example.com": {loopback}}

	resBig := p2.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/big", uBig.Port()))
	if resBig.OK || resBig.Reason != "Response body exceeded size limit." {
		t.Fatalf("expected oversized response error, got %+v", resBig)
	}
}

func TestHTTPHandlerAuthReplayAndRateLimiting(t *testing.T) {
	secret := "0123456789abcdef0123456789abcdef"
	auth := NewAuthenticator(secret)
	limiter := NewRateLimiter(10, time.Minute)
	prober := NewProber()
	prober.Resolver = staticDNS{"private.example": {netip.MustParseAddr("10.0.0.1")}}
	handler := newServerHandler(auth, limiter, prober)

	body := []byte(`{"url":"https://private.example/"}`)
	ts := strconv.FormatInt(time.Now().Unix(), 10)
	nonce := "nonce-12345678"
	sig := SignPayload([]byte(secret), ts, nonce, body)

	// 1. Missing auth -> 401
	rec1 := httptest.NewRecorder()
	req1 := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	handler.ServeHTTP(rec1, req1)
	if rec1.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for missing auth, got %d", rec1.Code)
	}

	// 2. Valid signed request -> 200 with ProbeResult
	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	req2.Header.Set(HeaderTimestamp, ts)
	req2.Header.Set(HeaderNonce, nonce)
	req2.Header.Set(HeaderSignature, sig)
	handler.ServeHTTP(rec2, req2)
	if rec2.Code != http.StatusOK {
		t.Fatalf("expected 200 for valid signed request, got %d", rec2.Code)
	}
	var res ProbeResult
	if err := json.Unmarshal(rec2.Body.Bytes(), &res); err != nil {
		t.Fatal(err)
	}
	if res.OK {
		t.Fatalf("expected private.example probe to be blocked, got %+v", res)
	}

	// 3. Replay with same nonce -> 401
	rec3 := httptest.NewRecorder()
	req3 := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	req3.Header.Set(HeaderTimestamp, ts)
	req3.Header.Set(HeaderNonce, nonce)
	req3.Header.Set(HeaderSignature, sig)
	handler.ServeHTTP(rec3, req3)
	if rec3.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for replayed request, got %d", rec3.Code)
	}
}

func TestValidateAndResolveBlocksNonStandardPorts(t *testing.T) {
	p := NewProber()
	p.Resolver = staticDNS{"example.com": {netip.MustParseAddr("93.184.216.34")}}

	for _, u := range []string{
		"https://example.com:8443/embed",
		"https://example.com:8080/embed",
		"https://example.com:22/",
	} {
		if _, reason := p.validateAndResolve(context.Background(), u); reason != "Only HTTPS port 443 is permitted." {
			t.Fatalf("expected port restriction for %s, got %q", u, reason)
		}
	}
	if _, reason := p.validateAndResolve(context.Background(), "https://example.com/embed"); reason != "" {
		t.Fatalf("expected default port 443 to pass, got %q", reason)
	}
}

func TestProbeIgnoresEnvironmentProxy(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	loopback := netip.MustParseAddr("127.0.0.1")

	t.Setenv("HTTPS_PROXY", "http://127.0.0.1:1")
	t.Setenv("HTTP_PROXY", "http://127.0.0.1:1")
	t.Setenv("https_proxy", "http://127.0.0.1:1")

	p := NewProber()
	p.RootCAs = testCertPool(srv)
	p.AllowedPorts = map[string]bool{u.Port(): true}
	p.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	p.Resolver = staticDNS{"example.com": {loopback}}

	res := p.Probe(context.Background(), fmt.Sprintf("https://example.com:%s/", u.Port()))
	if !res.OK || res.Status != http.StatusOK {
		t.Fatalf("expected Prober to ignore env proxy and succeed, got %+v", res)
	}
}

func TestHTTPHandlerTimestampSkewAndSpoofedForwardingHeaders(t *testing.T) {
	secret := "0123456789abcdef0123456789abcdef"
	auth := NewAuthenticator(secret)
	limiter := NewRateLimiter(2, time.Minute)
	prober := NewProber()
	prober.Resolver = staticDNS{"private.example": {netip.MustParseAddr("10.0.0.1")}}
	handler := newServerHandler(auth, limiter, prober)

	body := []byte(`{"url":"https://private.example/"}`)

	// Expired timestamp (> 60s skew) -> 401
	oldTS := strconv.FormatInt(time.Now().Add(-120*time.Second).Unix(), 10)
	oldNonce := "nonce-expired-1234"
	oldSig := SignPayload([]byte(secret), oldTS, oldNonce, body)
	recExp := httptest.NewRecorder()
	reqExp := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	reqExp.RemoteAddr = "198.51.100.10:12345"
	reqExp.Header.Set(HeaderTimestamp, oldTS)
	reqExp.Header.Set(HeaderNonce, oldNonce)
	reqExp.Header.Set(HeaderSignature, oldSig)
	handler.ServeHTTP(recExp, reqExp)
	if recExp.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for expired timestamp, got %d", recExp.Code)
	}

	// Spoofing X-Forwarded-For must not bypass per-RemoteAddr rate limit (limit=2).
	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	req2.RemoteAddr = "198.51.100.10:12346"
	req2.Header.Set("X-Forwarded-For", "203.0.113.99")
	handler.ServeHTTP(rec2, req2) // 2nd request from same RemoteAddr -> 401 (rate limit allows)

	rec3 := httptest.NewRecorder()
	req3 := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
	req3.RemoteAddr = "198.51.100.10:12347"
	req3.Header.Set("X-Forwarded-For", "203.0.113.100")
	handler.ServeHTTP(rec3, req3) // 3rd request from same RemoteAddr -> 429
	if rec3.Code != http.StatusTooManyRequests {
		t.Fatalf("expected 429 despite spoofed X-Forwarded-For, got %d", rec3.Code)
	}
}

func TestConcurrentProbeAuthAndRateLimiterRace(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	loopback := netip.MustParseAddr("127.0.0.1")

	secret := "0123456789abcdef0123456789abcdef"
	auth := NewAuthenticator(secret)
	limiter := NewRateLimiter(1000, time.Minute)
	prober := NewProber()
	prober.RootCAs = testCertPool(srv)
	prober.AllowedPorts = map[string]bool{u.Port(): true}
	prober.IPAllowed = func(a netip.Addr) bool { return a == loopback || IsPublicIP(a) }
	prober.Resolver = staticDNS{"example.com": {loopback}}

	handler := newServerHandler(auth, limiter, prober)
	targetURL := fmt.Sprintf("https://example.com:%s/health", u.Port())

	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			body := []byte(fmt.Sprintf(`{"url":%q}`, targetURL))
			ts := strconv.FormatInt(time.Now().Unix(), 10)
			nonce := fmt.Sprintf("concurrent-nonce-%d-%d", idx, time.Now().UnixNano())
			sig := SignPayload([]byte(secret), ts, nonce, body)

			rec := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodPost, "/probe", bytes.NewReader(body))
			req.RemoteAddr = fmt.Sprintf("198.51.100.%d:5000", idx)
			req.Header.Set(HeaderTimestamp, ts)
			req.Header.Set(HeaderNonce, nonce)
			req.Header.Set(HeaderSignature, sig)
			handler.ServeHTTP(rec, req)
			if rec.Code != http.StatusOK {
				t.Errorf("goroutine %d: expected 200, got %d", idx, rec.Code)
			}
		}(i)
	}
	wg.Wait()
}
