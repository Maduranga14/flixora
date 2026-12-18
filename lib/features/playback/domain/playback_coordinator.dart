import '../../../core/errors/result.dart';
import 'playable_source.dart';
import 'video_player_backend.dart';

/// Coordinates source selection, manual switching, and automatic fallback
/// across independent [SourceProvider]s and a [VideoPlayerBackend].
abstract interface class PlaybackCoordinator {
  Stream<PlaybackState> get playbackStateStream;
  PlayableSource? get activeSource;
  List<PlayableSource> get availableSources;

  Future<Result<void>> loadAndPlay(
    List<PlayableSource> candidates, {
    Duration? startPosition,
  });

  Future<Result<void>> switchSource(PlayableSource source);
  Future<void> dispose();
}
