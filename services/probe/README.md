# Flixora Outbound Probe Service

Self-contained Go microservice for SSRF-hardened, DNS-pinned HTTPS `HEAD` provider health checks.

## Architecture

- **Supabase Edge Functions (`admin-test-provider`)** remain the authenticated admin control plane (JWT verification, `get_my_role() === 'admin'`, `provider_configs` existence check, atomic `admin_record_provider_health` RPC, and `audit_logs`).
- **Go Probe Service (`services/probe`)** performs only outbound HTTPS `HEAD` checks and returns `{ ok, status, reason }`. It has **no** Supabase credentials or database access and never returns response bodies.

## Security Design

1. **DNS Resolution & IP Validation:** Resolves all A/AAAA records via `LookupNetIP` and rejects if any resolved IP is private, loopback, link-local, CGNAT, multicast, reserved, or IPv4-mapped/compatible IPv6.
2. **DNS-Rebinding TOCTOU Prevention:** Connects directly to `pinnedIP:port` via `net.Transport.DialContext` and re-verifies the dialed IP in `net.Dialer.Control`, eliminating any second DNS lookup.
3. **TLS SNI & Certificate Verification:** Sets `tls.Config.ServerName = originalHostname` (`MinVersion: tls.VersionTLS12`), preserving full SNI and certificate hostname verification.
4. **Redirect, Timeout & Size Caps:** `http.ErrUseLastResponse` disables automatic redirects; up to 3 redirects are each re-validated independently. Enforces an 8s timeout and 64 KiB response cap.
5. **Service-to-Service Auth:** Requires `X-Flixora-Timestamp`, `X-Flixora-Nonce`, and `X-Flixora-Signature` (`HMAC-SHA256("<ts>.<nonce>.<body>")`), with a ±60s window, 5-minute nonce replay cache, 4 KiB request limit, and per-IP rate limiting (60 req/min).

## Phase 2: `admin-test-provider` Integration Design (Not Yet Applied)

When approved for deployment:
1. Add two server-side secrets to Supabase Edge Functions:
   - `PROBE_SERVICE_URL` (e.g., `https://flixora-probe-....run.app/probe`)
   - `PROBE_SERVICE_SECRET` (32+ char shared HMAC secret)
2. Replace `safeFetchWithRedirectCheck(testUrl)` in `admin-test-provider/index.ts` with a signed `POST` to `PROBE_SERVICE_URL` using `X-Flixora-Timestamp`, `X-Flixora-Nonce`, and `X-Flixora-Signature` (`crypto.subtle` HMAC-SHA256).
3. Keep `requireAdmin()`, `provider_configs` existence check via `ctx.userClient`, `admin_record_provider_health` RPC, and `audit_logs` unchanged.

## Running Tests Locally

```powershell
cd d:\Flixora\services\probe
go test -v ./...
```
