import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../discovery/domain/media_item.dart';
import '../domain/library_models.dart';
import '../domain/library_repository.dart';

/// Drift/SQLite implementation of [LibraryRepository].
///
/// Operates 100% offline with zero dependency on remote cloud services.
class LocalLibraryRepository implements LibraryRepository {
  LocalLibraryRepository({
    required AppDatabase database,
    required this.logger,
  }) : _db = database;

  final AppDatabase _db;
  final AppLogger logger;

  @override
  Stream<List<WatchlistItem>> watchWatchlist() {
    final query = _db.select(_db.watchlistEntries)
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch().map((rows) => rows.map(_mapWatchlistRow).toList());
  }

  @override
  Future<Result<void>> upsertWatchlistItem(WatchlistItem item) async {
    try {
      await _db.into(_db.watchlistEntries).insert(
            WatchlistEntriesCompanion(
              id: Value(item.id),
              externalId: Value(item.externalId),
              provider: Value(item.provider.name),
              mediaType: Value(item.mediaType.name),
              title: Value(item.title),
              posterUrl: Value(item.posterUrl),
              status: Value(item.status.name),
              updatedAt: Value(item.updatedAt.toUtc()),
            ),
            mode: InsertMode.insertOrReplace,
          );
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to upsert watchlist item', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not save watchlist item locally.',
          code: 'watchlist_upsert_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Future<Result<void>> removeWatchlistItem(String id) async {
    try {
      await (_db.delete(_db.watchlistEntries)..where((t) => t.id.equals(id)))
          .go();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to remove watchlist item', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not remove watchlist item locally.',
          code: 'watchlist_delete_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Stream<List<WatchHistoryItem>> watchHistory() {
    final query = _db.select(_db.watchHistoryEntries)
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch().map((rows) => rows.map(_mapHistoryRow).toList());
  }

  @override
  Future<Result<void>> upsertWatchHistory(WatchHistoryItem item) async {
    try {
      await _db.into(_db.watchHistoryEntries).insertOnConflictUpdate(
            WatchHistoryEntriesCompanion(
              id: Value(item.id),
              externalId: Value(item.externalId),
              provider: Value(item.provider.name),
              mediaType: Value(item.mediaType.name),
              title: Value(item.title),
              seasonNumber: Value(item.seasonNumber),
              episodeNumber: Value(item.episodeNumber),
              positionSeconds: Value(item.positionSeconds),
              durationSeconds: Value(item.durationSeconds),
              completed: Value(item.completed),
              updatedAt: Value(item.updatedAt.toUtc()),
            ),
          );
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to upsert watch history', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not save playback progress locally.',
          code: 'history_upsert_failed',
          cause: e,
        ),
      );
    }
  }

  WatchlistItem _mapWatchlistRow(WatchlistEntry row) {
    return WatchlistItem(
      id: row.id,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      posterUrl: row.posterUrl,
      status: WatchlistStatus.values.byName(row.status),
      updatedAt: row.updatedAt,
    );
  }

  WatchHistoryItem _mapHistoryRow(WatchHistoryEntry row) {
    return WatchHistoryItem(
      id: row.id,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      seasonNumber: row.seasonNumber,
      episodeNumber: row.episodeNumber,
      positionSeconds: row.positionSeconds,
      durationSeconds: row.durationSeconds,
      completed: row.completed,
      updatedAt: row.updatedAt,
    );
  }
}
