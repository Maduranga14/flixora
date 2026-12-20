import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart' hide WatchHistoryEvent;
import '../../../core/database/app_database.dart' as db show WatchHistoryEvent;
import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../discovery/domain/media_item.dart';
import '../domain/library_models.dart';
import '../domain/library_repository.dart';

/// Account-scoped Drift/SQLite implementation of [LibraryRepository].
///
/// Every read, write, tombstone delete, and stream is strictly scoped to
/// [activeAccountId], preventing cross-account data visibility or collisions.
class LocalLibraryRepository implements LibraryRepository {
  LocalLibraryRepository({
    required AppDatabase database,
    required this.logger,
    this.activeAccountId = kGuestAccountId,
    this.onAuthenticatedMutation,
  }) : _db = database;

  final AppDatabase _db;
  final AppLogger logger;
  final void Function()? onAuthenticatedMutation;

  @override
  final String activeAccountId;

  void _notifyMutationIfAuthenticated() {
    if (activeAccountId == kGuestAccountId) return;
    onAuthenticatedMutation?.call();
  }

  String _scopedId(String rawId) {
    final prefix = '$activeAccountId:';
    return rawId.startsWith(prefix) ? rawId : '$prefix$rawId';
  }

  String _domainId(String storageId) {
    final prefix = '$activeAccountId:';
    return storageId.startsWith(prefix)
        ? storageId.substring(prefix.length)
        : storageId;
  }

  @override
  Stream<List<WatchlistItem>> watchWatchlist() {
    final query = _db.select(_db.watchlistEntries)
      ..where(
        (t) => t.accountId.equals(activeAccountId) & t.deletedAt.isNull(),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch().map((rows) => rows.map(_mapWatchlistRow).toList());
  }

  @override
  Future<Result<void>> upsertWatchlistItem(WatchlistItem item) async {
    try {
      final storageId = _scopedId(item.id);
      await _db.transaction(() async {
        // Delete any conflicting row for the same account+natural key if its
        // primary key differs (e.g., tombstone or alternate id).
        await (_db.delete(_db.watchlistEntries)
              ..where(
                (t) =>
                    t.accountId.equals(activeAccountId) &
                    t.provider.equals(item.provider.name) &
                    t.mediaType.equals(item.mediaType.name) &
                    t.externalId.equals(item.externalId) &
                    t.id.equals(storageId).not(),
              ))
            .go();

        await _db.into(_db.watchlistEntries).insertOnConflictUpdate(
              WatchlistEntriesCompanion(
                id: Value(storageId),
                accountId: Value(activeAccountId),
                externalId: Value(item.externalId),
                provider: Value(item.provider.name),
                mediaType: Value(item.mediaType.name),
                title: Value(item.title),
                posterUrl: Value(item.posterUrl),
                status: Value(item.status.name),
                updatedAt: Value(item.updatedAt.toUtc()),
                deletedAt: const Value(null),
                syncState: Value(
                  activeAccountId == kGuestAccountId
                      ? 'local_only'
                      : 'pending_upsert',
                ),
              ),
            );

        await _enqueueOutbox(
          entityType: 'watchlist',
          entityId: storageId,
          operation: 'upsert',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'provider': item.provider.name,
            'media_type': item.mediaType.name,
            'external_id': item.externalId,
            'title': item.title,
            'poster_url': item.posterUrl,
            'status': item.status.name,
            'updated_at': item.updatedAt.toUtc().toIso8601String(),
          },
          timestamp: item.updatedAt.toUtc(),
        );
      });
      _notifyMutationIfAuthenticated();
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
      final storageId = _scopedId(id);
      final now = DateTime.now().toUtc();
      await _db.transaction(() async {
        await (_db.update(_db.watchlistEntries)
              ..where(
                (t) =>
                    t.accountId.equals(activeAccountId) &
                    (t.id.equals(storageId) | t.id.equals(id)),
              ))
            .write(
          WatchlistEntriesCompanion(
            deletedAt: Value(now),
            updatedAt: Value(now),
            syncState: Value(
              activeAccountId == kGuestAccountId
                  ? 'local_only'
                  : 'pending_delete',
            ),
          ),
        );

        await _enqueueOutbox(
          entityType: 'watchlist',
          entityId: storageId,
          operation: 'delete',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'deleted_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          timestamp: now,
        );
      });
      _notifyMutationIfAuthenticated();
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
  Stream<List<FavouriteItem>> watchFavourites() {
    final query = _db.select(_db.favouritesEntries)
      ..where(
        (t) => t.accountId.equals(activeAccountId) & t.deletedAt.isNull(),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch().map((rows) => rows.map(_mapFavouriteRow).toList());
  }

  @override
  Future<Result<void>> upsertFavouriteItem(FavouriteItem item) async {
    try {
      final storageId = _scopedId(item.id);
      await _db.transaction(() async {
        await (_db.delete(_db.favouritesEntries)
              ..where(
                (t) =>
                    t.accountId.equals(activeAccountId) &
                    t.provider.equals(item.provider.name) &
                    t.mediaType.equals(item.mediaType.name) &
                    t.externalId.equals(item.externalId) &
                    t.id.equals(storageId).not(),
              ))
            .go();

        await _db.into(_db.favouritesEntries).insertOnConflictUpdate(
              FavouritesEntriesCompanion(
                id: Value(storageId),
                accountId: Value(activeAccountId),
                externalId: Value(item.externalId),
                provider: Value(item.provider.name),
                mediaType: Value(item.mediaType.name),
                title: Value(item.title),
                posterUrl: Value(item.posterUrl),
                createdAt: Value(item.createdAt.toUtc()),
                updatedAt: Value(item.updatedAt.toUtc()),
                deletedAt: const Value(null),
                syncState: Value(
                  activeAccountId == kGuestAccountId
                      ? 'local_only'
                      : 'pending_upsert',
                ),
              ),
            );

        await _enqueueOutbox(
          entityType: 'favourites',
          entityId: storageId,
          operation: 'upsert',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'provider': item.provider.name,
            'media_type': item.mediaType.name,
            'external_id': item.externalId,
            'title': item.title,
            'poster_url': item.posterUrl,
            'created_at': item.createdAt.toUtc().toIso8601String(),
            'updated_at': item.updatedAt.toUtc().toIso8601String(),
          },
          timestamp: item.updatedAt.toUtc(),
        );
      });
      _notifyMutationIfAuthenticated();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to upsert favourite item', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not save favourite item locally.',
          code: 'favourite_upsert_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Future<Result<void>> removeFavouriteItem(String id) async {
    try {
      final storageId = _scopedId(id);
      final now = DateTime.now().toUtc();
      await _db.transaction(() async {
        await (_db.update(_db.favouritesEntries)
              ..where(
                (t) =>
                    t.accountId.equals(activeAccountId) &
                    (t.id.equals(storageId) | t.id.equals(id)),
              ))
            .write(
          FavouritesEntriesCompanion(
            deletedAt: Value(now),
            updatedAt: Value(now),
            syncState: Value(
              activeAccountId == kGuestAccountId
                  ? 'local_only'
                  : 'pending_delete',
            ),
          ),
        );

        await _enqueueOutbox(
          entityType: 'favourites',
          entityId: storageId,
          operation: 'delete',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'deleted_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          timestamp: now,
        );
      });
      _notifyMutationIfAuthenticated();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to remove favourite item', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not remove favourite item locally.',
          code: 'favourite_delete_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Stream<List<WatchHistoryItem>> watchHistory() {
    final query = _db.select(_db.watchHistoryEntries)
      ..where(
        (t) => t.accountId.equals(activeAccountId) & t.deletedAt.isNull(),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch().map((rows) => rows.map(_mapHistoryRow).toList());
  }

  @override
  Future<Result<void>> upsertWatchHistory(WatchHistoryItem item) async {
    try {
      final storageId = _scopedId(item.id);
      await _db.transaction(() async {
        await _db.into(_db.watchHistoryEntries).insertOnConflictUpdate(
              WatchHistoryEntriesCompanion(
                id: Value(storageId),
                accountId: Value(activeAccountId),
                externalId: Value(item.externalId),
                provider: Value(item.provider.name),
                mediaType: Value(item.mediaType.name),
                title: Value(item.title),
                seasonNumber: Value(item.seasonNumber),
                episodeNumber: Value(item.episodeNumber),
                positionSeconds: Value(item.positionSeconds),
                durationSeconds: Value(item.durationSeconds),
                completed: Value(item.completed),
                progressEpoch: Value(item.progressEpoch),
                updatedAt: Value(item.updatedAt.toUtc()),
                deletedAt: const Value(null),
                syncState: Value(
                  activeAccountId == kGuestAccountId
                      ? 'local_only'
                      : 'pending_upsert',
                ),
              ),
            );

        await _enqueueOutbox(
          entityType: 'watch_progress',
          entityId: storageId,
          operation: 'upsert',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'provider': item.provider.name,
            'media_type': item.mediaType.name,
            'external_id': item.externalId,
            'season_number': item.seasonNumber,
            'episode_number': item.episodeNumber,
            'position_seconds': item.positionSeconds,
            'duration_seconds': item.durationSeconds,
            'completed': item.completed,
            'progress_epoch': item.progressEpoch,
            'updated_at': item.updatedAt.toUtc().toIso8601String(),
          },
          timestamp: item.updatedAt.toUtc(),
        );
      });
      _notifyMutationIfAuthenticated();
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

  @override
  Future<Result<void>> removeWatchHistoryItem(String id) async {
    try {
      final storageId = _scopedId(id);
      final now = DateTime.now().toUtc();
      await _db.transaction(() async {
        await (_db.update(_db.watchHistoryEntries)
              ..where(
                (t) =>
                    t.accountId.equals(activeAccountId) &
                    (t.id.equals(storageId) | t.id.equals(id)),
              ))
            .write(
          WatchHistoryEntriesCompanion(
            deletedAt: Value(now),
            updatedAt: Value(now),
            syncState: Value(
              activeAccountId == kGuestAccountId
                  ? 'local_only'
                  : 'pending_delete',
            ),
          ),
        );

        await _enqueueOutbox(
          entityType: 'watch_progress',
          entityId: storageId,
          operation: 'delete',
          payload: <String, dynamic>{
            'id': storageId,
            'account_id': activeAccountId,
            'deleted_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          timestamp: now,
        );
      });
      _notifyMutationIfAuthenticated();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to remove watch history item', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not remove playback progress locally.',
          code: 'history_delete_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Stream<List<WatchHistoryEvent>> watchHistoryEvents() {
    final query = _db.select(_db.watchHistoryEvents)
      ..where((t) => t.accountId.equals(activeAccountId))
      ..orderBy([(t) => OrderingTerm.desc(t.watchedAt)]);
    return query.watch().map((rows) => rows.map(_mapHistoryEventRow).toList());
  }

  @override
  Future<Result<void>> recordWatchHistoryEvent(WatchHistoryEvent event) async {
    try {
      await _db.transaction(() async {
        await _db.into(_db.watchHistoryEvents).insertOnConflictUpdate(
              WatchHistoryEventsCompanion(
                id: Value(event.id),
                accountId: Value(activeAccountId),
                externalId: Value(event.externalId),
                provider: Value(event.provider.name),
                mediaType: Value(event.mediaType.name),
                title: Value(event.title),
                seasonNumber: Value(event.seasonNumber),
                episodeNumber: Value(event.episodeNumber),
                watchedAt: Value(event.watchedAt.toUtc()),
                durationWatchedSeconds: Value(event.durationWatchedSeconds),
                syncState: Value(
                  activeAccountId == kGuestAccountId
                      ? 'local_only'
                      : 'pending_upsert',
                ),
              ),
            );

        await _enqueueOutbox(
          entityType: 'watch_history',
          entityId: event.id,
          operation: 'upsert',
          payload: <String, dynamic>{
            'id': event.id,
            'account_id': activeAccountId,
            'provider': event.provider.name,
            'media_type': event.mediaType.name,
            'external_id': event.externalId,
            'title': event.title,
            'season_number': event.seasonNumber,
            'episode_number': event.episodeNumber,
            'watched_at': event.watchedAt.toUtc().toIso8601String(),
            'duration_watched_seconds': event.durationWatchedSeconds,
          },
          timestamp: event.watchedAt.toUtc(),
        );
      });
      _notifyMutationIfAuthenticated();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to record watch event', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not record viewing event locally.',
          code: 'watch_event_insert_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Future<Result<Map<String, dynamic>>> getAccountPreferences() async {
    try {
      final row = await (_db.select(_db.accountPreferences)
            ..where((t) => t.accountId.equals(activeAccountId)))
          .getSingleOrNull();
      if (row == null) return const Success<Map<String, dynamic>>({});
      final decoded = jsonDecode(row.preferencesJson);
      if (decoded is Map<String, dynamic>) {
        return Success<Map<String, dynamic>>(decoded);
      }
      return const Success<Map<String, dynamic>>({});
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to read account preferences', e, st);
      return FailureResult<Map<String, dynamic>>(
        DatabaseFailure(
          message: 'Could not read account preferences locally.',
          code: 'account_prefs_read_failed',
          cause: e,
        ),
      );
    }
  }

  @override
  Future<Result<void>> upsertAccountPreferences(
    Map<String, dynamic> preferences,
  ) async {
    try {
      final now = DateTime.now().toUtc();
      final encoded = jsonEncode(preferences);
      await _db.transaction(() async {
        await _db.into(_db.accountPreferences).insertOnConflictUpdate(
              AccountPreferencesCompanion(
                accountId: Value(activeAccountId),
                preferencesJson: Value(encoded),
                updatedAt: Value(now),
                syncState: Value(
                  activeAccountId == kGuestAccountId
                      ? 'local_only'
                      : 'pending_upsert',
                ),
              ),
            );

        await _enqueueOutbox(
          entityType: 'user_preferences',
          entityId: activeAccountId,
          operation: 'upsert',
          payload: <String, dynamic>{
            'user_id': activeAccountId,
            'preferences_json': encoded,
            'updated_at': now.toIso8601String(),
          },
          timestamp: now,
        );
      });
      _notifyMutationIfAuthenticated();
      return const Success<void>(null);
    } catch (e, st) {
      logger.error('LocalLibrary', 'Failed to save account preferences', e, st);
      return FailureResult<void>(
        DatabaseFailure(
          message: 'Could not save account preferences locally.',
          code: 'account_prefs_upsert_failed',
          cause: e,
        ),
      );
    }
  }

  Future<void> _enqueueOutbox({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    required DateTime timestamp,
  }) async {
    final outboxId = '$activeAccountId:$entityType:$entityId';
    await _db.into(_db.pendingSyncOutbox).insertOnConflictUpdate(
          PendingSyncOutboxCompanion(
            id: Value(outboxId),
            accountId: Value(activeAccountId),
            entityType: Value(entityType),
            entityId: Value(entityId),
            operation: Value(operation),
            payloadJson: Value(jsonEncode(payload)),
            createdAt: Value(timestamp),
            attemptCount: const Value(0),
            lastError: const Value(null),
          ),
        );
  }

  WatchlistItem _mapWatchlistRow(WatchlistEntry row) {
    return WatchlistItem(
      id: _domainId(row.id),
      accountId: row.accountId,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      posterUrl: row.posterUrl,
      status: WatchlistStatus.values.byName(row.status),
      updatedAt: row.updatedAt,
      deletedAt: row.deletedAt,
    );
  }

  FavouriteItem _mapFavouriteRow(FavouritesEntry row) {
    return FavouriteItem(
      id: _domainId(row.id),
      accountId: row.accountId,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      posterUrl: row.posterUrl,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      deletedAt: row.deletedAt,
    );
  }

  WatchHistoryItem _mapHistoryRow(WatchHistoryEntry row) {
    return WatchHistoryItem(
      id: _domainId(row.id),
      accountId: row.accountId,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      seasonNumber: row.seasonNumber,
      episodeNumber: row.episodeNumber,
      positionSeconds: row.positionSeconds,
      durationSeconds: row.durationSeconds,
      completed: row.completed,
      progressEpoch: row.progressEpoch,
      updatedAt: row.updatedAt,
      deletedAt: row.deletedAt,
    );
  }

  WatchHistoryEvent _mapHistoryEventRow(db.WatchHistoryEvent row) {
    return WatchHistoryEvent(
      id: row.id,
      accountId: row.accountId,
      externalId: row.externalId,
      provider: MetadataProviderId.values.byName(row.provider),
      mediaType: MediaType.values.byName(row.mediaType),
      title: row.title,
      seasonNumber: row.seasonNumber,
      episodeNumber: row.episodeNumber,
      watchedAt: row.watchedAt,
      durationWatchedSeconds: row.durationWatchedSeconds,
    );
  }
}
