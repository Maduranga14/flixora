import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../discovery/presentation/providers/discovery_providers.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../../library/domain/library_models.dart';
import '../../../sync/domain/cloud_sync_port.dart';
import '../../domain/user_dashboard_models.dart';

/// Real-time personal statistics derived from Drift-backed library providers.
final userDashboardStatsProvider = Provider<UserDashboardStats>((ref) {
  final watchlist =
      ref.watch(watchlistStreamProvider).value ?? const <WatchlistItem>[];
  final favourites =
      ref.watch(favouritesStreamProvider).value ?? const <FavouriteItem>[];
  final progress =
      ref.watch(watchHistoryStreamProvider).value ?? const <WatchHistoryItem>[];
  final events =
      ref.watch(watchHistoryEventsStreamProvider).value ??
      const <WatchHistoryEvent>[];

  return UserDashboardStats.fromLibraryData(
    watchlist: watchlist,
    favourites: favourites,
    progressItems: progress,
    historyEvents: events,
  );
});

/// Count of pending cloud-sync outbox items for the active authenticated account.
///
/// Always emits `0` in Guest Mode.
final pendingSyncCountProvider = StreamProvider<int>((ref) {
  final accountId = ref.watch(activeAccountIdProvider);
  if (accountId == kGuestAccountId || accountId.trim().isEmpty) {
    return Stream<int>.value(0);
  }
  final db = ref.watch(appDatabaseProvider);
  return (db.select(db.pendingSyncOutbox)
        ..where((t) => t.accountId.equals(accountId)))
      .watch()
      .map((rows) => rows.length);
});

/// Reactive cloud-sync status snapshot from [cloudSyncPortProvider].
final cloudSyncStatusProvider = StreamProvider<SyncStatusSnapshot>((ref) async* {
  final syncPort = ref.watch(cloudSyncPortProvider);
  yield syncPort.currentSyncStatus;
  yield* syncPort.syncStatusStream;
});
