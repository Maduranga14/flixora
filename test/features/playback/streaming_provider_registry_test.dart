import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/provider_health.dart';
import 'package:flixora/features/playback/domain/streaming_provider_adapter.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAdapter implements StreamingProviderAdapter {
  _TestAdapter({
    required this.providerConfig,
    this.sourcesToReturn = const <PlayableSource>[],
    this.failureToReturn,
  });

  @override
  final StreamingProviderConfig providerConfig;

  final List<PlayableSource> sourcesToReturn;
  final AppFailure? failureToReturn;
  int resolveCalls = 0;

  @override
  String get providerName => providerConfig.providerName;

  @override
  bool supports(MediaItem item) =>
      providerConfig.enabled &&
      providerConfig.supportedMediaTypes.contains(item.mediaType);

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  }) async {
    resolveCalls++;
    if (failureToReturn != null) {
      return FailureResult<List<PlayableSource>>(failureToReturn!);
    }
    return Success<List<PlayableSource>>(sourcesToReturn);
  }
}

class _FakeBackend implements VideoPlayerBackend {
  _FakeBackend({this.failingIds = const <String>{}});

  final Set<String> failingIds;
  final _controller = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = const PlaybackState();
  final List<String> openedIds = <String>[];

  @override
  PlaybackState get currentState => _state;

  @override
  Stream<PlaybackState> get stateStream => _controller.stream;

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {
    openedIds.add(source.id);
    if (failingIds.contains(source.id)) {
      _state = _state.copyWith(
        status: PlaybackStatus.error,
        error: PlaybackFailure(message: 'Failed ${source.id}'),
      );
      _controller.add(_state);
      return;
    }
    _state = _state.copyWith(
      status: PlaybackStatus.playing,
      duration: const Duration(minutes: 10),
      clearError: true,
    );
    _controller.add(_state);
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

PlayableSource _source(String id, SourceType type, int height) {
  return PlayableSource(
    id: id,
    providerName: 'Test',
    type: type,
    uri: Uri.parse('https://example.com/$id'),
    license: const SourceLicenseInfo(name: 'Public Domain', isAuthorized: true),
    contentKind: SourceContentKind.fullMovie,
    qualityHeight: height,
  );
}

void main() {
  const movieItem = MediaItem(
    externalId: '1',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Test Movie',
  );

  const animeItem = MediaItem(
    externalId: '2',
    provider: MetadataProviderId.anilist,
    mediaType: MediaType.anime,
    title: 'Test Anime',
  );

  test('supports registering, unregistering, and filtering by mediaType and enabled state', () async {
    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);

    final movieOnly = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'movies_only',
        providerName: 'Movies Only',
        supportedMediaTypes: {MediaType.movie},
      ),
    );
    final allMedia = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'all_media',
        providerName: 'All Media',
      ),
    );

    registry.register(movieOnly);
    registry.register(allMedia);
    expect(registry.registeredAdapters, hasLength(2));
    expect(registry.activeAdaptersFor(movieItem), hasLength(2));
    expect(registry.activeAdaptersFor(animeItem), hasLength(1));

    // Disabling prevents querying
    registry.setEnabled('movies_only', false);
    expect(registry.activeAdaptersFor(movieItem), hasLength(1));
    expect(
      registry.activeAdaptersFor(movieItem).single.providerConfig.providerId,
      'all_media',
    );

    // Unregistering removes completely
    expect(registry.unregister('all_media'), isTrue);
    expect(registry.registeredAdapters, hasLength(1));
  });

  test('disabling a provider prevents coordinator from querying it and preserves fallback', () async {
    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);

    final disabledAdapter = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'disabled_p',
        providerName: 'Disabled Provider',
        enabled: false,
      ),
      sourcesToReturn: [_source('should_not_query', SourceType.hls, 1080)],
    );

    final failingAdapter = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'primary_p',
        providerName: 'Primary Provider',
      ),
      sourcesToReturn: [_source('primary_hls', SourceType.hls, 1080)],
    );

    final fallbackAdapter = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'backup_p',
        providerName: 'Backup Provider',
        supportedFormats: {SourceType.directHttp},
      ),
      sourcesToReturn: [
        _source('backup_hls_filtered', SourceType.hls, 1080),
        _source('backup_mp4', SourceType.directHttp, 720),
      ],
    );

    registry.register(disabledAdapter);
    registry.register(failingAdapter);
    registry.register(fallbackAdapter);

    final backend = _FakeBackend(failingIds: {'primary_hls'});
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      registry: registry,
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );
    addTearDown(coordinator.dispose);

    final res = await coordinator.loadForMedia(movieItem);
    expect(res.isSuccess, isTrue);

    // Disabled provider was never queried
    expect(disabledAdapter.resolveCalls, 0);
    expect(failingAdapter.resolveCalls, 1);
    expect(fallbackAdapter.resolveCalls, 1);

    // HLS from backup_p was filtered out by supportedFormats, so fallback chose backup_mp4
    expect(backend.openedIds, ['primary_hls', 'backup_mp4']);
    expect(coordinator.activeSource?.id, 'backup_mp4');
    expect(
      registry.healthReports['primary_p']?.status,
      ProviderHealthStatus.healthy,
    );
    expect(
      registry.healthReports['backup_p']?.sourcesResolvedLastRun,
      1,
    );
  });

  test('tracks provider health status across failures and recovery', () async {
    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);

    final flaky = _TestAdapter(
      providerConfig: const StreamingProviderConfig(
        providerId: 'flaky',
        providerName: 'Flaky Provider',
      ),
      failureToReturn: const NetworkFailure(message: 'timeout'),
    );
    registry.register(flaky);
    expect(
      registry.healthReports['flaky']?.status,
      ProviderHealthStatus.unknown,
    );

    final backend = _FakeBackend();
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      registry: registry,
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );
    addTearDown(coordinator.dispose);

    await coordinator.loadForMedia(movieItem);
    expect(
      registry.healthReports['flaky']?.status,
      ProviderHealthStatus.degraded,
    );

    await coordinator.loadForMedia(movieItem);
    await coordinator.loadForMedia(movieItem);
    expect(
      registry.healthReports['flaky']?.status,
      ProviderHealthStatus.unavailable,
    );
    expect(registry.healthReports['flaky']?.consecutiveFailures, 3);

    registry.recordSuccess('flaky', sourceCount: 2);
    expect(
      registry.healthReports['flaky']?.status,
      ProviderHealthStatus.healthy,
    );
    expect(registry.healthReports['flaky']?.consecutiveFailures, 0);
  });
}
