import 'dart:async';

import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVideoPlayerBackend implements VideoPlayerBackend {
  _FakeVideoPlayerBackend({this.failingIds = const <String>{}});

  final Set<String> failingIds;
  final StreamController<PlaybackState> _controller =
      StreamController<PlaybackState>.broadcast();

  PlaybackState _state = const PlaybackState();
  final List<String> openedIds = <String>[];
  bool disposed = false;

  @override
  Stream<PlaybackState> get stateStream => _controller.stream;

  @override
  PlaybackState get currentState => _state;

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {
    openedIds.add(source.id);
    if (failingIds.contains(source.id)) {
      _emit(
        _state.copyWith(
          status: PlaybackStatus.error,
          error: PlaybackFailure(message: 'Failed ${source.id}'),
        ),
      );
      return;
    }
    _emit(
      _state.copyWith(
        status: PlaybackStatus.playing,
        position: startPosition ?? Duration.zero,
        duration: const Duration(minutes: 10),
        clearError: true,
      ),
    );
  }

  @override
  Future<void> pause() async =>
      _emit(_state.copyWith(status: PlaybackStatus.paused));

  @override
  Future<void> play() async =>
      _emit(_state.copyWith(status: PlaybackStatus.playing));

  @override
  Future<void> seek(Duration position) async =>
      _emit(_state.copyWith(position: position));

  @override
  Future<void> setVolume(double volume) async =>
      _emit(_state.copyWith(volume: volume));

  @override
  Future<void> stop() async =>
      _emit(const PlaybackState(status: PlaybackStatus.idle));

  @override
  Future<void> dispose() async {
    disposed = true;
    await _controller.close();
  }

  void _emit(PlaybackState next) {
    _state = next;
    if (!_controller.isClosed) {
      _controller.add(next);
    }
  }
}

PlayableSource _source(String id, int height, {bool authorized = true}) {
  return PlayableSource(
    id: id,
    providerName: 'Test',
    type: SourceType.directHttp,
    uri: Uri.parse('https://example.com/$id.mp4'),
    license: SourceLicenseInfo(name: 'PD', isAuthorized: authorized),
    qualityHeight: height,
  );
}

void main() {
  test('auto-selects best source and falls back automatically without loops', () async {
    final backend = _FakeVideoPlayerBackend(failingIds: {'best_1080'});
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );

    final s1080 = _source('best_1080', 1080);
    final s720 = _source('fallback_720', 720);

    final res = await coordinator.loadAndPlay([s720, s1080]);
    expect(res.isSuccess, isTrue);
    expect(backend.openedIds, ['best_1080', 'fallback_720']);
    expect(coordinator.activeSource?.id, 'fallback_720');
    expect(coordinator.currentPlaybackState.status, PlaybackStatus.playing);

    // Manual switch preserves position
    await backend.seek(const Duration(seconds: 42));
    await coordinator.switchSource(_source('manual_480', 480));
    expect(coordinator.activeSource?.id, 'manual_480');
    expect(
      coordinator.currentPlaybackState.position,
      const Duration(seconds: 42),
    );

    await coordinator.dispose();
    expect(backend.disposed, isTrue);
  });

  test('returns meaningful failure when no authorized sources exist', () async {
    final backend = _FakeVideoPlayerBackend();
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );
    addTearDown(coordinator.dispose);

    final res = await coordinator.loadAndPlay([
      _source('unauth', 1080, authorized: false),
    ]);
    expect(res.isFailure, isTrue);
    expect(res.failureOrNull!.code, 'no_authorized_sources');
    expect(coordinator.currentPlaybackState.status, PlaybackStatus.error);
    expect(
      coordinator.currentPlaybackState.error?.code,
      'no_authorized_sources',
    );
    expect(backend.openedIds, isEmpty);
  });

  test('terminates cleanly when all sources fail without infinite loop', () async {
    final backend = _FakeVideoPlayerBackend(failingIds: {'a', 'b'});
    final coordinator = DefaultPlaybackCoordinator(
      providers: const [],
      backend: backend,
      logger: StructuredAppLogger(verbose: false),
    );
    addTearDown(coordinator.dispose);

    final res = await coordinator.loadAndPlay([
      _source('a', 1080),
      _source('b', 720),
    ]);
    expect(res.isFailure, isTrue);
    expect(backend.openedIds, ['a', 'b']);
  });
}
