import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/embed_demo/domain/embed_provider.dart';
import 'package:flixora/features/embed_demo/domain/embed_provider_spec_mapper.dart';
import 'package:flixora/features/playback/data/dynamic/remote_provider_catalog_repository.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCatalogGateway implements RemoteProviderCatalogGateway {
  _FakeCatalogGateway({
    this.configs = const <AdminProviderConfig>[],
    this.endpoints = const <AdminPlaybackEndpoint>[],
    this.shouldThrow = false,
  });

  final List<AdminProviderConfig> configs;
  final List<AdminPlaybackEndpoint> endpoints;
  final bool shouldThrow;

  @override
  Future<List<AdminProviderConfig>> fetchEnabledConfigs() async {
    if (shouldThrow) throw Exception('offline');
    return configs;
  }

  @override
  Future<List<AdminPlaybackEndpoint>> fetchEnabledEndpoints() async {
    if (shouldThrow) throw Exception('offline');
    return endpoints;
  }
}

class _InMemoryCatalogCache implements ProviderCatalogCache {
  String? value;

  @override
  Future<String?> readRawCatalog() async => value;

  @override
  Future<void> writeRawCatalog(String jsonPayload) async {
    value = jsonPayload;
  }
}

void main() {
  Map<String, dynamic> validHttpSettings() => <String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_http_json',
        'auth_mode': 'none',
        'api_base_url': 'https://api.example-vod.org',
        'request': <String, dynamic>{
          'method': 'GET',
          'path_template': '/v2/sources/{media_type}/{tmdb_id}',
        },
        'response_mapping': <String, dynamic>{
          'items_path': 'data',
          'fields': <String, dynamic>{'url': 'url'},
        },
      };

  test('loads valid authorized providers in priority order, excludes invalid/unauthorized, and falls back offline', () async {
    final cache = _InMemoryCatalogCache();
    final onlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: <AdminProviderConfig>[
          AdminProviderConfig(
            id: 'p_low_priority',
            name: 'Low Priority',
            enabled: true,
            priority: 90,
            supportedTypes: const <String>['movie'],
            supportedFormats: const <String>['hls'],
            publicSettings: validHttpSettings(),
          ),
          AdminProviderConfig(
            id: 'p_high_priority',
            name: 'High Priority',
            enabled: true,
            priority: 10,
            supportedTypes: const <String>['movie'],
            supportedFormats: const <String>['hls'],
            publicSettings: validHttpSettings(),
          ),
          AdminProviderConfig(
            id: 'p_unauthorized',
            name: 'No Endpoint',
            enabled: true,
            priority: 5,
            publicSettings: validHttpSettings(),
          ),
          const AdminProviderConfig(
            id: 'p_invalid_secret',
            name: 'Bad Secret Config',
            enabled: true,
            priority: 1,
            publicSettings: <String, dynamic>{
              'spec_version': '1.0',
              'integration_type': 'dynamic_http_json',
              'api_key': 'leaked',
            },
          ),
        ],
        endpoints: const <AdminPlaybackEndpoint>[
          AdminPlaybackEndpoint(
            id: 'ep_low',
            providerId: 'p_low_priority',
            contentType: 'movie',
            apiBaseUrl: 'https://api.example-vod.org',
            embedUrlTemplate: 'https://api.example-vod.org/m/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
          AdminPlaybackEndpoint(
            id: 'ep_high',
            providerId: 'p_high_priority',
            contentType: 'movie',
            apiBaseUrl: 'https://api.example-vod.org',
            embedUrlTemplate: 'https://api.example-vod.org/m/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
        ],
      ),
      cache: cache,
      logger: StructuredAppLogger(verbose: false),
    );

    final registry = StreamingProviderRegistry();
    final loaded = await onlineRepo.registerInto(registry, dio: Dio());
    expect(loaded.map((e) => e.config.id).toList(), <String>[
      'p_high_priority',
      'p_low_priority',
    ]);

    const movie = MediaItem(
      externalId: '550',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'Fight Club',
    );
    final active = registry.activeAdaptersFor(movie);
    expect(active.map((a) => a.providerConfig.providerId).toList(), <String>[
      'p_high_priority',
      'p_low_priority',
    ]);

    // Offline fallback uses the cached catalog.
    final offlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(shouldThrow: true),
      cache: cache,
      logger: StructuredAppLogger(verbose: false),
    );
    final offlineLoaded = await offlineRepo.loadCatalog();
    expect(offlineLoaded.map((e) => e.config.id).toList(), <String>[
      'p_high_priority',
      'p_low_priority',
    ]);

    await registry.dispose();
  });

  test('EmbedProviderSpecMapper preserves feed endpoints, pagination, and templates', () {
    const original = EmbedProvider(
      id: 'embed_one',
      name: 'Embed One',
      description: 'Test embed provider',
      apiBaseUrl: 'https://player.example.org',
      movieNewEndpoint: EmbedFeedEndpointConfig(
        path: '/api/movie/new/{page}',
        method: 'POST',
        supportsPagination: true,
      ),
      episodeLatestEndpoint: EmbedFeedEndpointConfig(
        path: '/api/ep/latest',
        method: 'GET',
        supportsPagination: false,
      ),
      movieUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
      tvUrlTemplate:
          'https://player.example.org/embed/tv/{tmdb_id}/{season}/{episode}',
      enabled: true,
      supportedContentTypes: <EmbedContentType>{
        EmbedContentType.movie,
        EmbedContentType.tv,
      },
    );

    final bundle = EmbedProviderSpecMapper.toDynamicBundle(original, priority: 40);
    expect(bundle.config.priority, 40);
    expect(bundle.endpoints.length, 2);

    final roundTrip = EmbedProviderSpecMapper.fromDynamicBundle(
      config: bundle.config,
      endpoints: bundle.endpoints,
    );
    expect(roundTrip, isNotNull);
    expect(roundTrip!.id, 'embed_one');
    expect(roundTrip.movieNewEndpoint.method, 'POST');
    expect(roundTrip.movieNewEndpoint.supportsPagination, isTrue);
    expect(roundTrip.episodeLatestEndpoint.path, '/api/ep/latest');
    expect(roundTrip.movieUrlTemplate, original.movieUrlTemplate);
    expect(roundTrip.tvUrlTemplate, original.tvUrlTemplate);
    expect(roundTrip.supportedContentTypes, original.supportedContentTypes);

    final disabledOriginal = original.copyWith(enabled: false);
    final disabledBundle =
        EmbedProviderSpecMapper.toDynamicBundle(disabledOriginal);
    final disabledRoundTrip = EmbedProviderSpecMapper.fromDynamicBundle(
      config: disabledBundle.config,
      endpoints: disabledBundle.endpoints,
    );
    expect(disabledRoundTrip, isNotNull);
    expect(disabledRoundTrip!.enabled, isFalse);
    expect(disabledRoundTrip.movieUrlTemplate, original.movieUrlTemplate);
    expect(disabledRoundTrip.tvUrlTemplate, original.tvUrlTemplate);
    expect(disabledRoundTrip.movieNewEndpoint.method, 'POST');
    expect(disabledRoundTrip.supportedContentTypes, original.supportedContentTypes);
  });

  test('offline catalog fallback rejects endpoints with unverified license_policy', () async {
    final cache = _InMemoryCatalogCache();
    cache.value = '''
{
  "configs": [
    {
      "id": "cached_unverified",
      "name": "Cached Unverified",
      "enabled": true,
      "supported_types": ["movie"],
      "supported_formats": ["hls"],
      "public_settings": {
        "spec_version": "1.0",
        "integration_type": "dynamic_http_json",
        "auth_mode": "none",
        "request": {"method": "GET", "path_template": "/v2/{tmdb_id}"},
        "response_mapping": {"items_path": "data", "fields": {"url": "url"}}
      },
      "priority": 10
    }
  ],
  "endpoints": [
    {
      "id": "ep_cached_bad",
      "provider_id": "cached_unverified",
      "content_type": "movie",
      "api_base_url": "https://api.example-vod.org",
      "embed_url_template": "https://api.example-vod.org/v2/{tmdb_id}",
      "license_policy": "unverified",
      "enabled": true
    }
  ]
}
''';

    final repo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(shouldThrow: true),
      cache: cache,
      logger: StructuredAppLogger(verbose: false),
    );
    final loaded = await repo.loadCatalog();
    expect(loaded, isEmpty);
  });

  test('persists and restores provider-specific embed permissions through Drift cache without affecting siblings', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = DriftProviderCatalogCache(database: db);

    final onlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: <AdminProviderConfig>[
          AdminProviderConfig(
            id: 'embed_custom',
            name: 'Custom Embed',
            enabled: true,
            supportedTypes: const <String>['movie'],
            supportedFormats: const <String>['embedded_deferred'],
            priority: 10,
            publicSettings: const <String, dynamic>{
              'spec_version': '1.0',
              'integration_type': 'dynamic_embed_template',
              'auth_mode': 'none',
              'api_base_url': 'https://player.example.org',
              'embed_template': <String, dynamic>{
                'require_authorized_endpoint': true,
                'default_source_type': 'embedded_deferred',
                'allowed_origins': <String>['https://player.example.org'],
                'allow_javascript': true,
                'allow_subframe_https': true,
                'allowed_subframe_origins': <String>['https://cdn-frame.example.org'],
              },
            },
          ),
          AdminProviderConfig(
            id: 'embed_default',
            name: 'Default Embed',
            enabled: true,
            supportedTypes: const <String>['movie'],
            supportedFormats: const <String>['embedded_deferred'],
            priority: 20,
            publicSettings: const <String, dynamic>{
              'spec_version': '1.0',
              'integration_type': 'dynamic_embed_template',
              'auth_mode': 'none',
              'api_base_url': 'https://safe.example.org',
              'embed_template': <String, dynamic>{
                'require_authorized_endpoint': true,
                'default_source_type': 'embedded_deferred',
              },
            },
          ),
        ],
        endpoints: const <AdminPlaybackEndpoint>[
          AdminPlaybackEndpoint(
            id: 'embed_custom_movie',
            providerId: 'embed_custom',
            contentType: 'movie',
            apiBaseUrl: 'https://player.example.org',
            embedUrlTemplate: 'https://player.example.org/embed//movie/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
          AdminPlaybackEndpoint(
            id: 'embed_default_movie',
            providerId: 'embed_default',
            contentType: 'movie',
            apiBaseUrl: 'https://safe.example.org',
            embedUrlTemplate: 'https://safe.example.org/embed/movie/{tmdb_id}',
            licensePolicy: 'explicit',
            enabled: true,
          ),
        ],
      ),
      cache: cache,
      logger: StructuredAppLogger(verbose: false),
    );

    final onlineRegs = await onlineRepo.loadCatalog();
    expect(onlineRegs.length, 2);

    // Simulate offline startup: gateway throws, so DriftProviderCatalogCache restores both providers.
    final offlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(shouldThrow: true),
      cache: cache,
      logger: StructuredAppLogger(verbose: false),
    );
    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);
    await offlineRepo.registerInto(registry, dio: Dio());

    const movie = MediaItem(
      externalId: '550',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'Fight Club',
    );
    final adapters = registry.activeAdaptersFor(movie);
    expect(adapters.length, 2);

    final customDynamic = adapters.firstWhere((a) => a.providerConfig.providerId == 'embed_custom');
    final defaultDynamic = adapters.firstWhere((a) => a.providerConfig.providerId == 'embed_default');

    final customSource = (await customDynamic.resolveSources(item: movie)).valueOrNull!.single;
    final defaultSource = (await defaultDynamic.resolveSources(item: movie)).valueOrNull!.single;

    expect(customSource.uri.toString(), 'https://player.example.org/embed//movie/550');
    expect(defaultSource.uri.toString(), 'https://safe.example.org/embed/movie/550');

    final customCfg = (customDynamic as dynamic).buildPlaybackConfig(source: customSource, item: movie);
    final defaultCfg = (defaultDynamic as dynamic).buildPlaybackConfig(source: defaultSource, item: movie);

    expect(customCfg.allowJavaScript, isTrue);
    expect(customCfg.allowSubframeHttps, isTrue);
    expect(customCfg.allowedSubframeOrigins, const <String>{'https://cdn-frame.example.org'});

    // Sibling provider retains strict defaults.
    expect(defaultCfg.allowJavaScript, isFalse);
    expect(defaultCfg.allowSubframeHttps, isFalse);
    expect(defaultCfg.allowedSubframeOrigins, isEmpty);
  });
}
