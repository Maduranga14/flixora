# Flixora (`v0.5.0`)

Offline-first Flutter application for movie, TV series, and anime discovery and authorized playback across **Android** (phones and tablets) and **Windows** (desktop).

*(Android TV support is planned for a future phase; `DeviceFormFactor` includes a `tv` extension point without TV-specific dependencies.)*

---

## Technology Stack & Architecture

- **UI & State:** Flutter (`3.47.0`+ / Dart `3.13.0`+), `flutter_riverpod` (`3.5.0`)
- **Local Persistence:** `drift` (`2.36.0`) / SQLite in a background isolate with WAL-safe v1 → v2 migrations, metadata caching, local library (watchlist, favourites, watch history), and offline provider catalog caching (`DriftProviderCatalogCache`)
- **Direct Media Playback:** `media_kit` / `media_kit_video` (Windows & Android)
- **Authorized Embed Playback:** `flutter_inappwebview` (`6.1.5`)
- **Backend & Sync:** `supabase_flutter` (`2.8.0`) — Auth, PostgreSQL RLS, RPCs, cloud watchlist/history sync, and Admin Edge Functions
- **Networking & Logging:** `dio`, sealed `AppFailure` + `Result<T>`, and `StructuredAppLogger` with automatic secret/token/query-parameter redaction

### Feature-First Structure

```text
lib/
├── app/                          # App bootstrap, Riverpod DI, sync & catalog triggers
├── core/
│   ├── config/                   # AppEnvironment & AppConfig (--dart-define)
│   ├── database/                 # Drift SQLite schema, migrations, backup/recovery
│   ├── errors/                   # Sealed AppFailure hierarchy & Result<T>
│   ├── logging/                  # StructuredAppLogger with secret redaction
│   ├── network/                  # DioClientFactory, retry & error mapping
│   └── platform/                 # AppPlatform & DeviceFormFactor abstractions
└── features/
    ├── auth/                     # Supabase Auth, guest mode, safe sign-out & guest merge
    ├── dashboard/                # User Dashboard & Admin Dashboard (roles, providers, endpoints, secrets, settings, audit logs)
    ├── discovery/                # TMDB & AniList repositories, discovery, search, details
    ├── playback/                 # MediaKit direct playback, dynamic HTTP/embed providers, AuthorizedEmbedPlaybackPage
    ├── library/                  # Offline-first watchlist, favourites & watch history
    ├── sync/                     # Cloud sync adapter & conflict resolution
    └── embed_demo/               # Shared cinematic chrome & TV episode drawer (plus legacy demo components)
```

---

## Installation & Development Setup

### Prerequisites

- Flutter `3.47.0`+ / Dart `3.13.0`+
- **Windows:** Visual Studio 2022/2026 (Desktop development with C++ workload & Windows SDK) and **Microsoft Edge WebView2 Runtime** installed on target machines
- **Android:** Android SDK 34–37, NDK r28+ (for 16 KB page-size alignment), accepted SDK licenses (`flutter doctor --android-licenses`)
- **Windows Cross-Drive Note:** `android/gradle.properties` sets `kotlin.incremental=false` so Gradle/Kotlin builds succeed when Pub Cache (`C:\`) and the workspace (`D:\`) are on different drives.

### Install Dependencies & Generate Drift Code

```shell
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

### Build-Time Environment Configuration

Flixora reads runtime configuration at compile time via `--dart-define` or `--dart-define-from-file`:

| Variable | Required | Purpose |
| --- | --- | --- |
| `FLIXORA_ENV` | Optional (`development`) | Set to `release` for production builds (disables verbose logging) |
| `TMDB_API_KEY` | Recommended | Enables TMDB discovery, search, and season/episode metadata |
| `SUPABASE_URL` | Required for Auth/Sync/Admin | Supabase project base URL (`https://<project-ref>.supabase.co`) |
| `SUPABASE_ANON_KEY` | Required for Auth/Sync/Admin | Supabase project anonymous/public key |

> **Security Note:** Never commit `.env*`, `*.env.json`, `key.properties`, or keystores. Values passed via `--dart-define` are embedded in the client binary; never pass `service_role` keys or provider secrets to Flutter.

Example local run:

```shell
flutter run -d windows \
  --dart-define=TMDB_API_KEY=your_tmdb_key \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your_supabase_anon_key
```

---

## Release Builds

### Windows Release Build

```shell
flutter build windows --release \
  --dart-define=FLIXORA_ENV=release \
  --dart-define=TMDB_API_KEY=your_tmdb_key \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your_supabase_anon_key
```

Output: `build\windows\x64\runner\Release\flixora.exe`

> **Windows Runtime Requirement:** Embedded WebView playback requires **Microsoft Edge WebView2 Runtime** (preinstalled on most Windows 10/11 systems). If missing, Flixora surfaces a runtime-unavailable message in the embed player instead of crashing.

### Android Release Build & Production Signing

#### Internal Testing (Debug-Signed Fallback)

If `android/key.properties` and `FLIXORA_KEYSTORE_*` environment variables are absent, `android/app/build.gradle.kts` falls back to debug signing so internal testing APKs can be built without exposing credentials:

```shell
flutter build apk --release --target-platform android-arm64 \
  --dart-define=FLIXORA_ENV=release \
  --dart-define=TMDB_API_KEY=your_tmdb_key \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your_supabase_anon_key
```

#### Production Signing (`android/key.properties` or Environment Variables)

1. Generate an upload/release keystore outside the repository (or in a gitignored path).
2. Create `android/key.properties` (already gitignored in `android/.gitignore`):

   ```properties
   storePassword=<your-keystore-password>
   keyPassword=<your-key-password>
   keyAlias=<your-key-alias>
   storeFile=<path-to-keystore.jks>
   ```

   Alternatively, supply `FLIXORA_KEYSTORE_PATH`, `FLIXORA_KEYSTORE_PASSWORD`, `FLIXORA_KEY_ALIAS`, and `FLIXORA_KEY_PASSWORD` as CI/environment variables.
3. Build a signed APK or App Bundle (`flutter build appbundle --release ...`). Never commit `key.properties` or `.jks`/`.keystore` files.

---

## Supabase Backend Setup

Apply the additive SQL migrations in `supabase/migrations/` in chronological order:

1. `202612190001_flixora_core_schema.sql` — Core profiles, watchlist, favourites, watch history, preferences, RLS, and sync RPCs
2. `202612200001_flixora_admin_dashboard.sql` — Admin role checks (`is_admin()`), `provider_configs`, `authorized_playback_endpoints`, `provider_secrets`, `app_settings`, `audit_logs`, and `is_safe_https_endpoint_url()`
3. `202612200002_flixora_admin_atomic_rpcs.sql` — Atomic credential & health audit RPCs
4. `202612210001_flixora_provider_public_settings_guard.sql` — `public_settings` validation guard
5. `202612210002_flixora_admin_upsert_provider_bundle.sql` — Atomic `admin_upsert_provider_bundle` RPC

Edge Functions (`supabase/functions/`):
- `admin-provider-secret`: Admin-only secret upsert/delete using `service_role` and atomic audit logging (never returns secrets to clients).
- `admin-test-provider`: Admin control-plane endpoint (automated DNS-pinned probing is currently postponed; see Limitations).

---

## Dashboards & Dynamic Provider Management

- **User Dashboard:** Account status, guest-to-account merge, safe sign-out, cloud sync triggers, and **Open Admin Dashboard** entry (visible only when `isAdminProvider` confirms admin privileges; server-side RLS/RPCs remain authoritative).
- **Admin Dashboard:**
  - **Overview:** Platform statistics.
  - **Users:** Search users and manage roles with last-admin advisory-lock protection.
  - **Providers (`DynamicProviderFormDialog`):** Create, edit, enable/disable, and prioritize `native`, `dynamic_http_json`, and `dynamic_embed_template` providers saved atomically via `admin_upsert_provider_bundle`.
  - **Endpoints:** Manage `authorized_playback_endpoints` (`https://` safety checks, license policies, content types).
  - **Secrets:** Manage `provider_secrets` via `admin-provider-secret` without exposing stored values.
  - **Settings & Audit Logs:** Manage `app_settings` (`is_public` vs admin-only) and inspect redacted `audit_logs`.
- **Catalog Synchronization:** `RemoteProviderCatalogRepository` syncs enabled providers and authorized endpoints into `StreamingProviderRegistry` on startup, sign-in/account switch, and app resume, with offline fallback via `DriftProviderCatalogCache`.

---

## Authorized Embed Playback Architecture

- **Explicit User Selection:** Embedded sources (`SourceType.embeddedDeferred`) are never passed to MediaKit and never auto-launched when direct playback fails. Users explicitly select an embed option from Movie/TV Details or Playback.
- **Security Controls (`AuthorizedEmbedGuard` & `EmbedOriginPolicy`):**
  - Enforces `https://` URLs with public hosts (rejects `http://`, private/loopback/link-local/reserved IPs, credentials, and `dangerousSchemes` such as `file:`, `javascript:`, `intent:`, `data:`, `blob:`).
  - **Global Defaults:** `allow_javascript: false` and `allow_subframe_https: false` by default (`incognito: true`, `supportMultipleWindows: false`, `allowFileAccess: false`, SSL errors always cancelled, popups/downloads/runtime permissions denied).
  - **Per-Provider Opt-In:** Explicitly authorized `dynamic_embed_template` providers can opt in to `allow_javascript`, `allow_subframe_https`, and up to 5 exact safe HTTPS origins in `allowed_subframe_origins` (kept strictly separate from main-frame `allowed_origins`).
- **UI & Diagnostics:** Features a 16:9 centered stage, `CinematicTopBar`, `CinematicFullscreenOverlay`, `EmbedEpisodeSidePanel` (for TV series), provider switcher, and a Diagnostics sheet separating top-level document loading (`100%`) from player readiness, blocked subframes, and sanitized console errors.

---

## Test & Analysis

```shell
flutter analyze --no-pub
flutter test --no-pub
```

---

## Current Limitations & Known Issues

- **Automated Provider Health Probing Postponed:** Hosted Supabase Edge Runtime does not support the required DNS-pinned `node:https` socket behavior in `admin-test-provider`; the standalone Go probe prototype in `services/probe/` is preserved but inactive/unintegrated.
- **Windows Renderer Crash Detection:** `flutter_inappwebview_windows` (`0.6.0`) does not implement `ICoreWebView2::add_ProcessFailed`, so `onRenderProcessGone` only fires on Android. On Windows, use the **Reload** button in the top bar or fullscreen overlay if a renderer freezes.
- **Windows Keyboard Forwarding Scope:** `forwardWebViewKey` in `windows/runner/flutter_window.cpp` targets the active `Chrome_WidgetWin_*` window in the Flixora process (designed for single-WebView playback).
- **Android Live Device Verification:** `v0.5.0` release builds compile cleanly for `android-arm64`, but live WebView/MediaKit behavior on physical Android hardware should be smoke-tested per release before broad distribution.
