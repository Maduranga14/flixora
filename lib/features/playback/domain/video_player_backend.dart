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
    this.volume = 1.0,
    this.width,
    this.height,
    this.error,
  });

  final PlaybackStatus status;
  final Duration position;
  final Duration duration;
  final bool isBuffering;
  final double volume;
  final int? width;
  final int? height;
  final AppFailure? error;

  PlaybackState copyWith({
    PlaybackStatus? status,
    Duration? position,
    Duration? duration,
    bool? isBuffering,
    double? volume,
    int? width,
    int? height,
    AppFailure? error,
    bool clearError = false,
  }) {
    return PlaybackState(
      status: status ?? this.status,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      isBuffering: isBuffering ?? this.isBuffering,
      volume: volume ?? this.volume,
      width: width ?? this.width,
      height: height ?? this.height,
      error: clearError ? null : (error ?? this.error),
    );
  }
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
  Future<void> setVolume(double volume);
  Future<void> stop();
  Future<void> dispose();
}
