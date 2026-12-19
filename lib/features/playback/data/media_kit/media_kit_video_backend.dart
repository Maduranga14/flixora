import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/playable_source.dart';
import '../../domain/video_player_backend.dart';

/// `media_kit` implementation of [VideoPlayerBackend].
///
/// Isolates `libmpv`/`media_kit` specifics from domain and coordinator layers.
class MediaKitVideoBackend implements VideoPlayerBackend {
  MediaKitVideoBackend({required this.logger});

  final AppLogger logger;

  Player? _player;
  VideoController? _videoController;
  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];

  PlaybackState _state = const PlaybackState();
  bool _disposed = false;

  VideoController? get videoController => _videoController;

  @override
  Stream<PlaybackState> get stateStream => _stateController.stream;

  @override
  PlaybackState get currentState => _state;

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {
    if (_disposed || _player != null) return;
    MediaKit.ensureInitialized();
    logger.info(
      'MediaKit',
      'Initializing Player & VideoController (hwdec=$enableHardwareAcceleration)',
    );

    final player = Player();
    final controller = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: enableHardwareAcceleration,
      ),
    );

    _player = player;
    _videoController = controller;

    _subs.addAll([
      player.stream.playing.listen((playing) {
        logger.debug('MediaKit', 'playing=$playing');
        _emit(
          _state.copyWith(
            status: playing
                ? PlaybackStatus.playing
                : (_state.status == PlaybackStatus.loading ||
                        _state.status == PlaybackStatus.error ||
                        _state.status == PlaybackStatus.completed
                    ? _state.status
                    : PlaybackStatus.paused),
          ),
        );
      }),
      player.stream.buffering.listen((buffering) {
        logger.debug('MediaKit', 'buffering=$buffering');
        _emit(_state.copyWith(isBuffering: buffering));
      }),
      player.stream.position.listen((pos) {
        _emit(_state.copyWith(position: pos));
      }),
      player.stream.duration.listen((dur) {
        if (dur > Duration.zero) {
          logger.debug('MediaKit', 'duration=${dur.inSeconds}s');
        }
        if (dur > Duration.zero && _state.status == PlaybackStatus.loading) {
          _emit(
            _state.copyWith(
              duration: dur,
              status: player.state.playing
                  ? PlaybackStatus.playing
                  : PlaybackStatus.ready,
            ),
          );
        } else {
          _emit(_state.copyWith(duration: dur));
        }
      }),
      player.stream.width.listen((w) {
        logger.debug('MediaKit', 'videoWidth=$w');
        _emit(_state.copyWith(width: w));
      }),
      player.stream.height.listen((h) {
        logger.debug('MediaKit', 'videoHeight=$h');
        _emit(_state.copyWith(height: h));
      }),
      player.stream.completed.listen((completed) {
        if (completed) {
          _emit(_state.copyWith(status: PlaybackStatus.completed));
        }
      }),
      player.stream.volume.listen((vol) {
        _emit(_state.copyWith(volume: (vol / 100.0).clamp(0.0, 1.0)));
      }),
      player.stream.error.listen((err) {
        if (err.trim().isEmpty) return;
        logger.warning('MediaKit', 'Playback error: $err');
        _emit(
          _state.copyWith(
            status: PlaybackStatus.error,
            isBuffering: false,
            error: PlaybackFailure(
              message: 'Media playback failed.',
              code: 'media_kit_error',
              cause: err,
            ),
          ),
        );
      }),
    ]);
  }

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {
    if (_disposed) return;
    if (!source.isPlayableAndAuthorized) {
      _emit(
        _state.copyWith(
          status: PlaybackStatus.error,
          error: const PlaybackFailure(
            message: 'Source is not authorized or has expired.',
            code: 'unauthorized_source',
          ),
        ),
      );
      return;
    }

    if (_player == null) {
      await initialize();
    }
    final player = _player;
    if (player == null) return;

    _emit(
      _state.copyWith(
        status: PlaybackStatus.loading,
        position: Duration.zero,
        duration: Duration.zero,
        isBuffering: true,
        clearError: true,
      ),
    );

    final sanitizedUri = source.uri.replace(query: '', userInfo: '');
    logger.info(
      'MediaKit',
      'Opening source id=${source.id} provider=${source.providerName} '
          'type=${source.type.name} uri=$sanitizedUri '
          'headerKeys=${source.headers.keys.toList()}',
    );

    await player.open(
      Media(
        source.uri.toString(),
        httpHeaders: source.headers,
        start: startPosition,
      ),
      play: true,
    );
    logger.info('MediaKit', 'player.open completed for id=${source.id}');
  }

  @override
  Future<void> play() async {
    logger.debug('MediaKit', 'play() called (playerAttached=${_player != null})');
    await _player?.play();
  }

  @override
  Future<void> pause() async {
    logger.debug('MediaKit', 'pause() called (playerAttached=${_player != null})');
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    logger.debug('MediaKit', 'seek(${position.inSeconds}s) called');
    await _player?.seek(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    final clamped = (volume.clamp(0.0, 1.0)) * 100.0;
    logger.debug('MediaKit', 'setVolume(${clamped.toStringAsFixed(0)}%)');
    await _player?.setVolume(clamped);
  }

  @override
  Future<void> stop() async {
    await _player?.stop();
    _emit(
      const PlaybackState(status: PlaybackStatus.idle),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _player?.dispose();
    _player = null;
    _videoController = null;
    await _stateController.close();
  }

  void _emit(PlaybackState next) {
    if (_disposed || _stateController.isClosed) return;
    _state = next;
    _stateController.add(next);
  }
}
