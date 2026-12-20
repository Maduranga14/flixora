import '../../../core/errors/result.dart';
import 'library_models.dart';

/// Offline-first, account-scoped local library contract for watchlist,
/// favourites, playback progress, and viewing history events.
abstract interface class LibraryRepository {
  String get activeAccountId;

  Stream<List<WatchlistItem>> watchWatchlist();
  Future<Result<void>> upsertWatchlistItem(WatchlistItem item);
  Future<Result<void>> removeWatchlistItem(String id);

  Stream<List<FavouriteItem>> watchFavourites();
  Future<Result<void>> upsertFavouriteItem(FavouriteItem item);
  Future<Result<void>> removeFavouriteItem(String id);

  Stream<List<WatchHistoryItem>> watchHistory();
  Future<Result<void>> upsertWatchHistory(WatchHistoryItem item);
  Future<Result<void>> removeWatchHistoryItem(String id);

  Stream<List<WatchHistoryEvent>> watchHistoryEvents();
  Future<Result<void>> recordWatchHistoryEvent(WatchHistoryEvent event);

  Future<Result<Map<String, dynamic>>> getAccountPreferences();
  Future<Result<void>> upsertAccountPreferences(
    Map<String, dynamic> preferences,
  );
}
