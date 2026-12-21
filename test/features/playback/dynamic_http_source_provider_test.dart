import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/data/dynamic/dynamic_http_source_provider.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/streaming_provider_adapter.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}

class _FakeBackend implements VideoPlayerBackend {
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

ResponseBody _jsonBytes(Object body, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );

void main() {
  const movieItem = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Fight Club',
  );

  DynamicProviderRegistration buildRegistration({
    DynamicHttpMethod method = DynamicHttpMethod.get,
    ProviderAuthMode authMode = ProviderAuthMode.none,
    int maxResponseBytes = 524288,
    List<AdminPlaybackEndpoint>? endpoints,
    int priority = 50,
  }) {
    final spec = DynamicProviderSpec(
      specVersion: '1.0',
      integrationType: ProviderIntegrationType.dynamicHttpJson,
      authMode: authMode,
      apiBaseUrl: 'https://api.example-vod.org',
      limits: DynamicProviderLimits(
        maxResponseBytes: maxResponseBytes,
        maxResults: 10,
      ),
      request: DynamicRequestSpec(
        method: method,
        pathTemplate: method == DynamicHttpMethod.get
            ? '/v2/sources/{media_type}/{tmdb_id}'
            : '/v2/sources/resolve',
        queryTemplate: method == DynamicHttpMethod.get
            ? const <String, String>{'q': '{query}'}
            : const <String, String>{},
        bodyTemplate: method == DynamicHttpMethod.post
            ? const <String, dynamic>{'id': '{tmdb_id}', 'type': '{media_type}'}
            : null,
        pagination: DynamicPaginationConfig(
          enabled: true,
          mode: method == DynamicHttpMethod.get
              ? DynamicPaginationMode.query
              : DynamicPaginationMode.body,
          paramName: 'page',
          startPage: 1,
        ),
      ),
      responseMapping: const DynamicResponseMapping(
        successCheck: DynamicSuccessCheck(path: 'status', equals: 200),
        itemsPath: 'data.streams',
        fields: DynamicResponseFieldMappings(
          url: 'playback.url',
          sourceId: 'id',
          title: 'label',
          quality: 'quality',
          formatHint: 'protocol',
          subtitlesPath: 'subtitles',
          subtitleUrl: 'file',
          subtitleLang: 'lang',
          subtitleLabel: 'name',
        ),
        formatDetection: DynamicFormatDetection(
          strategy: FormatDetectionStrategy.fieldMap,
          valueMap: <String, SourceType>{
            'hls': SourceType.hls,
            'mp4': SourceType.directHttp,
          },
        ),
      ),
    );

    return DynamicProviderRegistration(
      config: AdminProviderConfig(
        id: 'open_vod',
        name: 'OpenVOD',
        supportedTypes: const <String>['movie', 'tv'],
        supportedFormats: const <String>['direct_http', 'hls'],
        priority: priority,
      ),
      spec: spec,
      endpoints: endpoints ??
          const <AdminPlaybackEndpoint>[
            AdminPlaybackEndpoint(
              id: 'open_vod_movie',
              providerId: 'open_vod',
              contentType: 'movie',
              apiBaseUrl: 'https://api.example-vod.org',
              embedUrlTemplate: 'https://api.example-vod.org/v2/sources/movie/{tmdb_id}',
              licensePolicy: 'explicit',
              enabled: true,
            ),
          ],
    );
  }

  test('resolves GET sources with pagination, subtitles, and filters unsafe URLs', () async {
    RequestOptions? captured;
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        captured = options;
        return _jsonBytes(<String, dynamic>{
          'status': 200,
          'data': <String, dynamic>{
            'streams': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 's1',
                'label': '1080p HLS',
                'quality': '1080p',
                'protocol': 'hls',
                'playback': <String, dynamic>{'url': 'https://cdn.example-vod.org/master.m3u8'},
                'subtitles': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'file': 'https://cdn.example-vod.org/en.vtt',
                    'lang': 'en',
                    'name': 'English',
                  },
                  <String, dynamic>{
                    'file': 'http://127.0.0.1/bad.vtt',
                    'lang': 'xx',
                    'name': 'Unsafe',
                  },
                ],
              },
              <String, dynamic>{
                'id': 's_unsafe',
                'label': 'Unsafe Private IP',
                'protocol': 'mp4',
                'playback': <String, dynamic>{'url': 'https://10.0.0.5/video.mp4'},
              },
            ],
          },
        });
      });

    final provider = DynamicHttpSourceProvider(
      registration: buildRegistration(),
      dio: dio,
      logger: StructuredAppLogger(verbose: false),
    );

    final res = await provider.resolveSourcesPage(item: movieItem, page: 2);
    expect(res.isSuccess, isTrue);
    expect(captured!.method, 'GET');
    expect(captured!.uri.path, '/v2/sources/movie/550');
    expect(captured!.uri.queryParameters['page'], '2');

    final sources = res.valueOrNull!;
    expect(sources.length, 1);
    expect(sources.first.type, SourceType.hls);
    expect(sources.first.license.isAuthorized, isTrue);
    expect(sources.first.subtitles.length, 1);
    expect(sources.first.subtitles.first.language, 'en');
  });

  test('resolves POST requests with body template substitution and pagination', () async {
    RequestOptions? captured;
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        captured = options;
        return _jsonBytes(<String, dynamic>{
          'status': 200,
          'data': <String, dynamic>{
            'streams': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'mp4_1',
                'protocol': 'mp4',
                'playback': <String, dynamic>{'url': 'https://cdn.example-vod.org/movie.mp4'},
              },
            ],
          },
        });
      });

    final provider = DynamicHttpSourceProvider(
      registration: buildRegistration(method: DynamicHttpMethod.post),
      dio: dio,
      logger: StructuredAppLogger(verbose: false),
    );

    final res = await provider.resolveSourcesPage(item: movieItem, page: 3);
    expect(res.isSuccess, isTrue);
    expect(captured!.method, 'POST');
    expect(captured!.data, <String, dynamic>{'id': '550', 'type': 'movie', 'page': 3});
    expect(res.valueOrNull!.first.type, SourceType.directHttp);
  });

  test('enforces response size limit, blocks redirects, malformed JSON, and unauthorized endpoints', () async {
    final bigDio = Dio()
      ..httpClientAdapter = _MockAdapter((_) async {
        return ResponseBody.fromString('x' * 2048, 200);
      });
    final bigProvider = DynamicHttpSourceProvider(
      registration: buildRegistration(maxResponseBytes: 1024),
      dio: bigDio,
      logger: StructuredAppLogger(verbose: false),
    );
    expect((await bigProvider.resolveSources(item: movieItem)).failureOrNull!.code, 'response_too_large');

    final redirectDio = Dio()
      ..httpClientAdapter = _MockAdapter((_) async => ResponseBody.fromString('', 302));
    final redirectProvider = DynamicHttpSourceProvider(
      registration: buildRegistration(),
      dio: redirectDio,
      logger: StructuredAppLogger(verbose: false),
    );
    expect((await redirectProvider.resolveSources(item: movieItem)).failureOrNull!.code, 'redirect_blocked');

    final badJsonDio = Dio()
      ..httpClientAdapter = _MockAdapter((_) async => ResponseBody.fromString('{not-json', 200));
    final badJsonProvider = DynamicHttpSourceProvider(
      registration: buildRegistration(),
      dio: badJsonDio,
      logger: StructuredAppLogger(verbose: false),
    );
    expect((await badJsonProvider.resolveSources(item: movieItem)).failureOrNull!.code, 'invalid_api_response');

    final unauthProvider = DynamicHttpSourceProvider(
      registration: buildRegistration(endpoints: const <AdminPlaybackEndpoint>[]),
      dio: badJsonDio,
      logger: StructuredAppLogger(verbose: false),
    );
    expect((await unauthProvider.resolveSources(item: movieItem)).failureOrNull!.code, 'unauthorized_endpoint');

    for (final badPolicy in const <String>[
      '',
      'unknown',
      'unverified',
      'pending',
      'restricted',
      'denied',
      'public_domain',
      'partner_licensed',
    ]) {
      final unverifiedProvider = DynamicHttpSourceProvider(
        registration: buildRegistration(
          endpoints: <AdminPlaybackEndpoint>[
            AdminPlaybackEndpoint(
              id: 'ep_bad_policy',
              providerId: 'open_vod',
              contentType: 'movie',
              apiBaseUrl: 'https://api.example-vod.org',
              embedUrlTemplate:
                  'https://api.example-vod.org/v2/sources/movie/{tmdb_id}',
              licensePolicy: badPolicy,
              enabled: true,
            ),
          ],
        ),
        dio: badJsonDio,
        logger: StructuredAppLogger(verbose: false),
      );
      expect(
        (await unverifiedProvider.resolveSources(item: movieItem))
            .failureOrNull!
            .code,
        'unauthorized_endpoint',
        reason: 'Policy "$badPolicy" must not authorize playback',
      );
    }
  });

  test('supports POST body pagination when body_template is null and caps subtitles at 20', () async {
    RequestOptions? captured;
    final manySubs = List<Map<String, dynamic>>.generate(
      30,
      (i) => <String, dynamic>{
        'file': 'https://cdn.example-vod.org/sub_$i.vtt',
        'lang': 'en',
        'name': 'Track $i',
      },
    );
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        captured = options;
        return _jsonBytes(<String, dynamic>{
          'status': 200,
          'data': <String, dynamic>{
            'streams': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 's1',
                'protocol': 'hls',
                'playback': <String, dynamic>{
                  'url': 'https://cdn.example-vod.org/master.m3u8',
                },
                'subtitles': manySubs,
              },
            ],
          },
        });
      });

    final reg = DynamicProviderRegistration(
      config: const AdminProviderConfig(
        id: 'post_null_body',
        name: 'PostNullBody',
        supportedTypes: <String>['movie'],
        supportedFormats: <String>['hls'],
      ),
      spec: const DynamicProviderSpec(
        specVersion: '1.0',
        integrationType: ProviderIntegrationType.dynamicHttpJson,
        authMode: ProviderAuthMode.none,
        apiBaseUrl: 'https://api.example-vod.org',
        request: DynamicRequestSpec(
          method: DynamicHttpMethod.post,
          pathTemplate: '/v2/sources',
          bodyTemplate: null,
          pagination: DynamicPaginationConfig(
            enabled: true,
            mode: DynamicPaginationMode.body,
            paramName: 'page',
          ),
        ),
        responseMapping: DynamicResponseMapping(
          itemsPath: 'data.streams',
          fields: DynamicResponseFieldMappings(
            url: 'playback.url',
            formatHint: 'protocol',
            subtitlesPath: 'subtitles',
            subtitleUrl: 'file',
            subtitleLang: 'lang',
            subtitleLabel: 'name',
          ),
          formatDetection: DynamicFormatDetection(
            strategy: FormatDetectionStrategy.fixed,
            fixedFormat: SourceType.hls,
          ),
        ),
      ),
      endpoints: const <AdminPlaybackEndpoint>[
        AdminPlaybackEndpoint(
          id: 'ep1',
          providerId: 'post_null_body',
          contentType: 'movie',
          apiBaseUrl: 'https://api.example-vod.org',
          embedUrlTemplate: 'https://api.example-vod.org/v2/sources',
          licensePolicy: 'explicit_verified',
          enabled: true,
        ),
      ],
    );

    final provider = DynamicHttpSourceProvider(
      registration: reg,
      dio: dio,
      logger: StructuredAppLogger(verbose: false),
    );
    final res = await provider.resolveSourcesPage(item: movieItem, page: 4);
    expect(res.isSuccess, isTrue);
    expect(captured!.data, <String, dynamic>{'page': 4});
    expect(res.valueOrNull!.first.subtitles.length, 20);
    expect(res.valueOrNull!.first.license.name, 'explicit_verified');
    expect(res.valueOrNull!.first.license.isAuthorized, isTrue);
  });

  test('isolates provider failures and respects priority ordering in coordinator', () async {
    final failDio = Dio()
      ..httpClientAdapter = _MockAdapter((_) async => ResponseBody.fromString('{bad', 200));
    final okDio = Dio()
      ..httpClientAdapter = _MockAdapter(
        (_) async => _jsonBytes(<String, dynamic>{
          'status': 200,
          'data': <String, dynamic>{
            'streams': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'ok_1',
                'protocol': 'hls',
                'playback': <String, dynamic>{'url': 'https://cdn.example-vod.org/ok.m3u8'},
              },
            ],
          },
        }),
      );

    final registry = StreamingProviderRegistry();
    final failing = DynamicHttpSourceProvider(
      registration: buildRegistration(priority: 10),
      dio: failDio,
      logger: StructuredAppLogger(verbose: false),
    );
    final working = ConfiguredSourceProviderAdapter(
      delegate: DynamicHttpSourceProvider(
        registration: buildRegistration(priority: 20),
        dio: okDio,
        logger: StructuredAppLogger(verbose: false),
      ),
      providerConfig: const StreamingProviderConfig(
        providerId: 'backup_vod',
        providerName: 'BackupVOD',
        priority: 20,
      ),
    );
    registry.register(working);
    registry.register(failing);

    final active = registry.activeAdaptersFor(movieItem);
    expect(active.first.providerConfig.providerId, 'open_vod');
    expect(active.last.providerConfig.providerId, 'backup_vod');

    final backend = _FakeBackend();
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      registry: registry,
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );

    final res = await coordinator.loadForMedia(movieItem);
    expect(res.isSuccess, isTrue);
    expect(backend.openedSource?.id, 'ok_1');
    await coordinator.dispose();
    await registry.dispose();
  });
}
