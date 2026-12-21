import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart' hide WatchHistoryEvent;
import '../../../core/logging/app_logger.dart';
import '../../library/domain/library_models.dart';
import '../domain/cloud_sync_port.dart';
import 'cloud_sync_remote_gateway.dart';
import 'library_conflict_resolver.dart';

/// Production [CloudSyncPort] adapter backed by Supabase PostgreSQL + RPCs.
///
/// Drift/SQLite remains the primary local-first store. This adapter uploads
/// [PendingSyncOutbox] operations and pulls remote changes strictly for the
/// currently authenticated account (never `'guest'`).
class SupabaseCloudSyncAdapter implements CloudSyncPort {
  SupabaseCloudSyncAdapter({
    required AppDatabase database,
    required this.gateway,
    required this.logger,
    required String Function() activeAccountIdReader,
    this.maxTransientAttempts = 3,
    this.baseBackoff = const Duration(milliseconds: 250),
    this.maxBackoff = const Duration(seconds: 8),
    this.debounceDuration = const Duration(milliseconds: 1200),
    Future<void> Function(Duration)? delayFn,
  })  : _db = database,
        _readActiveAccountId = activeAccountIdReader,
        _delay = delayFn ?? Future<void>.delayed;

  static const int permanentFailureSentinel = 999;

  final AppDatabase _db;
  final CloudSyncRemoteGateway gateway;
  final AppLogger logger;
  final String Function() _readActiveAccountId;
  final int maxTransientAttempts;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final Duration debounceDuration;
  final Future<void> Function(Duration) _delay;

  Future<SyncFlushResult>? _inFlightFlush;
  Future<void>? _inFlightSync;
  Timer? _debounceTimer;
  bool _disposed = false;
  final StreamController<SyncStatusSnapshot> _syncStatusController =
      StreamController<SyncStatusSnapshot>.broadcast();
  SyncStatusSnapshot _syncStatus = const SyncStatusSnapshot();

  @override
  bool get isEnabled => true;

  @override
  SyncStatusSnapshot get currentSyncStatus => _syncStatus;

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => _syncStatusController.stream;

  void _emitStatus(SyncStatusSnapshot next) {
    _syncStatus = next;
    if (!_disposed && !_syncStatusController.isClosed) {
      _syncStatusController.add(next);
    }
  }

  /// Schedules a debounced background sync (coalescing rapid triggers).
  @override
  void scheduleDebouncedSync() {
    if (_disposed) return;
    final accountId = _readActiveAccountId();
    if (accountId == kGuestAccountId || accountId.trim().isEmpty) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      if (!_disposed) {
        unawaited(syncIfAvailable());
      }
    });
  }

  @override
  Future<void> syncIfAvailable() {
    if (_disposed) return Future<void>.value();
    final accountId = _readActiveAccountId();
    if (accountId == kGuestAccountId || accountId.trim().isEmpty) {
      return Future<void>.value();
    }

    if (_inFlightSync != null) {
      return _inFlightSync!;
    }

    final future = _runFullSync(accountId);
    _inFlightSync = future;
    return future.whenComplete(() {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    });
  }

  Future<void> _runFullSync(String accountId) async {
    _emitStatus(_syncStatus.copyWith(isSyncing: true, clearError: true));
    final flushResult = await flushPendingOperations(accountId);
    if (!flushResult.succeeded) {
      _emitStatus(
        _syncStatus.copyWith(
          isSyncing: false,
          lastError: flushResult.errorMessage ?? 'Failed to upload pending sync items.',
        ),
      );
      return;
    }
    if (_readActiveAccountId() != accountId) {
      _emitStatus(_syncStatus.copyWith(isSyncing: false));
      return;
    }
    try {
      await _pullRemoteChanges(accountId);
      _emitStatus(
        _syncStatus.copyWith(
          isSyncing: false,
          lastSuccessfulSyncAt: DateTime.now().toUtc(),
          clearError: true,
        ),
      );
    } on CloudSyncRemoteException catch (e, st) {
      logger.warning(
        'CloudSync',
        'Pull remote changes failed (code=${e.code})',
        e,
        st,
      );
      _emitStatus(
        _syncStatus.copyWith(isSyncing: false, lastError: e.message),
      );
    } catch (e, st) {
      logger.warning('CloudSync', 'Unexpected pull error', e, st);
      _emitStatus(
        _syncStatus.copyWith(
          isSyncing: false,
          lastError: 'Unexpected error while synchronizing.',
        ),
      );
    }
  }

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) {
    if (accountId == kGuestAccountId || accountId.trim().isEmpty) {
      return Future<SyncFlushResult>.value(
        const SyncFlushResult(
          attempted: false,
          succeeded: false,
          errorMessage: 'Guest accounts are never synchronized.',
        ),
      );
    }

    if (_inFlightFlush != null) {
      return _inFlightFlush!;
    }

    final future = _executeFlush(accountId);
    _inFlightFlush = future;
    return future.whenComplete(() {
      if (identical(_inFlightFlush, future)) {
        _inFlightFlush = null;
      }
    });
  }

  Future<SyncFlushResult> _executeFlush(String accountId) async {
    final allPending = await (_db.select(_db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(accountId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();

    final runnable = allPending
        .where((row) => row.attemptCount < permanentFailureSentinel)
        .toList();

    if (runnable.isEmpty) {
      final hasPermanentFailures =
          allPending.any((r) => r.attemptCount >= permanentFailureSentinel);
      return SyncFlushResult(
        attempted: false,
        succeeded: !hasPermanentFailures,
        uploadedCount: 0,
        errorMessage: hasPermanentFailures
            ? 'Some pending operations have permanent validation or permission errors.'
            : null,
      );
    }

    var uploaded = 0;
    for (final item in runnable) {
      final itemOk = await _processOutboxItemWithRetry(accountId, item);
      if (!itemOk.succeeded) {
        return SyncFlushResult(
          attempted: true,
          succeeded: false,
          uploadedCount: uploaded,
          errorMessage: itemOk.errorMessage,
        );
      }
      uploaded++;
    }

    final remainingPermanent = await (_db.select(_db.pendingSyncOutbox)
          ..where(
            (t) =>
                t.accountId.equals(accountId) &
                t.attemptCount
                    .isBiggerOrEqualValue(permanentFailureSentinel),
          ))
        .get();

    return SyncFlushResult(
      attempted: true,
      succeeded: remainingPermanent.isEmpty,
      uploadedCount: uploaded,
      errorMessage: remainingPermanent.isNotEmpty
          ? 'Some operations failed permanently and were retained.'
          : null,
    );
  }

  Future<({bool succeeded, String? errorMessage})> _processOutboxItemWithRetry(
    String accountId,
    PendingSyncOutboxData item,
  ) async {
    for (var attempt = 0; attempt < maxTransientAttempts; attempt++) {
      try {
        await _uploadSingleOutboxItem(accountId, item);
        await (_db.delete(_db.pendingSyncOutbox)
              ..where((t) => t.id.equals(item.id)))
            .go();
        return (succeeded: true, errorMessage: null);
      } on CloudSyncRemoteException catch (e, st) {
        if (e.isAuthExpired) {
          logger.warning(
            'CloudSync',
            'Auth session expired during sync; preserving outbox.',
            e,
            st,
          );
          await _recordOutboxFailure(
            item: item,
            attemptCount: item.attemptCount + 1,
            error: e.message,
          );
          return (
            succeeded: false,
            errorMessage: 'Session expired. Please sign in again.',
          );
        }

        if (e.isPermanent) {
          logger.warning(
            'CloudSync',
            'Permanent sync error for ${item.entityType}/${item.entityId} (code=${e.code})',
            e,
            st,
          );
          await _recordOutboxFailure(
            item: item,
            attemptCount: permanentFailureSentinel,
            error: e.message,
          );
          return (succeeded: false, errorMessage: e.message);
        }

        final isLastAttempt = attempt + 1 >= maxTransientAttempts;
        await _recordOutboxFailure(
          item: item,
          attemptCount: item.attemptCount + attempt + 1,
          error: e.message,
        );
        if (isLastAttempt) {
          logger.warning(
            'CloudSync',
            'Transient sync exhausted retries for ${item.entityType}',
            e,
            st,
          );
          return (succeeded: false, errorMessage: e.message);
        }

        final wait = _computeBackoff(attempt, e.retryAfter);
        await _delay(wait);
      } catch (e, st) {
        await _recordOutboxFailure(
          item: item,
          attemptCount: item.attemptCount + 1,
          error: e.toString(),
        );
        logger.warning('CloudSync', 'Unexpected upload error', e, st);
        return (succeeded: false, errorMessage: 'Cloud upload failed.');
      }
    }

    return (succeeded: false, errorMessage: 'Upload retries exhausted.');
  }

  Duration _computeBackoff(int attempt, Duration? retryAfter) {
    if (retryAfter != null && retryAfter > Duration.zero) {
      return retryAfter > maxBackoff ? maxBackoff : retryAfter;
    }
    final factor = math.pow(2, attempt).toInt();
    final rawMs = baseBackoff.inMilliseconds * factor;
    final clampedMs = math.min(rawMs, maxBackoff.inMilliseconds);
    return Duration(milliseconds: clampedMs);
  }

  Future<void> _recordOutboxFailure({
    required PendingSyncOutboxData item,
    required int attemptCount,
    required String error,
  }) async {
    await (_db.update(_db.pendingSyncOutbox)
          ..where((t) => t.id.equals(item.id)))
        .write(
      PendingSyncOutboxCompanion(
        attemptCount: Value(attemptCount),
        lastError: Value(StructuredAppLogger.redact(error)),
      ),
    );
  }

  Future<void> _uploadSingleOutboxItem(
    String accountId,
    PendingSyncOutboxData item,
  ) async {
    final payload = _decodePayload(item.payloadJson);

    switch (item.entityType) {
      case 'watchlist':
        final local = await (_db.select(_db.watchlistEntries)
              ..where(
                (t) => t.accountId.equals(accountId) & t.id.equals(item.entityId),
              ))
            .getSingleOrNull();
        final row = <String, dynamic>{
          'id': item.entityId,
          'user_id': accountId,
          'provider': local?.provider ?? payload['provider'] ?? 'tmdb',
          'media_type': local?.mediaType ?? payload['media_type'] ?? 'movie',
          'external_id': local?.externalId ?? payload['external_id'] ?? '',
          'title': local?.title ?? payload['title'] ?? 'Untitled',
          'poster_url': local?.posterUrl ?? payload['poster_url'],
          'status': local?.status ?? payload['status'] ?? 'planned',
          'updated_at': (local?.updatedAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
          'deleted_at': local?.deletedAt?.toUtc().toIso8601String() ??
              payload['deleted_at'],
        };
        final winningRow = await gateway.upsertWatchlistRow(row);
        await _applyWinningWatchlist(
          accountId: accountId,
          local: local,
          winning: winningRow,
        );
        break;

      case 'favourites':
        final local = await (_db.select(_db.favouritesEntries)
              ..where(
                (t) => t.accountId.equals(accountId) & t.id.equals(item.entityId),
              ))
            .getSingleOrNull();
        final row = <String, dynamic>{
          'id': item.entityId,
          'user_id': accountId,
          'provider': local?.provider ?? payload['provider'] ?? 'tmdb',
          'media_type': local?.mediaType ?? payload['media_type'] ?? 'movie',
          'external_id': local?.externalId ?? payload['external_id'] ?? '',
          'title': local?.title ?? payload['title'] ?? 'Untitled',
          'poster_url': local?.posterUrl ?? payload['poster_url'],
          'created_at': (local?.createdAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
          'updated_at': (local?.updatedAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
          'deleted_at': local?.deletedAt?.toUtc().toIso8601String() ??
              payload['deleted_at'],
        };
        final winningRow = await gateway.upsertFavouriteRow(row);
        await _applyWinningFavourite(
          accountId: accountId,
          local: local,
          winning: winningRow,
        );
        break;

      case 'watch_progress':
        final local = await (_db.select(_db.watchHistoryEntries)
              ..where(
                (t) => t.accountId.equals(accountId) & t.id.equals(item.entityId),
              ))
            .getSingleOrNull();
        final rpcParams = <String, dynamic>{
          'p_id': item.entityId,
          'p_provider': local?.provider ?? payload['provider'] ?? 'tmdb',
          'p_media_type': local?.mediaType ?? payload['media_type'] ?? 'movie',
          'p_external_id': local?.externalId ?? payload['external_id'] ?? '',
          'p_season_number': local?.seasonNumber ?? payload['season_number'],
          'p_episode_number': local?.episodeNumber ?? payload['episode_number'],
          'p_position_seconds':
              local?.positionSeconds ?? payload['position_seconds'] ?? 0,
          'p_duration_seconds':
              local?.durationSeconds ?? payload['duration_seconds'] ?? 0,
          'p_completed': local?.completed ?? payload['completed'] ?? false,
          'p_progress_epoch':
              local?.progressEpoch ?? payload['progress_epoch'] ?? 0,
          'p_updated_at': (local?.updatedAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
          'p_deleted_at': local?.deletedAt?.toUtc().toIso8601String() ??
              payload['deleted_at'],
        };
        final winningRow = await gateway.upsertWatchProgressRpc(rpcParams);
        if (local != null) {
          await _applyWinningRemoteProgress(
            accountId: accountId,
            local: local,
            remote: winningRow,
          );
        }
        break;

      case 'watch_history':
        final local = await (_db.select(_db.watchHistoryEvents)
              ..where(
                (t) => t.accountId.equals(accountId) & t.id.equals(item.entityId),
              ))
            .getSingleOrNull();
        final remoteUuid = _ensureUuid(item.entityId);
        final row = <String, dynamic>{
          'id': remoteUuid,
          'user_id': accountId,
          'provider': local?.provider ?? payload['provider'] ?? 'tmdb',
          'media_type': local?.mediaType ?? payload['media_type'] ?? 'movie',
          'external_id': local?.externalId ?? payload['external_id'] ?? '',
          'title': local?.title ?? payload['title'] ?? 'Untitled',
          'season_number': local?.seasonNumber ?? payload['season_number'],
          'episode_number': local?.episodeNumber ?? payload['episode_number'],
          'watched_at': (local?.watchedAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
          'duration_watched_seconds': local?.durationWatchedSeconds ??
              payload['duration_watched_seconds'] ??
              0,
        };
        await gateway.upsertWatchHistoryEventRow(row);
        if (local != null) {
          await (_db.update(_db.watchHistoryEvents)
                ..where((t) => t.id.equals(local.id)))
              .write(
            const WatchHistoryEventsCompanion(syncState: Value('synced')),
          );
        }
        break;

      case 'user_preferences':
        final local = await (_db.select(_db.accountPreferences)
              ..where((t) => t.accountId.equals(accountId)))
            .getSingleOrNull();
        final prefsMap = _decodePayload(
          local?.preferencesJson ??
              (payload['preferences_json'] as String? ?? '{}'),
        );
        await gateway.upsertUserPreferencesRow(<String, dynamic>{
          'user_id': accountId,
          'preferences_json': prefsMap,
          'updated_at': (local?.updatedAt ?? item.createdAt)
              .toUtc()
              .toIso8601String(),
        });
        if (local != null) {
          await (_db.update(_db.accountPreferences)
                ..where((t) => t.accountId.equals(accountId)))
              .write(
            const AccountPreferencesCompanion(syncState: Value('synced')),
          );
        }
        break;
    }
  }

  Future<void> _applyWinningWatchlist({
    required String accountId,
    required WatchlistEntry? local,
    required Map<String, dynamic> winning,
  }) async {
    if (winning.isEmpty) {
      if (local != null) {
        await (_db.update(_db.watchlistEntries)
              ..where((t) => t.id.equals(local.id)))
            .write(const WatchlistEntriesCompanion(syncState: Value('synced')));
      }
      return;
    }

    final id = winning['id']?.toString() ?? local?.id ?? '';
    if (id.isEmpty) return;

    await _db.into(_db.watchlistEntries).insertOnConflictUpdate(
          WatchlistEntriesCompanion(
            id: Value(id),
            accountId: Value(accountId),
            provider: Value(
              winning['provider']?.toString() ?? local?.provider ?? 'tmdb',
            ),
            mediaType: Value(
              winning['media_type']?.toString() ?? local?.mediaType ?? 'movie',
            ),
            externalId: Value(
              winning['external_id']?.toString() ?? local?.externalId ?? '',
            ),
            title: Value(
              winning['title']?.toString() ?? local?.title ?? 'Untitled',
            ),
            posterUrl: Value(
              winning.containsKey('poster_url')
                  ? winning['poster_url']?.toString()
                  : local?.posterUrl,
            ),
            status: Value(
              winning['status']?.toString() ?? local?.status ?? 'planned',
            ),
            updatedAt: Value(
              LibraryConflictResolver.parseUpdatedAt(
                winning,
                fallback: local?.updatedAt,
              ),
            ),
            deletedAt: Value(LibraryConflictResolver.parseDeletedAt(winning)),
            syncState: const Value('synced'),
          ),
        );
  }

  Future<void> _applyWinningFavourite({
    required String accountId,
    required FavouritesEntry? local,
    required Map<String, dynamic> winning,
  }) async {
    if (winning.isEmpty) {
      if (local != null) {
        await (_db.update(_db.favouritesEntries)
              ..where((t) => t.id.equals(local.id)))
            .write(const FavouritesEntriesCompanion(syncState: Value('synced')));
      }
      return;
    }

    final id = winning['id']?.toString() ?? local?.id ?? '';
    if (id.isEmpty) return;

    final updatedAt = LibraryConflictResolver.parseUpdatedAt(
      winning,
      fallback: local?.updatedAt,
    );
    final createdAt =
        DateTime.tryParse(winning['created_at']?.toString() ?? '')?.toUtc() ??
            local?.createdAt ??
            updatedAt;

    await _db.into(_db.favouritesEntries).insertOnConflictUpdate(
          FavouritesEntriesCompanion(
            id: Value(id),
            accountId: Value(accountId),
            provider: Value(
              winning['provider']?.toString() ?? local?.provider ?? 'tmdb',
            ),
            mediaType: Value(
              winning['media_type']?.toString() ?? local?.mediaType ?? 'movie',
            ),
            externalId: Value(
              winning['external_id']?.toString() ?? local?.externalId ?? '',
            ),
            title: Value(
              winning['title']?.toString() ?? local?.title ?? 'Untitled',
            ),
            posterUrl: Value(
              winning.containsKey('poster_url')
                  ? winning['poster_url']?.toString()
                  : local?.posterUrl,
            ),
            createdAt: Value(createdAt),
            updatedAt: Value(updatedAt),
            deletedAt: Value(LibraryConflictResolver.parseDeletedAt(winning)),
            syncState: const Value('synced'),
          ),
        );
  }

  Future<void> _applyWinningRemoteProgress({
    required String accountId,
    required WatchHistoryEntry local,
    required Map<String, dynamic> remote,
  }) async {
    if (remote.isEmpty) {
      await (_db.update(_db.watchHistoryEntries)
            ..where((t) => t.id.equals(local.id)))
          .write(const WatchHistoryEntriesCompanion(syncState: Value('synced')));
      return;
    }

    final remoteUpdated =
        DateTime.tryParse(remote['updated_at']?.toString() ?? '')?.toUtc() ??
            local.updatedAt;
    final remoteDeleted =
        DateTime.tryParse(remote['deleted_at']?.toString() ?? '')?.toUtc();

    await (_db.update(_db.watchHistoryEntries)
          ..where((t) => t.id.equals(local.id)))
        .write(
      WatchHistoryEntriesCompanion(
        positionSeconds: Value(
          (remote['position_seconds'] as num?)?.toInt() ??
              local.positionSeconds,
        ),
        durationSeconds: Value(
          (remote['duration_seconds'] as num?)?.toInt() ??
              local.durationSeconds,
        ),
        completed: Value(remote['completed'] as bool? ?? local.completed),
        progressEpoch: Value(
          (remote['progress_epoch'] as num?)?.toInt() ?? local.progressEpoch,
        ),
        updatedAt: Value(remoteUpdated),
        deletedAt: Value(remoteDeleted),
        syncState: const Value('synced'),
      ),
    );
  }

  Future<void> _pullRemoteChanges(String accountId) async {
    final pendingRows = await (_db.select(_db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(accountId)))
        .get();
    final pendingIdsByType = <String, Set<String>>{};
    for (final p in pendingRows) {
      pendingIdsByType.putIfAbsent(p.entityType, () => <String>{}).add(p.entityId);
    }

    final remoteWatchlist = await gateway.fetchWatchlistRows(accountId);
    final remoteFavourites = await gateway.fetchFavouriteRows(accountId);
    final remoteProgress = await gateway.fetchWatchProgressRows(accountId);
    final remoteEvents = await gateway.fetchWatchHistoryEventRows(accountId);
    final remotePrefs = await gateway.fetchUserPreferencesRow(accountId);

    await _db.transaction(() async {
      // 1. Watchlist
      final pendingWl = pendingIdsByType['watchlist'] ?? const <String>{};
      for (final r in remoteWatchlist) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || pendingWl.contains(id)) continue;

        final remoteUpdated =
            LibraryConflictResolver.parseUpdatedAt(r);
        final remoteDeleted = LibraryConflictResolver.parseDeletedAt(r);

        final existing = await (_db.select(_db.watchlistEntries)
              ..where((t) => t.accountId.equals(accountId) & t.id.equals(id)))
            .getSingleOrNull();
        if (existing != null &&
            !LibraryConflictResolver.shouldIncomingWin(
              incomingUpdatedAt: remoteUpdated,
              existingUpdatedAt: existing.updatedAt,
              incomingDeletedAt: remoteDeleted,
              existingDeletedAt: existing.deletedAt,
            )) {
          continue;
        }

        await _db.into(_db.watchlistEntries).insertOnConflictUpdate(
              WatchlistEntriesCompanion(
                id: Value(id),
                accountId: Value(accountId),
                provider: Value(r['provider']?.toString() ?? 'tmdb'),
                mediaType: Value(r['media_type']?.toString() ?? 'movie'),
                externalId: Value(r['external_id']?.toString() ?? ''),
                title: Value(r['title']?.toString() ?? 'Untitled'),
                posterUrl: Value(r['poster_url']?.toString()),
                status: Value(r['status']?.toString() ?? 'planned'),
                updatedAt: Value(remoteUpdated),
                deletedAt: Value(remoteDeleted),
                syncState: const Value('synced'),
              ),
            );
      }

      // 2. Favourites
      final pendingFav = pendingIdsByType['favourites'] ?? const <String>{};
      for (final r in remoteFavourites) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || pendingFav.contains(id)) continue;

        final remoteUpdated =
            LibraryConflictResolver.parseUpdatedAt(r);
        final remoteCreated =
            DateTime.tryParse(r['created_at']?.toString() ?? '')?.toUtc() ??
                remoteUpdated;
        final remoteDeleted = LibraryConflictResolver.parseDeletedAt(r);

        final existing = await (_db.select(_db.favouritesEntries)
              ..where((t) => t.accountId.equals(accountId) & t.id.equals(id)))
            .getSingleOrNull();
        if (existing != null &&
            !LibraryConflictResolver.shouldIncomingWin(
              incomingUpdatedAt: remoteUpdated,
              existingUpdatedAt: existing.updatedAt,
              incomingDeletedAt: remoteDeleted,
              existingDeletedAt: existing.deletedAt,
            )) {
          continue;
        }

        await _db.into(_db.favouritesEntries).insertOnConflictUpdate(
              FavouritesEntriesCompanion(
                id: Value(id),
                accountId: Value(accountId),
                provider: Value(r['provider']?.toString() ?? 'tmdb'),
                mediaType: Value(r['media_type']?.toString() ?? 'movie'),
                externalId: Value(r['external_id']?.toString() ?? ''),
                title: Value(r['title']?.toString() ?? 'Untitled'),
                posterUrl: Value(r['poster_url']?.toString()),
                createdAt: Value(remoteCreated),
                updatedAt: Value(remoteUpdated),
                deletedAt: Value(remoteDeleted),
                syncState: const Value('synced'),
              ),
            );
      }

      // 3. Watch progress
      final pendingProg =
          pendingIdsByType['watch_progress'] ?? const <String>{};
      for (final r in remoteProgress) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || pendingProg.contains(id)) continue;

        final remoteUpdated =
            DateTime.tryParse(r['updated_at']?.toString() ?? '')?.toUtc() ??
                DateTime.now().toUtc();
        final remoteDeleted =
            DateTime.tryParse(r['deleted_at']?.toString() ?? '')?.toUtc();
        final remoteEpoch = (r['progress_epoch'] as num?)?.toInt() ?? 0;
        final remotePos = (r['position_seconds'] as num?)?.toInt() ?? 0;
        final remoteDur = (r['duration_seconds'] as num?)?.toInt() ?? 0;
        final remoteCompleted = r['completed'] as bool? ?? false;

        final existing = await (_db.select(_db.watchHistoryEntries)
              ..where((t) => t.accountId.equals(accountId) & t.id.equals(id)))
            .getSingleOrNull();

        if (existing != null &&
            !_shouldRemoteProgressWin(
              local: existing,
              remoteEpoch: remoteEpoch,
              remoteCompleted: remoteCompleted,
              remotePosition: remotePos,
              remoteUpdatedAt: remoteUpdated,
            )) {
          continue;
        }

        final provider = r['provider']?.toString() ?? 'tmdb';
        final mediaType = r['media_type']?.toString() ?? 'movie';
        final externalId = r['external_id']?.toString() ?? '';
        final resolvedTitle = existing?.title ??
            await _resolveLocalTitle(
              accountId: accountId,
              provider: provider,
              mediaType: mediaType,
              externalId: externalId,
            );

        await _db.into(_db.watchHistoryEntries).insertOnConflictUpdate(
              WatchHistoryEntriesCompanion(
                id: Value(id),
                accountId: Value(accountId),
                provider: Value(provider),
                mediaType: Value(mediaType),
                externalId: Value(externalId),
                title: Value(resolvedTitle),
                seasonNumber: Value((r['season_number'] as num?)?.toInt()),
                episodeNumber: Value((r['episode_number'] as num?)?.toInt()),
                positionSeconds: Value(remotePos),
                durationSeconds: Value(remoteDur),
                completed: Value(remoteCompleted),
                progressEpoch: Value(remoteEpoch),
                updatedAt: Value(remoteUpdated),
                deletedAt: Value(remoteDeleted),
                syncState: const Value('synced'),
              ),
            );
      }

      // 4. Genuine watch history events (insert-if-absent, no duplicates)
      for (final r in remoteEvents) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final existing = await (_db.select(_db.watchHistoryEvents)
              ..where((t) => t.accountId.equals(accountId) & t.id.equals(id)))
            .getSingleOrNull();
        if (existing != null) continue;

        final watchedAt =
            DateTime.tryParse(r['watched_at']?.toString() ?? '')?.toUtc() ??
                DateTime.now().toUtc();
        await _db.into(_db.watchHistoryEvents).insert(
              WatchHistoryEventsCompanion(
                id: Value(id),
                accountId: Value(accountId),
                provider: Value(r['provider']?.toString() ?? 'tmdb'),
                mediaType: Value(r['media_type']?.toString() ?? 'movie'),
                externalId: Value(r['external_id']?.toString() ?? ''),
                title: Value(r['title']?.toString() ?? 'Untitled'),
                seasonNumber: Value((r['season_number'] as num?)?.toInt()),
                episodeNumber: Value((r['episode_number'] as num?)?.toInt()),
                watchedAt: Value(watchedAt),
                durationWatchedSeconds: Value(
                  (r['duration_watched_seconds'] as num?)?.toInt() ?? 0,
                ),
                syncState: const Value('synced'),
              ),
            );
      }

      // 5. Account preferences
      final pendingPrefs = pendingIdsByType['user_preferences'] ?? const <String>{};
      if (remotePrefs != null && !pendingPrefs.contains(accountId)) {
        final remoteUpdated =
            DateTime.tryParse(remotePrefs['updated_at']?.toString() ?? '')
                    ?.toUtc() ??
                DateTime.now().toUtc();
        final existing = await (_db.select(_db.accountPreferences)
              ..where((t) => t.accountId.equals(accountId)))
            .getSingleOrNull();
        if (existing == null || remoteUpdated.isAfter(existing.updatedAt)) {
          final prefsObj = remotePrefs['preferences_json'];
          final encoded =
              prefsObj is String ? prefsObj : jsonEncode(prefsObj ?? {});
          await _db.into(_db.accountPreferences).insertOnConflictUpdate(
                AccountPreferencesCompanion(
                  accountId: Value(accountId),
                  preferencesJson: Value(encoded),
                  updatedAt: Value(remoteUpdated),
                  syncState: const Value('synced'),
                ),
              );
        }
      }
    });
  }

  bool _shouldRemoteProgressWin({
    required WatchHistoryEntry local,
    required int remoteEpoch,
    required bool remoteCompleted,
    required int remotePosition,
    required DateTime remoteUpdatedAt,
  }) {
    if (remoteEpoch > local.progressEpoch) return true;
    if (remoteEpoch < local.progressEpoch) return false;
    if (local.completed) return remoteCompleted && remotePosition > local.positionSeconds;
    if (remoteCompleted) return true;
    final diff = remoteUpdatedAt.difference(local.updatedAt).abs();
    if (diff <= const Duration(seconds: 5)) {
      return remotePosition > local.positionSeconds;
    }
    return remoteUpdatedAt.isAfter(local.updatedAt);
  }

  Future<String> _resolveLocalTitle({
    required String accountId,
    required String provider,
    required String mediaType,
    required String externalId,
  }) async {
    final wl = await (_db.select(_db.watchlistEntries)
          ..where(
            (t) =>
                t.accountId.equals(accountId) &
                t.provider.equals(provider) &
                t.mediaType.equals(mediaType) &
                t.externalId.equals(externalId),
          ))
        .getSingleOrNull();
    if (wl != null) return wl.title;

    final fav = await (_db.select(_db.favouritesEntries)
          ..where(
            (t) =>
                t.accountId.equals(accountId) &
                t.provider.equals(provider) &
                t.mediaType.equals(mediaType) &
                t.externalId.equals(externalId),
          ))
        .getSingleOrNull();
    if (fav != null) return fav.title;

    return '$provider:$externalId';
  }

  Map<String, dynamic> _decodePayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Preserves valid UUIDs and deterministically maps non-UUID local IDs
  /// (e.g. from legacy tests) into a valid UUID v4-formatted string.
  String _ensureUuid(String rawId) {
    if (_uuidRegex.hasMatch(rawId)) return rawId;
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final unit in utf8.encode(rawId)) {
      h1 = ((h1 ^ unit) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ unit) * 0x85ebca6b) & 0xffffffff;
    }
    final hex =
        '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}'
        '${(h1 ^ h2).toRadixString(16).padLeft(8, '0')}'
        '${((h1 + h2) & 0xffffffff).toRadixString(16).padLeft(8, '0')}';
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '4${hex.substring(13, 16)}-'
        '8${hex.substring(17, 20)}-'
        '${hex.substring(20, 32)}';
  }

  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    unawaited(_syncStatusController.close());
  }
}
