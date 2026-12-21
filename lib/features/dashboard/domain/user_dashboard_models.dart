import '../../discovery/domain/media_item.dart';
import '../../library/domain/library_models.dart';
import '../../library/domain/playback_progress_policy.dart';

/// Real, derived personal statistics for [UserDashboardPage].
class UserDashboardStats {
  const UserDashboardStats({
    this.moviesWatched = 0,
    this.episodesWatched = 0,
    this.totalWatchSeconds = 0,
    this.watchlistCount = 0,
    this.favouritesCount = 0,
    this.inProgressCount = 0,
    this.totalSessionsCount = 0,
    this.lastActivityAt,
  });

  factory UserDashboardStats.fromLibraryData({
    required List<WatchlistItem> watchlist,
    required List<FavouriteItem> favourites,
    required List<WatchHistoryItem> progressItems,
    required List<WatchHistoryEvent> historyEvents,
  }) {
    final activeWatchlist =
        watchlist.where((w) => w.deletedAt == null).toList();
    final activeFavourites =
        favourites.where((f) => f.deletedAt == null).toList();
    final activeProgress =
        progressItems.where((p) => p.deletedAt == null).toList();

    var moviesWatched = 0;
    var episodesWatched = 0;
    var inProgressCount = 0;
    var sumProgressSeconds = 0;
    DateTime? latest;

    void considerDate(DateTime dt) {
      if (latest == null || dt.isAfter(latest!)) {
        latest = dt;
      }
    }

    for (final p in activeProgress) {
      considerDate(p.updatedAt);
      if (p.positionSeconds > 0) {
        sumProgressSeconds += p.positionSeconds;
      }
      final completed =
          p.completed ||
          isPlaybackCompleted(
            positionSeconds: p.positionSeconds,
            durationSeconds: p.durationSeconds,
          );
      if (completed) {
        if (p.mediaType == MediaType.movie) {
          moviesWatched++;
        } else {
          episodesWatched++;
        }
      } else if (shouldShowInContinueWatching(p)) {
        inProgressCount++;
      }
    }

    var sumEventSeconds = 0;
    for (final evt in historyEvents) {
      considerDate(evt.watchedAt);
      if (evt.durationWatchedSeconds > 0) {
        sumEventSeconds += evt.durationWatchedSeconds;
      }
    }

    return UserDashboardStats(
      moviesWatched: moviesWatched,
      episodesWatched: episodesWatched,
      totalWatchSeconds:
          sumEventSeconds > 0 ? sumEventSeconds : sumProgressSeconds,
      watchlistCount: activeWatchlist.length,
      favouritesCount: activeFavourites.length,
      inProgressCount: inProgressCount,
      totalSessionsCount: historyEvents.length,
      lastActivityAt: latest,
    );
  }

  final int moviesWatched;
  final int episodesWatched;
  final int totalWatchSeconds;
  final int watchlistCount;
  final int favouritesCount;
  final int inProgressCount;
  final int totalSessionsCount;
  final DateTime? lastActivityAt;
}
