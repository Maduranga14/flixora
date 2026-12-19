import 'dart:async';

import 'package:dio/dio.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../discovery/domain/media_item.dart';
import '../domain/playable_source.dart';
import '../domain/playback_coordinator.dart';
import '../domain/source_provider.dart';
import '../domain/source_ranker.dart';
import '../domain/streaming_provider_adapter.dart';
import '../domain/streaming_provider_registry.dart';
import '../domain/video_player_backend.dart';

/// Production implementation of [PlaybackCoordinator] supporting automatic
/// source ranking, manual source switching, and loop-free fallback.
class DefaultPlaybackCoordinator implements PlaybackCoordinator {
  DefaultPlaybackCoordinator({
    required this.providers,
    required this.backend,
    required this.logger,
    this.registry,
    this.ranker = const SourceRanker(),
    this.openTimeout = const Duration(seconds: 20),
  }) {
    _backendSub = backend.stateStream.listen(_onBackendState);
  }

  final List<SourceProvider> providers;
  final StreamingProviderRegistry? registry;
  @override
  final VideoPlayerBackend backend;
  final AppLogger logger;
  final SourceRanker ranker;
  final Duration openTimeout;

  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  final Set<String> _attemptedSourceIds = <String>{};

  StreamSubscription<PlaybackState>? _backendSub;
  CancelToken? _resolveCancelToken;
  Timer? _openWatchdog;

  List<PlayableSource> _availableSources = <PlayableSource>[];
  PlayableSource? _activeSource;
  PlaybackFailure? _coordinatorError;
  Duration? _pendingStartPosition;
  bool _isFallbackInProgress = false;
  bool _disposed = false;

  @override
  Stream<PlaybackState> get playbackStateStream => _stateController.stream;

  @override
  PlaybackState get currentPlaybackState {
    final err = _coordinatorError;
    if (err != null) {
      return backend.currentState.copyWith(
        status: PlaybackStatus.error,
        isBuffering: false,
        error: err,
      );
    }
    return backend.currentState;
  }

  @override
  PlayableSource? get activeSource => _activeSource;

  @override
  List<PlayableSource> get availableSources =>
      List<PlayableSource>.unmodifiable(_availableSources);

  @override
  Future<Result<void>> loadForMedia(
    MediaItem item, {
    int? seasonNumber,
    int? episodeNumber,
    Duration? startPosition,
  }) async {
    _resolveCancelToken?.cancel('new_load');
    final token = CancelToken();
    _resolveCancelToken = token;

    final List<SourceProvider> activeProviders = registry != null
        ? registry!.activeAdaptersFor(item)
        : providers;

    final results = await Future.wait(
      activeProviders.map((p) async {
        final sw = Stopwatch()..start();
        final res = await p.resolveSources(
          item: item,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          cancelToken: token,
        );
        sw.stop();
        if (registry != null && p is StreamingProviderAdapter) {
          final id = p.providerConfig.providerId;
          final effectiveConfig = registry!.getConfig(id) ?? p.providerConfig;
          res.fold(
            onSuccess: (list) {
              final supportedCount = list
                  .where((s) => effectiveConfig.supportedFormats.contains(s.type))
                  .length;
              registry!.recordSuccess(
                id,
                sourceCount: supportedCount,
                latency: sw.elapsed,
              );
            },
            onFailure: (f) =>
                registry!.recordFailure(id, f, latency: sw.elapsed),
          );
        }
        return (provider: p, result: res);
      }),
    );

    if (_disposed || token.isCancelled) {
      return const FailureResult<void>(
        PlaybackFailure(message: 'Playback load cancelled.', code: 'cancelled'),
      );
    }

    final collected = <PlayableSource>[];
    for (final entry in results) {
      final p = entry.provider;
      entry.result.fold(
        onSuccess: (list) {
          if (registry != null && p is StreamingProviderAdapter) {
            final effectiveConfig =
                registry!.getConfig(p.providerConfig.providerId) ??
                    p.providerConfig;
            collected.addAll(
              list.where(
                (s) => effectiveConfig.supportedFormats.contains(s.type),
              ),
            );
          } else {
            collected.addAll(list);
          }
        },
        onFailure: (f) => logger.warning(
          'PlaybackCoordinator',
          'Provider ${p.providerName} failed: ${f.message}',
        ),
      );
    }

    return loadAndPlay(collected, startPosition: startPosition);
  }

  @override
  Future<Result<void>> loadAndPlay(
    List<PlayableSource> candidates, {
    Duration? startPosition,
  }) async {
    _openWatchdog?.cancel();
    _attemptedSourceIds.clear();
    _pendingStartPosition = startPosition;
    _availableSources = ranker.rank(candidates);

    if (_availableSources.isEmpty) {
      const failure = PlaybackFailure(
        message: 'No authorized playable sources found for this title.',
        code: 'no_authorized_sources',
      );
      _emitError(failure);
      return const FailureResult<void>(failure);
    }

    await backend.initialize();
    return _tryOpenSource(_availableSources.first, startPosition: startPosition);
  }

  @override
  Future<Result<void>> switchSource(PlayableSource source) async {
    if (!source.isPlayableAndAuthorized) {
      return const FailureResult<void>(
        PlaybackFailure(
          message: 'Selected source is not authorized or has expired.',
          code: 'unauthorized_source',
        ),
      );
    }

    final resumeAt = backend.currentState.position > const Duration(seconds: 2)
        ? backend.currentState.position
        : _pendingStartPosition;
    _pendingStartPosition = resumeAt;

    return _tryOpenSource(source, startPosition: resumeAt);
  }

  @override
  Future<void> retryActiveOrNext() async {
    _attemptedSourceIds.clear();
    final active = _activeSource;
    if (active != null && active.isPlayableAndAuthorized) {
      await _tryOpenSource(active, startPosition: _pendingStartPosition);
      return;
    }
    if (_availableSources.isNotEmpty) {
      await _tryOpenSource(
        _availableSources.first,
        startPosition: _pendingStartPosition,
      );
    }
  }

  Future<Result<void>> _tryOpenSource(
    PlayableSource source, {
    Duration? startPosition,
  }) async {
    if (_disposed) {
      return const FailureResult<void>(
        PlaybackFailure(message: 'Coordinator disposed.', code: 'disposed'),
      );
    }

    _openWatchdog?.cancel();
    _coordinatorError = null;
    _activeSource = source;
    _attemptedSourceIds.add(source.id);
    final sanitizedUri = source.uri.replace(query: '', userInfo: '');
    logger.info(
      'PlaybackCoordinator',
      'Selected provider=${source.providerName} id=${source.id} uri=$sanitizedUri',
    );

    _openWatchdog = Timer(openTimeout, () {
      if (_disposed) return;
      if (backend.currentState.status == PlaybackStatus.loading) {
        logger.warning(
          'PlaybackCoordinator',
          'Timed out opening ${source.id}, attempting fallback',
        );
        unawaited(_triggerFallback());
      }
    });

    await backend.open(source, startPosition: startPosition);

    if (backend.currentState.status == PlaybackStatus.error) {
      await _triggerFallback();
      if (backend.currentState.status == PlaybackStatus.error) {
        return FailureResult<void>(
          backend.currentState.error ??
              const PlaybackFailure(message: 'All playback sources failed.'),
        );
      }
    }

    return const Success<void>(null);
  }

  void _onBackendState(PlaybackState state) {
    if (_disposed) return;
    if (state.status == PlaybackStatus.playing ||
        state.status == PlaybackStatus.ready ||
        state.status == PlaybackStatus.paused ||
        state.status == PlaybackStatus.completed ||
        state.status == PlaybackStatus.error) {
      _openWatchdog?.cancel();
    }

    if (state.status == PlaybackStatus.error && !_isFallbackInProgress) {
      unawaited(_triggerFallback());
      return;
    }

    if (!_stateController.isClosed) {
      _coordinatorError = null;
      _stateController.add(state);
    }
  }

  Future<void> _triggerFallback() async {
    if (_disposed || _isFallbackInProgress) return;
    _isFallbackInProgress = true;
    _openWatchdog?.cancel();

    try {
      PlayableSource? nextCandidate;
      for (final s in _availableSources) {
        if (!_attemptedSourceIds.contains(s.id) && s.isPlayableAndAuthorized) {
          nextCandidate = s;
          break;
        }
      }

      if (nextCandidate == null) {
        const exhausted = PlaybackFailure(
          message: 'All available authorized sources failed to play.',
          code: 'all_sources_failed',
        );
        _emitError(exhausted);
        return;
      }

      logger.info(
        'PlaybackCoordinator',
        'Falling back from ${_activeSource?.id} to ${nextCandidate.id}',
      );
      await _tryOpenSource(
        nextCandidate,
        startPosition: _pendingStartPosition,
      );
    } finally {
      _isFallbackInProgress = false;
    }
  }

  void _emitError(PlaybackFailure failure) {
    if (_disposed) return;
    _coordinatorError = failure;
    final nextState = backend.currentState.copyWith(
      status: PlaybackStatus.error,
      isBuffering: false,
      error: failure,
    );
    if (!_stateController.isClosed) {
      _stateController.add(nextState);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _openWatchdog?.cancel();
    _resolveCancelToken?.cancel('disposed');
    await _backendSub?.cancel();
    await backend.dispose();
    await _stateController.close();
  }
}
