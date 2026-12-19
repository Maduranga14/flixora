import '../../../core/errors/result.dart';
import '../../discovery/domain/media_item.dart';
import 'playable_source.dart';
import 'video_player_backend.dart';

/// Coordinates source discovery, ranking, manual switching, and automatic
/// fallback across independent [SourceProvider]s and a [VideoPlayerBackend].
abstract interface class PlaybackCoordinator {
  Stream<PlaybackState> get playbackStateStream;
  PlaybackState get currentPlaybackState;
  PlayableSource? get activeSource;
  List<PlayableSource> get availableSources;
  VideoPlayerBackend get backend;

  Future<Result<void>> loadForMedia(
    MediaItem item, {
    int? seasonNumber,
    int? episodeNumber,
    Duration? startPosition,
  });

  Future<Result<void>> loadAndPlay(
    List<PlayableSource> candidates, {
    Duration? startPosition,
  });

  Future<Result<void>> switchSource(PlayableSource source);
  Future<void> retryActiveOrNext();
  Future<void> dispose();
}
