import '../../../core/errors/result.dart';
import 'library_models.dart';

/// Offline-first local library contract for watchlist and playback progress.
abstract interface class LibraryRepository {
  Stream<List<WatchlistItem>> watchWatchlist();
  Future<Result<void>> upsertWatchlistItem(WatchlistItem item);
  Future<Result<void>> removeWatchlistItem(String id);

  Stream<List<WatchHistoryItem>> watchHistory();
  Future<Result<void>> upsertWatchHistory(WatchHistoryItem item);
}
