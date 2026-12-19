# Flixora

Production-oriented Flutter application for movie, TV series, and anime discovery and playback from legitimate, authorized sources.

## Target Platforms (Initial Release)

- **Android** (phones and tablets)
- **Windows** (desktop)

*(Android TV support is planned for a future phase; `DeviceFormFactor` includes a `tv` extension point without TV-specific dependencies.)*

## Architecture (Phase 1 Foundation)

Flixora uses a **feature-first Clean Architecture** with strict boundaries:

```text
lib/
├── app/                          # Riverpod DI providers and app bootstrap
├── core/
│   ├── config/                   # AppEnvironment & AppConfig (--dart-define)
│   ├── database/                 # Drift SQLite schema, migrations, background isolate
│   ├── errors/                   # Sealed AppFailure hierarchy & Result<T>
│   ├── logging/                  # StructuredAppLogger with secret redaction
│   ├── network/                  # DioClientFactory, retry & error mapping
│   └── platform/                 # AppPlatform & DeviceFormFactor abstractions
└── features/
    ├── discovery/
    │   ├── domain/               # MediaItem, SeasonSummary, EpisodeSummary, MetadataRepository
    │   ├── data/                 # TmdbMetadataRepository, AniListMetadataRepository, MetadataCacheStore
    │   └── presentation/         # DiscoveryPage, SearchPage, MediaDetailsPage, AboutPage
    ├── playback/
    │   ├── domain/               # PlayableSource, SourceAuthorizationPolicy, SourceRanker, VideoPlayerBackend, PlaybackCoordinator
    │   ├── data/                 # InternetArchiveSourceProvider, PeerTubeSourceProvider, MediaKitVideoBackend, DefaultPlaybackCoordinator
    │   └── presentation/         # PlaybackPage & Riverpod playback providers
    ├── library/                  # Offline-first watchlist & watch history (Domain + Drift Data)
    ├── embed_demo/               # Manually configurable EmbedProvider demo framework (URL builder, Drift store, WebView)
    └── sync/domain/              # Optional CloudSyncPort (NoOpCloudSyncPort default)
```

### Key Architectural Principles

- **Offline-First Local Persistence & Metadata Caching:** Watchlist, watch history, and provider metadata (`MediaCacheEntries`, 2–24h TTL with stale fallback on network failure) live in Drift/SQLite (`AppDatabase`, background isolate).
- **Provider Separation:** TMDB (`TmdbMetadataRepository`) and AniList (`AniListMetadataRepository`) preserve their own `externalId` and `MetadataProviderId` without merging unrelated titles or assuming interchangeable IDs.
- **Replaceable Cloud Sync:** `CloudSyncPort` defaults to `NoOpCloudSyncPort`; local features never depend on Supabase.
- **Metadata vs. Sources & Rights Policy:** `MetadataRepository` (TMDB/AniList) is decoupled from `SourceProvider` (Internet Archive/PeerTube), `DefaultPlaybackCoordinator` (ranking, manual switching, loop-free fallback), and `VideoPlayerBackend` (`MediaKitVideoBackend`). `SourceAuthorizationPolicy` enforces explicit public-domain or Creative Commons license checks before any source is offered for playback.
- **No Secrets in Source Control:** API keys and environment flags are passed at build/run time via `--dart-define` or `--dart-define-from-file`. Note that `--dart-define` values compiled into a client binary are extractable via reverse engineering and must not be treated as confidential secrets; public/commercial builds should proxy privileged API calls through a backend.

## Setup & Development

### Prerequisites

- Flutter `3.47.0`+ / Dart `3.13.0`+
- **Windows:** Visual Studio 2022/2026 with Desktop C++ workload and Windows SDK
- **Android:** Android SDK 34–37, NDK r28+ (for 16 KB page-size alignment), accepted SDK licenses (`flutter doctor --android-licenses`)
- **Windows Cross-Drive Note:** `android/gradle.properties` sets `kotlin.incremental=false` so Gradle/Kotlin builds succeed when Pub Cache (`C:\`) and the workspace (`D:\`) are on different drives.

### Generate Drift Code

```shell
dart run build_runner build --delete-conflicting-outputs
```

### Run & Configure Environment

```shell
# Development (default)
flutter run -d windows --dart-define=TMDB_API_KEY=your_key_here

# Release
flutter build windows --release --dart-define=FLIXORA_ENV=release --dart-define=TMDB_API_KEY=your_key_here
flutter build apk --release --split-per-abi --dart-define=FLIXORA_ENV=release --dart-define=TMDB_API_KEY=your_key_here
```

### Test & Analyze

```shell
flutter analyze
flutter test
```

## Demo Embed Provider Configuration

Open the **Providers** tab → **Embed Demo** to manually add, edit, enable/disable, or remove `EmbedProvider` entries (stored in Drift's `SourcePreferences` table under `embed_demo.providers.v1`).

- **Movie template placeholders:** `{tmdb_id}` (e.g. `https://example.com/embed/movie/{tmdb_id}`)
- **TV template placeholders:** `{tmdb_id}`, `{season}`, `{episode}` (e.g. `https://example.com/embed/tv/{tmdb_id}/{season}/{episode}`)
- **API Feed configuration:** Each provider also supports an HTTPS `apiBaseUrl` and configurable Movie, TV, and Episode feed endpoints (with `{page}` pagination and `GET`/`POST` methods) that extract `tmdb_id` and `quality` only (IMDb fields are ignored).
- **Provider API Feed Tester:** In **Embed Demo**, test feed endpoints directly to inspect `API Connection Failure`, `Invalid API Response`, or extracted TMDB IDs.
- Only `https://` templates and API base URLs are accepted, and WebView navigation is restricted to the provider's approved host with JavaScript disabled by default.
