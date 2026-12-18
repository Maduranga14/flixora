import '../../../core/errors/app_failure.dart';
import 'playable_source.dart';

/// Lifecycle states of a [VideoPlayerBackend].
enum PlaybackStatus {
  idle,
  loading,
  ready,
  playing,
  paused,
  buffering,
  completed,
  error,
}

/// Immutable snapshot of current playback state.
class PlaybackState {
  const PlaybackState({
    this.status = PlaybackStatus.idle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.isBuffering = false,
    this.width,
    this.height,
    this.error,
  });

  final PlaybackStatus status;
  final Duration position;
  final Duration duration;
  final bool isBuffering;
  final int? width;
  final int? height;
  final AppFailure? error;
}

/// Platform-independent contract for video playback engines (e.g. `media_kit`).
abstract interface class VideoPlayerBackend {
  Stream<PlaybackState> get stateStream;
  PlaybackState get currentState;

  Future<void> initialize({bool enableHardwareAcceleration = true});
  Future<void> open(PlayableSource source, {Duration? startPosition});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}
