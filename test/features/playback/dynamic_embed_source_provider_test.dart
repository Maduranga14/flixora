import 'package:dio/dio.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/data/dynamic/dynamic_embed_source_provider.dart';
import 'package:flixora/features/playback/data/dynamic/dynamic_http_source_provider.dart';
import 'package:flixora/features/playback/data/dynamic/remote_provider_catalog_repository.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
import 'package:flixora/features/playback/domain/embed_origin_policy.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingBackend implements VideoPlayerBackend {
  PlayableSource? openedSource;

  @override
  Stream<PlaybackState> get stateStream => const Stream<PlaybackState>.empty();

  @override
  PlaybackState get currentState => const PlaybackState();

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {
    openedSource = source;
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class _FakeEmbedCatalogGateway implements RemoteProviderCatalogGateway {
  _FakeEmbedCatalogGateway(this.configs, this.endpoints);

  final List<AdminProviderConfig> configs;
  final List<AdminPlaybackEndpoint> endpoints;

  @override
  Future<List<AdminProviderConfig>> fetchEnabledConfigs() async => configs;

  @override
  Future<List<AdminPlaybackEndpoint>> fetchEnabledEndpoints() async =>
      endpoints;
}

class _MemoryCache implements ProviderCatalogCache {
  String? raw;

  @override
  Future<String?> readRawCatalog() async => raw;

  @override
  Future<void> writeRawCatalog(String jsonPayload) async {
    raw = jsonPayload;
  }
}

void main() {
  const tmdbMovie = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Fight Club',
  );
  const tmdbTv = MediaItem(
    externalId: '1399',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.tv,
    title: 'Game of Thrones',
  );
  const tmdbAnime = MediaItem(
    externalId: '37854',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.anime,
    title: 'One Piece',
  );
  const anilistAnime = MediaItem(
    externalId: '21',
    provider: MetadataProviderId.anilist,
    mediaType: MediaType.anime,
    title: 'One Piece',
  );

  DynamicProviderRegistration buildEmbedRegistration({
    bool providerEnabled = true,
    bool endpointEnabled = true,
    String licensePolicy = 'explicit',
    String movieTemplate = 'https://player.example.org/embed/movie/{tmdb_id}',
    String tvTemplate =
        'https://player.example.org/embed/tv/{tmdb_id}/{season}/{episode}',
    String animeTemplate =
        'https://player.example.org/embed/anime/{tmdb_id}/{episode}',
    List<String> allowedOrigins = const <String>['https://cdn.example.org'],
    int priority = 40,
  }) {
    return DynamicProviderRegistration(
      config: AdminProviderConfig(
        id: 'embed_one',
        name: 'Embed One',
        enabled: providerEnabled,
        supportedTypes: const <String>['movie', 'tv', 'anime'],
        supportedFormats: const <String>['embedded_deferred'],
        priority: priority,
      ),
      spec: DynamicProviderSpec(
        specVersion: '1.0',
        integrationType: ProviderIntegrationType.dynamicEmbedTemplate,
        authMode: ProviderAuthMode.none,
        apiBaseUrl: 'https://player.example.org',
        embedTemplate: DynamicEmbedTemplateSpec(
          requireAuthorizedEndpoint: true,
          allowedOrigins: allowedOrigins,
        ),
      ),
      endpoints: <AdminPlaybackEndpoint>[
        AdminPlaybackEndpoint(
          id: 'embed_one_movie',
          providerId: 'embed_one',
          contentType: 'movie',
          apiBaseUrl: 'https://player.example.org',
          embedUrlTemplate: movieTemplate,
          licensePolicy: licensePolicy,
          enabled: endpointEnabled,
        ),
        AdminPlaybackEndpoint(
          id: 'embed_one_tv',
          providerId: 'embed_one',
          contentType: 'tv',
          apiBaseUrl: 'https://player.example.org',
          embedUrlTemplate: tvTemplate,
          licensePolicy: licensePolicy,
          enabled: endpointEnabled,
        ),
        AdminPlaybackEndpoint(
          id: 'embed_one_anime',
          providerId: 'embed_one',
          contentType: 'anime',
          apiBaseUrl: 'https://player.example.org',
          embedUrlTemplate: animeTemplate,
          licensePolicy: licensePolicy,
          enabled: endpointEnabled,
        ),
      ],
    );
  }

  group('EmbedOriginPolicy', () {
    test('normalizes origins, rejects dangerous schemes, private IPs, and port mismatches', () {
      expect(
        EmbedOriginPolicy.normalizeOrigin(
          Uri.parse('https://Player.Example.org:443/embed/1'),
        ),
        'https://player.example.org',
      );
      expect(
        EmbedOriginPolicy.normalizeOrigin(
          Uri.parse('https://player.example.org:8443/embed/1'),
        ),
        'https://player.example.org:8443',
      );

      final allowed = EmbedOriginPolicy.validateAllowedOrigins(<String>[
        'https://player.example.org',
        'http://insecure.example.org',
        'https://127.0.0.1/bad',
        'https://[::1]/bad',
        'https://user:pass@player.example.org',
      ]);
      expect(allowed, <String>{'https://player.example.org'});

      // Main-frame origin match vs port mismatch vs unapproved host
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://player.example.org/watch/550'),
          isMainFrame: true,
          allowedOrigins: allowed,
        ),
        isTrue,
      );
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://player.example.org:8443/watch/550'),
          isMainFrame: true,
          allowedOrigins: allowed,
        ),
        isFalse,
      );
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://evil.example.net/phish'),
          isMainFrame: true,
          allowedOrigins: allowed,
        ),
        isFalse,
      );

      // Dangerous schemes blocked in both main-frame and subframe
      for (final raw in const <String>[
        'file:///etc/passwd',
        'javascript:alert(1)',
        'intent://scan/#Intent;end',
        'data:text/html,<script>alert(1)</script>',
        'http://player.example.org/downgrade',
      ]) {
        final uri = Uri.tryParse(raw);
        expect(
          EmbedOriginPolicy.isAllowedNavigation(
            uri,
            isMainFrame: true,
            allowedOrigins: allowed,
          ),
          isFalse,
          reason: '$raw must be blocked in main frame',
        );
        expect(
          EmbedOriginPolicy.isAllowedNavigation(
            uri,
            isMainFrame: false,
            allowedOrigins: allowed,
            allowSubframeHttps: true,
            allowedSubframeOrigins: const <String>{'https://sub.example.org'},
          ),
          isFalse,
          reason: '$raw must be blocked in subframe',
        );
      }
    });

    test('disables subframes by default and requires explicit allowedSubframeOrigins', () {
      const mainOrigins = <String>{'https://player.example.org'};
      const subframeOrigins = <String>{'https://cdn-frame.example.org'};

      // Subframes disabled by default (even for HTTPS or main-frame origin)
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://cdn-frame.example.org/embed'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
        ),
        isFalse,
      );
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://player.example.org/frame'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
        ),
        isFalse,
      );

      // Unlisted HTTPS subframe origin rejected when allowSubframeHttps=true,
      // and main-frame allowlist is NOT reused implicitly
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://unlisted.example.org/frame'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
          allowSubframeHttps: true,
          allowedSubframeOrigins: subframeOrigins,
        ),
        isFalse,
      );
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://player.example.org/frame'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
          allowSubframeHttps: true,
          allowedSubframeOrigins: subframeOrigins,
        ),
        isFalse,
      );

      // Explicitly allowed subframe origin accepted when allowSubframeHttps=true
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://cdn-frame.example.org/frame'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
          allowSubframeHttps: true,
          allowedSubframeOrigins: subframeOrigins,
        ),
        isTrue,
      );
    });
  });

  group('DynamicEmbedSourceProvider', () {
    test('resolves movie, TV, and anime templates with TMDB/IMDb IDs and builds playback config', () async {
      final provider = DynamicEmbedSourceProvider(
        registration: buildEmbedRegistration(),
        logger: StructuredAppLogger(verbose: false),
      );

      // Movie
      final movieRes = await provider.resolveSources(item: tmdbMovie);
      expect(movieRes.isSuccess, isTrue);
      final movieSource = movieRes.valueOrNull!.single;
      expect(movieSource.uri.toString(), 'https://player.example.org/embed/movie/550');
      expect(movieSource.type, SourceType.embeddedDeferred);
      expect(movieSource.isAuthorizedEmbed, isTrue);
      expect(movieSource.isPlayableAndAuthorized, isFalse);
      expect(movieSource.subtitles, isEmpty);

      final cfg = provider.buildPlaybackConfig(
        source: movieSource,
        item: tmdbMovie,
      );
      expect(cfg, isNotNull);
      expect(cfg!.allowedOrigins, <String>{
        'https://player.example.org',
        'https://cdn.example.org',
      });
      expect(cfg.allowSubframeHttps, isFalse);
      expect(cfg.allowedSubframeOrigins, isEmpty);

      // TV
      final tvRes = await provider.resolveSources(
        item: tmdbTv,
        seasonNumber: 2,
        episodeNumber: 5,
      );
      expect(
        tvRes.valueOrNull!.single.uri.toString(),
        'https://player.example.org/embed/tv/1399/2/5',
      );

      // Anime (TMDB)
      final animeRes = await provider.resolveSources(
        item: tmdbAnime,
        episodeNumber: 12,
      );
      expect(
        animeRes.valueOrNull!.single.uri.toString(),
        'https://player.example.org/embed/anime/37854/12',
      );

      // IMDb ID template
      final imdbProvider = DynamicEmbedSourceProvider(
        registration: buildEmbedRegistration(
          movieTemplate: 'https://player.example.org/imdb/{imdb_id}',
        ),
        logger: StructuredAppLogger(verbose: false),
      );
      const imdbMovie = MediaItem(
        externalId: 'tt0137523',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
      );
      final imdbRes = await imdbProvider.resolveSources(item: imdbMovie);
      expect(
        imdbRes.valueOrNull!.single.uri.toString(),
        'https://player.example.org/imdb/tt0137523',
      );
    });

    test('rejects AniList ID for TMDB template and missing/invalid season or episode', () async {
      final provider = DynamicEmbedSourceProvider(
        registration: buildEmbedRegistration(),
        logger: StructuredAppLogger(verbose: false),
      );

      // AniList ID must NOT be treated as TMDB ID
      final aniRes = await provider.resolveSources(
        item: anilistAnime,
        episodeNumber: 1,
      );
      expect(aniRes.isFailure, isTrue);
      expect(aniRes.failureOrNull!.code, 'invalid_template_params');

      // Missing TV season/episode
      final missingEp = await provider.resolveSources(
        item: tmdbTv,
        seasonNumber: 1,
      );
      expect(missingEp.failureOrNull!.code, 'invalid_template_params');

      // Invalid season <= 0
      final badSeason = await provider.resolveSources(
        item: tmdbTv,
        seasonNumber: 0,
        episodeNumber: 1,
      );
      expect(badSeason.failureOrNull!.code, 'invalid_template_params');
    });

    test('rejects disabled provider, disabled endpoint, unauthorized policies, and unsafe templates', () async {
      final disabledProvider = DynamicEmbedSourceProvider(
        registration: buildEmbedRegistration(providerEnabled: false),
        logger: StructuredAppLogger(verbose: false),
      );
      expect(
        (await disabledProvider.resolveSources(item: tmdbMovie)).failureOrNull!.code,
        'provider_disabled',
      );

      final disabledEp = DynamicEmbedSourceProvider(
        registration: buildEmbedRegistration(endpointEnabled: false),
        logger: StructuredAppLogger(verbose: false),
      );
      expect(
        (await disabledEp.resolveSources(item: tmdbMovie)).failureOrNull!.code,
        'unauthorized_endpoint',
      );

      for (final badPolicy in const <String>[
        'unverified',
        'restricted',
        'pending',
        'public_domain',
      ]) {
        final unauth = DynamicEmbedSourceProvider(
          registration: buildEmbedRegistration(licensePolicy: badPolicy),
          logger: StructuredAppLogger(verbose: false),
        );
        expect(
          (await unauth.resolveSources(item: tmdbMovie)).failureOrNull!.code,
          'unauthorized_endpoint',
        );
      }

      for (final badTpl in const <String>[
        'http://player.example.org/embed/{tmdb_id}',
        'https://127.0.0.1/embed/{tmdb_id}',
        'https://user:pass@player.example.org/embed/{tmdb_id}',
        'javascript:alert({tmdb_id})',
      ]) {
        final unsafe = DynamicEmbedSourceProvider(
          registration: buildEmbedRegistration(movieTemplate: badTpl),
          logger: StructuredAppLogger(verbose: false),
        );
        expect(
          (await unsafe.resolveSources(item: tmdbMovie)).isFailure,
          isTrue,
        );
      }
    });

    test('does not send embedded sources to MediaKit and registers in catalog with priority/toggle', () async {
      final registry = StreamingProviderRegistry();
      final repo = RemoteProviderCatalogRepository(
        gateway: _FakeEmbedCatalogGateway(
          const <AdminProviderConfig>[
            AdminProviderConfig(
              id: 'embed_one',
              name: 'Embed One',
              enabled: true,
              supportedTypes: <String>['movie'],
              supportedFormats: <String>['embedded_deferred'],
              priority: 15,
              publicSettings: <String, dynamic>{
                'spec_version': '1.0',
                'integration_type': 'dynamic_embed_template',
                'auth_mode': 'none',
                'api_base_url': 'https://player.example.org',
                'embed_template': <String, dynamic>{
                  'require_authorized_endpoint': true,
                  'default_source_type': 'embedded_deferred',
                },
              },
            ),
          ],
          const <AdminPlaybackEndpoint>[
            AdminPlaybackEndpoint(
              id: 'embed_one_movie',
              providerId: 'embed_one',
              contentType: 'movie',
              apiBaseUrl: 'https://player.example.org',
              embedUrlTemplate:
                  'https://player.example.org/embed/movie/{tmdb_id}',
              licensePolicy: 'explicit',
              enabled: true,
            ),
          ],
        ),
        cache: _MemoryCache(),
        logger: StructuredAppLogger(verbose: false),
      );

      final registered = await repo.registerInto(registry, dio: Dio());
      expect(registered.length, 1);
      expect(registry.getConfig('embed_one')?.priority, 15);
      expect(registry.activeAdaptersFor(tmdbMovie).length, 1);

      // Coordinator must NOT auto-launch embed or pass it to MediaKit
      final backend = _RecordingBackend();
      final coordinator = DefaultPlaybackCoordinator(
        providers: const [],
        registry: registry,
        backend: backend,
        logger: StructuredAppLogger(verbose: false),
      );
      final res = await coordinator.loadForMedia(tmdbMovie);
      expect(res.isFailure, isTrue);
      expect(res.failureOrNull!.code, 'no_authorized_sources');
      expect(backend.openedSource, isNull);

      // Disabling removes it from activeAdaptersFor
      registry.setEnabled('embed_one', false);
      expect(registry.activeAdaptersFor(tmdbMovie), isEmpty);

      await coordinator.dispose();
      await registry.dispose();
    });

    test('preserves intentional double-slash URL templates verbatim during placeholder substitution', () async {
      final cleanReg = buildEmbedRegistration(
        movieTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
      );
      final cleanProvider = DynamicEmbedSourceProvider(
        registration: cleanReg,
        logger: StructuredAppLogger(verbose: false),
      );
      final cleanRes = await cleanProvider.resolveSources(item: tmdbMovie);
      expect(cleanRes.isSuccess, isTrue);
      final cleanSource = cleanRes.valueOrNull!.single;
      expect(cleanSource.uri.toString(), 'https://player.example.org/embed/movie/550');
      expect(cleanSource.isAuthorizedEmbed, isTrue);

      final defaultCfg = cleanProvider.buildPlaybackConfig(
        source: cleanSource,
        item: tmdbMovie,
      )!;
      expect(defaultCfg.allowJavaScript, isFalse);
      expect(defaultCfg.allowSubframeHttps, isFalse);
      expect(defaultCfg.allowedSubframeOrigins, isEmpty);
      expect(defaultCfg.blockPopups, isFalse);
      expect(defaultCfg.allowedOrigins, contains('https://player.example.org'));

      // Intentional double-slash path segment must be preserved verbatim.
      final dupSlashReg = buildEmbedRegistration(
        movieTemplate: 'https://player.example.org/embed//movie/{tmdb_id}',
      );
      final dupProvider = DynamicEmbedSourceProvider(
        registration: dupSlashReg,
        logger: StructuredAppLogger(verbose: false),
      );
      final dupRes = await dupProvider.resolveSources(item: tmdbMovie);
      expect(dupRes.isSuccess, isTrue);
      expect(
        dupRes.valueOrNull!.single.uri.toString(),
        'https://player.example.org/embed//movie/550',
      );
    });

    test('propagates provider-specific JS and subframe allowlist only when explicitly configured', () async {
      final reg = DynamicProviderRegistration(
        config: AdminProviderConfig(
          id: 'embed_js',
          name: 'Embed JS',
          enabled: true,
          supportedTypes: const <String>['movie'],
          supportedFormats: const <String>['embedded_deferred'],
          publicSettings: const <String, dynamic>{},
          priority: 10,
        ),
        spec: const DynamicProviderSpec(
          specVersion: '1.0',
          integrationType: ProviderIntegrationType.dynamicEmbedTemplate,
          authMode: ProviderAuthMode.none,
          apiBaseUrl: 'https://player.example.org',
          embedTemplate: DynamicEmbedTemplateSpec(
            requireAuthorizedEndpoint: true,
            defaultSourceType: SourceType.embeddedDeferred,
            allowedOrigins: <String>['https://player.example.org'],
            allowJavaScript: true,
            allowSubframeHttps: true,
            allowedSubframeOrigins: <String>['https://cdn-frame.example.org'],
            blockPopups: true,
            blockAdOverlays: true,
            adOverlaySelectors: <String>['.ad-overlay', '#vpn-banner'],
          ),
        ),
        endpoints: const <AdminPlaybackEndpoint>[
          AdminPlaybackEndpoint(
            id: 'embed_js_movie',
            providerId: 'embed_js',
            contentType: 'movie',
            apiBaseUrl: 'https://player.example.org',
            embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
        ],
      );

      final provider = DynamicEmbedSourceProvider(
        registration: reg,
        logger: StructuredAppLogger(verbose: false),
      );
      final res = await provider.resolveSources(item: tmdbMovie);
      expect(res.isSuccess, isTrue);

      final cfg = provider.buildPlaybackConfig(
        source: res.valueOrNull!.single,
        item: tmdbMovie,
      )!;
      expect(cfg.allowJavaScript, isTrue);
      expect(cfg.allowSubframeHttps, isTrue);
      expect(cfg.allowedSubframeOrigins, const <String>{
        'https://cdn-frame.example.org',
      });
      expect(cfg.blockPopups, isTrue);
      expect(cfg.blockAdOverlays, isTrue);
      expect(
        cfg.adOverlaySelectors,
        const <String>['.ad-overlay', '#vpn-banner'],
      );
      expect(cfg.embedMode, EmbedMode.directNavigation);
    });

    test('iframeWrapper scopes subframe authorization strictly to primaryOrigin plus explicit origins', () async {
      final reg = DynamicProviderRegistration(
        config: const AdminProviderConfig(
          id: 'embed_iframe_mode',
          name: 'Iframe Embed',
          enabled: true,
          supportedTypes: <String>['movie'],
          supportedFormats: <String>['embedded_deferred'],
          publicSettings: <String, dynamic>{},
          priority: 10,
        ),
        spec: const DynamicProviderSpec(
          specVersion: '1.0',
          integrationType: ProviderIntegrationType.dynamicEmbedTemplate,
          authMode: ProviderAuthMode.none,
          apiBaseUrl: 'https://player.example.org',
          embedTemplate: DynamicEmbedTemplateSpec(
            requireAuthorizedEndpoint: true,
            defaultSourceType: SourceType.embeddedDeferred,
            allowJavaScript: true,
            embedMode: EmbedMode.iframeWrapper,
          ),
        ),
        endpoints: const <AdminPlaybackEndpoint>[
          AdminPlaybackEndpoint(
            id: 'embed_iframe_mode_movie',
            providerId: 'embed_iframe_mode',
            contentType: 'movie',
            apiBaseUrl: 'https://player.example.org',
            embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
        ],
      );

      final provider = DynamicEmbedSourceProvider(
        registration: reg,
        logger: StructuredAppLogger(verbose: false),
      );
      final res = await provider.resolveSources(item: tmdbMovie);
      expect(res.isSuccess, isTrue);

      final cfg = provider.buildPlaybackConfig(
        source: res.valueOrNull!.single,
        item: tmdbMovie,
      )!;
      expect(cfg.embedMode, EmbedMode.iframeWrapper);
      expect(cfg.allowSubframeHttps, isTrue);
      expect(
        cfg.allowedSubframeOrigins,
        const <String>{'https://player.example.org'},
      );
    });
  });
}
