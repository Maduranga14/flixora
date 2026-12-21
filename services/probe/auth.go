package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	HeaderSignature = "X-Flixora-Signature"
	HeaderTimestamp = "X-Flixora-Timestamp"
	HeaderNonce     = "X-Flixora-Nonce"

	DefaultMaxSkew   = 60 * time.Second
	DefaultNonceTTL  = 5 * time.Minute
	MaxNonceEntries  = 10000
)

// Authenticator verifies server-to-server HMAC-SHA256 signatures with
// timestamp-window and nonce replay protection.
type Authenticator struct {
	secret   []byte
	maxSkew  time.Duration
	nonceTTL time.Duration
	nowFn    func() time.Time

	mu     sync.Mutex
	nonces map[string]time.Time
}

func NewAuthenticator(secret string) *Authenticator {
	return &Authenticator{
		secret:   []byte(secret),
		maxSkew:  DefaultMaxSkew,
		nonceTTL: DefaultNonceTTL,
		nowFn:    time.Now,
		nonces:   make(map[string]time.Time),
	}
}

// SignPayload produces the canonical HMAC-SHA256 hex signature for
// "<timestamp>.<nonce>.<bodyBytes>".
func SignPayload(secret []byte, timestamp, nonce string, body []byte) string {
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte(timestamp))
	mac.Write([]byte("."))
	mac.Write([]byte(nonce))
	mac.Write([]byte("."))
	mac.Write(body)
	return hex.EncodeToString(mac.Sum(nil))
}

func (a *Authenticator) Verify(r *http.Request, body []byte) error {
	if len(a.secret) == 0 {
		return fmt.Errorf("server authentication not configured")
	}

	tsStr := strings.TrimSpace(r.Header.Get(HeaderTimestamp))
	nonce := strings.TrimSpace(r.Header.Get(HeaderNonce))
	sigHex := strings.TrimSpace(r.Header.Get(HeaderSignature))

	if tsStr == "" || nonce == "" || sigHex == "" {
		return fmt.Errorf("missing authentication headers")
	}
	if len(nonce) < 8 || len(nonce) > 128 {
		return fmt.Errorf("invalid nonce")
	}

	tsUnix, err := strconv.ParseInt(tsStr, 10, 64)
	if err != nil {
		return fmt.Errorf("invalid timestamp")
	}
	now := a.nowFn()
	reqTime := time.Unix(tsUnix, 0)
	diff := now.Sub(reqTime)
	if diff < 0 {
		diff = -diff
	}
	if diff > a.maxSkew {
		return fmt.Errorf("request timestamp expired")
	}

	providedSig, err := hex.DecodeString(sigHex)
	if err != nil || len(providedSig) != sha256.Size {
		return fmt.Errorf("invalid signature format")
	}

	expectedHex := SignPayload(a.secret, tsStr, nonce, body)
	expectedSig, _ := hex.DecodeString(expectedHex)
	if !hmac.Equal(providedSig, expectedSig) {
		return fmt.Errorf("invalid signature")
	}

	a.mu.Lock()
	defer a.mu.Unlock()

	for k, exp := range a.nonces {
		if now.After(exp) {
			delete(a.nonces, k)
		}
	}
	if _, seen := a.nonces[nonce]; seen {
		return fmt.Errorf("replayed request")
	}
	if len(a.nonces) >= MaxNonceEntries {
		return fmt.Errorf("replay cache capacity exceeded")
	}
	a.nonces[nonce] = now.Add(a.nonceTTL)
	return nil
}

// RateLimiter implements a simple per-IP sliding-window token counter.
type RateLimiter struct {
	mu      sync.Mutex
	limit   int
	window  time.Duration
	nowFn   func() time.Time
	buckets map[string]*rateBucket
}

type rateBucket struct {
	count   int
	resetAt time.Time
}

func NewRateLimiter(limit int, window time.Duration) *RateLimiter {
	return &RateLimiter{
		limit:   limit,
		window:  window,
		nowFn:   time.Now,
		buckets: make(map[string]*rateBucket),
	}
}

func (rl *RateLimiter) Allow(remoteAddr string) bool {
	ip, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		ip = remoteAddr
	}
	if ip == "" {
		ip = "unknown"
	}

	now := rl.nowFn()
	rl.mu.Lock()
	defer rl.mu.Unlock()

	for k, b := range rl.buckets {
		if now.After(b.resetAt) {
			delete(rl.buckets, k)
		}
	}

	b, ok := rl.buckets[ip]
	if !ok || now.After(b.resetAt) {
		rl.buckets[ip] = &rateBucket{
			count:   1,
			resetAt: now.Add(rl.window),
		}
		return true
	}
	if b.count >= rl.limit {
		return false
	}
	b.count++
	return true
}
