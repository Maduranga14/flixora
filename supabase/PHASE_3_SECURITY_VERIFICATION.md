# Flixora — Phase 3 Backend & Admin Security Verification (`v0.5.0`)

- **Baseline Commit:** `c671001` (`v0.5.0` development line)
- **Linked Supabase Project:** `epumkfvewaoubkhsbhrc`
- **Scope:** Read-only source audit, unit tests, live schema/policy/grant inspection, live anonymous HTTP checks, and rollback-guaranteed `ROLE authenticated` PostgreSQL checks. No application code, database schema, policies, or Edge Functions were modified.

---

## 1. Live Database Schema, RLS & Permissions (PASS)

Verified directly against `Linked Supabase project` via `supabase db query --linked --read-only`:

- **RLS Enabled (`12/12` `public` tables):** `app_settings`, `audit_logs`, `authorized_playback_endpoints`, `favourites`, `profiles`, `provider_configs`, `provider_secrets`, `user_preferences`, `user_roles`, `watch_history`, `watch_progress`, `watchlist`.
- **E2 / E3.1 Constraints Present Live:** `chk_endpoints_content_type`, `chk_endpoints_safe_api_base_url`, `chk_endpoints_safe_embed_template`, `chk_provider_configs_health_status`, `chk_provider_configs_public_settings_safe`.
- **Security Functions & `search_path`:**
  - All `SECURITY DEFINER` functions (`is_admin`, `handle_new_user`, `log_admin_audit`, `get_my_role`, `admin_get_dashboard_stats`, `admin_list_users`, `admin_set_user_role`, `admin_manage_provider_secret`, `admin_record_provider_health`, `admin_upsert_provider_bundle`) pin `search_path` (`public, pg_temp` or `public, auth, pg_temp`) and revoke `public` execute.
  - `admin_manage_provider_secret` and `admin_record_provider_health` have `anon_exec: false`, `auth_exec: false`, `service_exec: true` (`service_role` only).

---

## 2. Live Anonymous (`anon`) HTTP Security Checks (PASS)

Tested over HTTPS against `https://epumkfvewaoubkhsbhrc.supabase.co` using the project `anon` key:

| Target | Expected | Actual |
| --- | --- | --- |
| `GET /rest/v1/provider_secrets?select=*` | Rejected | `HTTP 401` |
| `GET /rest/v1/audit_logs?select=*` | Rejected | `HTTP 401` |
| `GET /rest/v1/watchlist?select=*` | Rejected | `HTTP 401` |
| `GET /rest/v1/user_roles?select=*` | Rejected | `HTTP 401` |
| `GET /rest/v1/app_settings?is_public=eq.false` | Rejected | `HTTP 401` |
| `GET /rest/v1/authorized_playback_endpoints?enabled=eq.false` | Rejected | `HTTP 401` |
| `POST /rest/v1/rpc/admin_get_dashboard_stats` | Rejected | `HTTP 401` |
| `POST /rest/v1/rpc/admin_upsert_provider_bundle` | Rejected | `HTTP 404` |
| `POST /functions/v1/admin-provider-secret` | Rejected | `HTTP 401` |
| `POST /functions/v1/admin-test-provider` | Rejected | `HTTP 401` |

---

## 3. Live Authenticated PostgreSQL RLS & RPC Checks (PASS, Guaranteed Rollback)

Executed inside a single PL/pgSQL `DO` block under `SET LOCAL ROLE authenticated` with `request.jwt.claims` bound to existing `user` (`59d4b6de-...`) and `admin` (`98d5be31-...`) UUIDs, ending in `RAISE EXCEPTION` to guarantee full rollback with zero persisted writes:

| Check | Identity | Result |
| --- | --- | --- |
| Own `watchlist` read | Normal User | **PASS** (`1` row visible) |
| Cross-account `watchlist` / `favourites` `SELECT`, `UPDATE`, `DELETE` | Second existing account (`98d5be31-...` as `ROLE authenticated`) | **PASS** (`0` rows visible / updated / deleted) |
| `provider_secrets` `SELECT` & `INSERT` | Normal User | **PASS** (`42501` permission denied) |
| `admin_manage_provider_secret` RPC | Normal User | **PASS** (`42501` permission denied) |
| `admin_upsert_provider_bundle` RPC | Normal User | **PASS** (`P0001: Admin privileges required`) |
| `admin_get_dashboard_stats` RPC | Normal User | **PASS** (`42501` forbidden) |
| `audit_logs` `SELECT` | Normal User | **PASS** (`0` rows visible) |
| `audit_logs` `INSERT` & `DELETE` | Normal User | **PASS** (`42501` permission denied) |
| `is_admin()`, `get_my_role()`, `admin_get_dashboard_stats()`, `audit_logs` `SELECT` | Administrator | **PASS** (`is_admin=true`, `role=admin`, stats succeeded, `30` audit rows readable) |

---

## 4. Edge Function Deployment, Live HTTP Authorization & Unit Tests

- **Live Deployment (`supabase functions list`):**
  - `admin-provider-secret`: `ACTIVE`, version `1`, `verify_jwt: true`
  - `admin-test-provider`: `ACTIVE`, version `2`, `verify_jwt: true`
- **Live Edge Function HTTP Authorization Results (`PASS`):**

| Identity | `admin-provider-secret` | `admin-test-provider` |
| --- | ---: | ---: |
| Anonymous | `401 PASS` | `401 PASS` |
| Normal authenticated user | `403 PASS` | `403 PASS` |
| Administrator | `400 PASS` | `400 PASS` |

  - Normal authenticated users were rejected (`403`) by administrator authorization (`requireAdmin()` -> `get_my_role() !== 'admin'`) before reaching input validation.
  - Administrators passed `requireAdmin()` authorization and reached input validation, returning `400` because both administrator requests used deliberately invalid harmless payloads (`{"provider_id":"__invalid!__","action":"delete"}` and `{"provider_id":"__invalid!__","test_url":""}`).
  - No provider configuration, secret, or health record was modified, and both temporary authentication sessions were logged out (`scope=local`) upon completion.
- **Deno Unit Tests (`deno test --allow-env supabase/functions/_shared/admin_guard_test.ts`):** **10/10 passed** (covering IPv4/IPv6 SSRF, DNS pinning, redirect blocking, body limits, CORS, `admin-provider-secret` atomic RPC + error mapping, and `admin-test-provider` `userClient` lookup + health RPC).

---

## 5. Remaining `NOT TESTED` Items & Known Limitations

- **Second Normal User Account (`NOT TESTED`):** `public.user_roles` currently has 1 `user` and 1 `admin`; cross-account isolation was verified between those two existing accounts under `ROLE authenticated`.
- **Hosted Edge Runtime DNS-Pinning Limitation:** Automated provider health probing in `admin-test-provider` remains postponed (`services/probe/` inactive).
- **CLI Migration History Drift:** `supabase migration list --linked` shows `remote: ""` for all 5 migrations because they were applied via the Supabase SQL Editor rather than `supabase db push`.
