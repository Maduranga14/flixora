import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../library/domain/library_models.dart';
import '../domain/guest_merge_models.dart';

/// Idempotent, transaction-safe service for inspecting and merging guest-owned
/// local data into an authenticated account upon explicit user confirmation.
class GuestMergeService {
  GuestMergeService({
    required AppDatabase database,
    required this.logger,
  }) : _db = database;

  final AppDatabase _db;
  final AppLogger logger;

  String _stripPrefix(String storageId, String accountId) {
    final prefix = '$accountId:';
    return storageId.startsWith(prefix)
        ? storageId.substring(prefix.length)
        : storageId;
  }

  String _targetId(String targetAccountId, String rawId) {
    final domainId = _stripPrefix(rawId, kGuestAccountId);
    final targetPrefix = '$targetAccountId:';
    return domainId.startsWith(targetPrefix)
        ? domainId
        : '$targetPrefix$domainId';
  }

  Future<GuestDataSummary> inspectGuestData() async {
    final wl = await (_db.select(_db.watchlistEntries)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .get();
    final fav = await (_db.select(_db.favouritesEntries)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .get();
    final prog = await (_db.select(_db.watchHistoryEntries)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .get();
    final evts = await (_db.select(_db.watchHistoryEvents)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .get();
    final prefs = await (_db.select(_db.accountPreferences)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .getSingleOrNull();
    final prefsCount = prefs == null
        ? 0
        : (_decodePrefsMap(prefs.preferencesJson).isNotEmpty ? 1 : 0);
    final outbox = await (_db.select(_db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(kGuestAccountId)))
        .get();

    return GuestDataSummary(
      watchlistCount: wl.length,
      favouritesCount: fav.length,
      progressCount: prog.length,
      historyEventsCount: evts.length,
      preferencesCount: prefsCount,
      outboxCount: outbox.length,
    );
  }

  /// Merges all `'guest'` rows and outbox entries into [targetAccountId] within
  /// a single atomic Drift transaction.
  ///
  /// Re-running this method is idempotent. Guest records are removed only at
  /// the end of the committed transaction.
  Future<Result<GuestMergeResult>> mergeGuestDataToAccount(
    String targetAccountId, {
    Future<void> Function()? beforeDeleteGuestHook,
  }) async {
    if (targetAccountId.trim().isEmpty || targetAccountId == kGuestAccountId) {
      return const FailureResult<GuestMergeResult>(
        ValidationFailure(
          message: 'Cannot merge guest data without an authenticated account.',
          code: 'invalid_merge_target',
        ),
      );
    }

    try {
      var mergedWl = 0;
      var mergedFav = 0;
      var mergedProg = 0;
      var mergedEvts = 0;
      var mergedPrefs = 0;
      var rewrittenOutbox = 0;

      await _db.transaction(() async {
        // 1. Merge WatchlistEntries
        final guestWatchlist = await (_db.select(_db.watchlistEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get();
        for (final g in guestWatchlist) {
          final targetStorageId = _targetId(targetAccountId, g.id);
          final existing = await (_db.select(_db.watchlistEntries)
                ..where(
                  (t) =>
                      t.accountId.equals(targetAccountId) &
                      t.provider.equals(g.provider) &
                      t.mediaType.equals(g.mediaType) &
                      t.externalId.equals(g.externalId),
                ))
              .getSingleOrNull();

          final winner = existing == null
              ? g
              : (_shouldGuestWinTimestamp(
                  guestUpdatedAt: g.updatedAt,
                  targetUpdatedAt: existing.updatedAt,
                  guestDeletedAt: g.deletedAt,
                  targetDeletedAt: existing.deletedAt,
                )
                  ? g
                  : existing);

          await _db.into(_db.watchlistEntries).insertOnConflictUpdate(
                WatchlistEntriesCompanion(
                  id: Value(existing?.id ?? targetStorageId),
                  accountId: Value(targetAccountId),
                  externalId: Value(winner.externalId),
                  provider: Value(winner.provider),
                  mediaType: Value(winner.mediaType),
                  title: Value(winner.title),
                  posterUrl: Value(winner.posterUrl),
                  status: Value(winner.status),
                  updatedAt: Value(winner.updatedAt.toUtc()),
                  deletedAt: Value(winner.deletedAt?.toUtc()),
                  syncState: Value(
                    winner.deletedAt != null
                        ? 'pending_delete'
                        : 'pending_upsert',
                  ),
                ),
              );
          mergedWl++;
        }

        // 2. Merge FavouritesEntries
        final guestFavourites = await (_db.select(_db.favouritesEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get();
        for (final g in guestFavourites) {
          final targetStorageId = _targetId(targetAccountId, g.id);
          final existing = await (_db.select(_db.favouritesEntries)
                ..where(
                  (t) =>
                      t.accountId.equals(targetAccountId) &
                      t.provider.equals(g.provider) &
                      t.mediaType.equals(g.mediaType) &
                      t.externalId.equals(g.externalId),
                ))
              .getSingleOrNull();

          final winner = existing == null
              ? g
              : (_shouldGuestWinTimestamp(
                  guestUpdatedAt: g.updatedAt,
                  targetUpdatedAt: existing.updatedAt,
                  guestDeletedAt: g.deletedAt,
                  targetDeletedAt: existing.deletedAt,
                )
                  ? g
                  : existing);

          final earliestCreated = existing == null
              ? g.createdAt
              : (g.createdAt.isBefore(existing.createdAt)
                  ? g.createdAt
                  : existing.createdAt);

          await _db.into(_db.favouritesEntries).insertOnConflictUpdate(
                FavouritesEntriesCompanion(
                  id: Value(existing?.id ?? targetStorageId),
                  accountId: Value(targetAccountId),
                  externalId: Value(winner.externalId),
                  provider: Value(winner.provider),
                  mediaType: Value(winner.mediaType),
                  title: Value(winner.title),
                  posterUrl: Value(winner.posterUrl),
                  createdAt: Value(earliestCreated.toUtc()),
                  updatedAt: Value(winner.updatedAt.toUtc()),
                  deletedAt: Value(winner.deletedAt?.toUtc()),
                  syncState: Value(
                    winner.deletedAt != null
                        ? 'pending_delete'
                        : 'pending_upsert',
                  ),
                ),
              );
          mergedFav++;
        }

        // 3. Merge WatchHistoryEntries (playback progress with progressEpoch)
        final guestProgress = await (_db.select(_db.watchHistoryEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get();
        for (final g in guestProgress) {
          final targetStorageId = _targetId(targetAccountId, g.id);
          final existing = await (_db.select(_db.watchHistoryEntries)
                ..where(
                  (t) =>
                      t.accountId.equals(targetAccountId) &
                      t.provider.equals(g.provider) &
                      t.mediaType.equals(g.mediaType) &
                      t.externalId.equals(g.externalId) &
                      (g.seasonNumber == null
                          ? t.seasonNumber.isNull()
                          : t.seasonNumber.equals(g.seasonNumber!)) &
                      (g.episodeNumber == null
                          ? t.episodeNumber.isNull()
                          : t.episodeNumber.equals(g.episodeNumber!)),
                ))
              .getSingleOrNull();

          final winner =
              existing == null ? g : _resolveProgressConflict(g, existing);

          await _db.into(_db.watchHistoryEntries).insertOnConflictUpdate(
                WatchHistoryEntriesCompanion(
                  id: Value(existing?.id ?? targetStorageId),
                  accountId: Value(targetAccountId),
                  externalId: Value(winner.externalId),
                  provider: Value(winner.provider),
                  mediaType: Value(winner.mediaType),
                  title: Value(winner.title),
                  seasonNumber: Value(winner.seasonNumber),
                  episodeNumber: Value(winner.episodeNumber),
                  positionSeconds: Value(winner.positionSeconds),
                  durationSeconds: Value(winner.durationSeconds),
                  completed: Value(winner.completed),
                  progressEpoch: Value(winner.progressEpoch),
                  updatedAt: Value(winner.updatedAt.toUtc()),
                  deletedAt: Value(winner.deletedAt?.toUtc()),
                  syncState: Value(
                    winner.deletedAt != null
                        ? 'pending_delete'
                        : 'pending_upsert',
                  ),
                ),
              );
          mergedProg++;
        }

        // 4. Transfer genuine WatchHistoryEvents (never fabricate from progress)
        final guestEvents = await (_db.select(_db.watchHistoryEvents)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get();
        for (final evt in guestEvents) {
          final targetEvtId = _targetId(targetAccountId, evt.id);
          await _db.into(_db.watchHistoryEvents).insertOnConflictUpdate(
                WatchHistoryEventsCompanion(
                  id: Value(targetEvtId),
                  accountId: Value(targetAccountId),
                  externalId: Value(evt.externalId),
                  provider: Value(evt.provider),
                  mediaType: Value(evt.mediaType),
                  title: Value(evt.title),
                  seasonNumber: Value(evt.seasonNumber),
                  episodeNumber: Value(evt.episodeNumber),
                  watchedAt: Value(evt.watchedAt.toUtc()),
                  durationWatchedSeconds: Value(evt.durationWatchedSeconds),
                  syncState: const Value('pending_upsert'),
                ),
              );
          mergedEvts++;
        }

        // 4b. Merge AccountPreferences deterministically without silently
        // overwriting existing authenticated account keys.
        final guestPrefs = await (_db.select(_db.accountPreferences)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .getSingleOrNull();
        if (guestPrefs != null) {
          final guestMap = _decodePrefsMap(guestPrefs.preferencesJson);
          if (guestMap.isNotEmpty) {
            final existingPrefs = await (_db.select(_db.accountPreferences)
                  ..where((t) => t.accountId.equals(targetAccountId)))
                .getSingleOrNull();
            final targetMap = existingPrefs != null
                ? _decodePrefsMap(existingPrefs.preferencesJson)
                : <String, dynamic>{};

            // Preserve all existing account preference keys; only fill keys
            // that are absent in the target account.
            final mergedMap = <String, dynamic>{...guestMap, ...targetMap};
            final addedMissingKeys = mergedMap.length > targetMap.length;
            if (existingPrefs == null || addedMissingKeys) {
              final now = DateTime.now().toUtc();
              final encoded = jsonEncode(mergedMap);
              await _db.into(_db.accountPreferences).insertOnConflictUpdate(
                    AccountPreferencesCompanion(
                      accountId: Value(targetAccountId),
                      preferencesJson: Value(encoded),
                      updatedAt: Value(now),
                      syncState: const Value('pending_upsert'),
                    ),
                  );
              await _db.into(_db.pendingSyncOutbox).insertOnConflictUpdate(
                    PendingSyncOutboxCompanion(
                      id: Value(
                        '$targetAccountId:user_preferences:$targetAccountId',
                      ),
                      accountId: Value(targetAccountId),
                      entityType: const Value('user_preferences'),
                      entityId: Value(targetAccountId),
                      operation: const Value('upsert'),
                      payloadJson: Value(
                        jsonEncode(<String, dynamic>{
                          'user_id': targetAccountId,
                          'preferences_json': encoded,
                          'updated_at': now.toIso8601String(),
                        }),
                      ),
                      createdAt: Value(now),
                      attemptCount: const Value(0),
                      lastError: const Value(null),
                    ),
                  );
              mergedPrefs = 1;
              rewrittenOutbox++;
            }
          }
        }

        // 5. Rewrite & consolidate PendingSyncOutbox entries
        final guestOutbox = await (_db.select(_db.pendingSyncOutbox)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get();
        for (final item in guestOutbox) {
          if (item.entityType == 'user_preferences') {
            // Already resolved and enqueued deterministically in step 4b.
            continue;
          }
          final targetEntityId = _targetId(targetAccountId, item.entityId);
          final targetOutboxId =
              '$targetAccountId:${item.entityType}:$targetEntityId';

          final existingOutbox = await (_db.select(_db.pendingSyncOutbox)
                ..where((t) => t.id.equals(targetOutboxId)))
              .getSingleOrNull();

          if (existingOutbox != null &&
              existingOutbox.createdAt.isAfter(item.createdAt)) {
            continue;
          }

          final rewrittenPayload = _rewritePayloadJson(
            rawJson: item.payloadJson,
            targetAccountId: targetAccountId,
            targetEntityId: targetEntityId,
          );

          await _db.into(_db.pendingSyncOutbox).insertOnConflictUpdate(
                PendingSyncOutboxCompanion(
                  id: Value(targetOutboxId),
                  accountId: Value(targetAccountId),
                  entityType: Value(item.entityType),
                  entityId: Value(targetEntityId),
                  operation: Value(item.operation),
                  payloadJson: Value(rewrittenPayload),
                  createdAt: Value(item.createdAt.toUtc()),
                  attemptCount: const Value(0),
                  lastError: const Value(null),
                ),
              );
          rewrittenOutbox++;
        }

        if (beforeDeleteGuestHook != null) {
          await beforeDeleteGuestHook();
        }

        // 6. Clean up guest records only at the end of the transaction.
        await (_db.delete(_db.watchlistEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
        await (_db.delete(_db.favouritesEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
        await (_db.delete(_db.watchHistoryEntries)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
        await (_db.delete(_db.watchHistoryEvents)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
        await (_db.delete(_db.accountPreferences)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
        await (_db.delete(_db.pendingSyncOutbox)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .go();
      });

      logger.info(
        'GuestMerge',
        'Merged guest data into $targetAccountId '
            '(wl=$mergedWl, fav=$mergedFav, prog=$mergedProg, evts=$mergedEvts, prefs=$mergedPrefs, outbox=$rewrittenOutbox)',
      );

      return Success<GuestMergeResult>(
        GuestMergeResult(
          targetAccountId: targetAccountId,
          mergedWatchlistCount: mergedWl,
          mergedFavouritesCount: mergedFav,
          mergedProgressCount: mergedProg,
          mergedHistoryEventsCount: mergedEvts,
          mergedPreferencesCount: mergedPrefs,
          rewrittenOutboxCount: rewrittenOutbox,
        ),
      );
    } catch (e, st) {
      logger.error('GuestMerge', 'Failed to merge guest data', e, st);
      return FailureResult<GuestMergeResult>(
        DatabaseFailure(
          message: 'Could not merge guest data. Your guest items were kept intact.',
          code: 'guest_merge_failed',
          cause: e,
        ),
      );
    }
  }

  bool _shouldGuestWinTimestamp({
    required DateTime guestUpdatedAt,
    required DateTime targetUpdatedAt,
    required DateTime? guestDeletedAt,
    required DateTime? targetDeletedAt,
  }) {
    if (guestUpdatedAt.isAfter(targetUpdatedAt)) return true;
    if (targetUpdatedAt.isAfter(guestUpdatedAt)) return false;
    // Tie-break: prefer active item over tombstone.
    return guestDeletedAt == null && targetDeletedAt != null;
  }

  WatchHistoryEntry _resolveProgressConflict(
    WatchHistoryEntry guest,
    WatchHistoryEntry target,
  ) {
    if (guest.progressEpoch > target.progressEpoch) return guest;
    if (target.progressEpoch > guest.progressEpoch) return target;

    // Same epoch: completed progress must not revert to incomplete.
    if (guest.completed && !target.completed) return guest;
    if (target.completed && !guest.completed) return target;
    if (guest.completed && target.completed) {
      if (guest.positionSeconds != target.positionSeconds) {
        return guest.positionSeconds > target.positionSeconds ? guest : target;
      }
      return guest.updatedAt.isAfter(target.updatedAt) ? guest : target;
    }

    // Both incomplete in same epoch: 5-second tie prefers higher position.
    final diff = guest.updatedAt.difference(target.updatedAt).abs();
    if (diff <= const Duration(seconds: 5)) {
      if (guest.positionSeconds != target.positionSeconds) {
        return guest.positionSeconds > target.positionSeconds ? guest : target;
      }
      return guest.updatedAt.isAfter(target.updatedAt) ? guest : target;
    }

    return guest.updatedAt.isAfter(target.updatedAt) ? guest : target;
  }

  Map<String, dynamic> _decodePrefsMap(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return <String, dynamic>{};
  }

  String _rewritePayloadJson({
    required String rawJson,
    required String targetAccountId,
    required String targetEntityId,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        decoded['id'] = targetEntityId;
        decoded['account_id'] = targetAccountId;
        return jsonEncode(decoded);
      }
    } catch (_) {
      // Preserve raw JSON if non-JSON payload.
    }
    return rawJson;
  }
}
