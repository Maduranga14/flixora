import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/data/guest_merge_service.dart';
import 'package:flixora/features/auth/data/safe_sign_out_service.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/domain/auth_repository.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/sync/data/cloud_sync_remote_gateway.dart';
import 'package:flixora/features/sync/data/connectivity_sync_observer.dart';
import 'package:flixora/features/sync/data/library_conflict_resolver.dart';
import 'package:flixora/features/sync/data/supabase_cloud_sync_adapter.dart';
import 'package:flixora/features/sync/domain/cloud_sync_port.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryCloudGateway implements CloudSyncRemoteGateway {
  final Map<String, Map<String, dynamic>> watchlist = {};
  final Map<String, Map<String, dynamic>> favourites = {};
  final Map<String, Map<String, dynamic>> watchProgress = {};
  final Map<String, Map<String, dynamic>> watchHistory = {};
  final Map<String, Map<String, dynamic>> userPreferences = {};

  final List<String> uploadedIds = [];
  final List<CloudSyncRemoteException> errorQueue = [];
  int rpcCalls = 0;

  void _maybeThrow() {
    if (errorQueue.isNotEmpty) {
      throw errorQueue.removeAt(0);
    }
  }

  @override
  Future<Map<String, dynamic>> upsertWatchlistRow(Map<String, dynamic> row) async {
    _maybeThrow();
    final id = row['id'] as String;
    uploadedIds.add(id);
    final existing = watchlist[id];
    if (existing == null ||
        LibraryConflictResolver.shouldIncomingWin(
          incomingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(row),
          existingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(existing),
          incomingDeletedAt: LibraryConflictResolver.parseDeletedAt(row),
          existingDeletedAt: LibraryConflictResolver.parseDeletedAt(existing),
        )) {
      watchlist[id] = Map<String, dynamic>.from(row);
    }
    return Map<String, dynamic>.from(watchlist[id]!);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchlistRows(String userId) async {
    _maybeThrow();
    return watchlist.values
        .where((r) => r['user_id'] == userId)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> upsertFavouriteRow(Map<String, dynamic> row) async {
    _maybeThrow();
    final id = row['id'] as String;
    uploadedIds.add(id);
    final existing = favourites[id];
    if (existing == null ||
        LibraryConflictResolver.shouldIncomingWin(
          incomingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(row),
          existingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(existing),
          incomingDeletedAt: LibraryConflictResolver.parseDeletedAt(row),
          existingDeletedAt: LibraryConflictResolver.parseDeletedAt(existing),
        )) {
      favourites[id] = Map<String, dynamic>.from(row);
    }
    return Map<String, dynamic>.from(favourites[id]!);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchFavouriteRows(String userId) async {
    _maybeThrow();
    return favourites.values
        .where((r) => r['user_id'] == userId)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> upsertWatchProgressRpc(
    Map<String, dynamic> params,
  ) async {
    _maybeThrow();
    rpcCalls++;
    final id = params['p_id'] as String;
    final userId = id.split(':').first;
    uploadedIds.add(id);

    final incoming = <String, dynamic>{
      'id': id,
      'user_id': userId,
      'provider': params['p_provider'],
      'media_type': params['p_media_type'],
      'external_id': params['p_external_id'],
      'season_number': params['p_season_number'],
      'episode_number': params['p_episode_number'],
      'position_seconds': params['p_position_seconds'],
      'duration_seconds': params['p_duration_seconds'],
      'completed': params['p_completed'],
      'progress_epoch': params['p_progress_epoch'],
      'updated_at': params['p_updated_at'],
      'deleted_at': params['p_deleted_at'],
    };

    final existing = watchProgress[id];
    if (existing == null) {
      watchProgress[id] = incoming;
      return incoming;
    }

    final exEpoch = existing['progress_epoch'] as int;
    final inEpoch = incoming['progress_epoch'] as int;
    final exDone = existing['completed'] as bool;
    final inDone = incoming['completed'] as bool;

    var incomingWins = false;
    if (inEpoch > exEpoch) {
      incomingWins = true;
    } else if (inEpoch == exEpoch && !exDone) {
      if (inDone) {
        incomingWins = true;
      } else {
        final exAt = DateTime.parse(existing['updated_at'] as String);
        final inAt = DateTime.parse(incoming['updated_at'] as String);
        if (inAt.isAfter(exAt.add(const Duration(seconds: 5)))) {
          incomingWins = true;
        } else if (inAt.difference(exAt).abs() <= const Duration(seconds: 5) &&
            (incoming['position_seconds'] as int) >
                (existing['position_seconds'] as int)) {
          incomingWins = true;
        }
      }
    }

    if (incomingWins) {
      watchProgress[id] = incoming;
    }
    return Map<String, dynamic>.from(watchProgress[id]!);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchProgressRows(
    String userId,
  ) async {
    _maybeThrow();
    return watchProgress.values
        .where((r) => r['user_id'] == userId)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<void> upsertWatchHistoryEventRow(Map<String, dynamic> row) async {
    _maybeThrow();
    final id = row['id'] as String;
    uploadedIds.add(id);
    watchHistory[id] = Map<String, dynamic>.from(row);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchHistoryEventRows(
    String userId,
  ) async {
    _maybeThrow();
    return watchHistory.values
        .where((r) => r['user_id'] == userId)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<void> upsertUserPreferencesRow(Map<String, dynamic> row) async {
    _maybeThrow();
    final uid = row['user_id'] as String;
    userPreferences[uid] = Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>?> fetchUserPreferencesRow(String userId) async {
    _maybeThrow();
    final row = userPreferences[userId];
    return row == null ? null : Map<String, dynamic>.from(row);
  }
}

class _FakeAuthRepo implements AuthRepository {
  _FakeAuthRepo(this._account);

  AuthAccount _account;
  final _ctrl = StreamController<AuthAccount>.broadcast();

  @override
  bool get isCloudAuthAvailable => true;

  @override
  AuthAccount get currentAccount => _account;

  @override
  Stream<AuthAccount> watchAuthState() => _ctrl.stream;

  @override
  Future<AuthAccount> refreshAccountRole() async => currentAccount;

  void setAccount(AuthAccount next) {
    _account = next;
    _ctrl.add(next);
  }

  @override
  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  }) async =>
      Success<AuthAccount>(_account);

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async =>
      Success<AuthAccount>(_account);

  @override
  Future<Result<void>> signOut() async {
    setAccount(const AuthAccount.guest());
    return const Success<void>(null);
  }

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async =>
      const Success<void>(null);

  @override
  Future<void> dispose() => _ctrl.close();
}

void main() {
  late AppDatabase db;
  late AppLogger logger;
  late _InMemoryCloudGateway gateway;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    logger = StructuredAppLogger(verbose: false);
    gateway = _InMemoryCloudGateway();
  });

  tearDown(() async {
    await db.close();
  });

  test('never syncs guest data and isolates pending operations per account',
      () async {
    var activeAccount = kGuestAccountId;
    final adapter = SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: () => activeAccount,
      delayFn: (_) async {},
    );
    addTearDown(adapter.dispose);

    final guestRepo = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: kGuestAccountId,
    );
    await guestRepo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        updatedAt: DateTime.utc(2026, 12, 19),
      ),
    );

    await adapter.syncIfAvailable();
    expect(gateway.watchlist, isEmpty);

    // Account A item should not be uploaded while Account B is active.
    final repoA = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Account A Movie',
        updatedAt: DateTime.utc(2026, 12, 19),
      ),
    );

    activeAccount = 'user-b';
    await adapter.syncIfAvailable();
    expect(gateway.watchlist, isEmpty);

    // Switching back to Account A uploads Account A's pending item.
    activeAccount = 'user-a';
    await adapter.syncIfAvailable();
    expect(gateway.watchlist.containsKey('user-a:tmdb:movie:550'), isTrue);
  });

  test('syncs watchlist, favourites, tombstones, progress RPC, events, and preferences',
      () async {
    final adapter = SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: () => 'user-a',
      delayFn: (_) async {},
    );
    addTearDown(adapter.dispose);

    final repoA = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: 'user-a',
    );
    final t0 = DateTime.utc(2026, 12, 19, 12, 0);

    // Seed remote completed progress in epoch 0 (should beat local stale incomplete epoch 0).
    gateway.watchProgress['user-a:tmdb:movie:550'] = <String, dynamic>{
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'season_number': null,
      'episode_number': null,
      'position_seconds': 3600,
      'duration_seconds': 3600,
      'completed': true,
      'progress_epoch': 0,
      'updated_at': t0.toIso8601String(),
      'deleted_at': null,
    };

    // Seed remote watchlist tombstone & remote favourite.
    gateway.watchlist['user-a:tmdb:movie:999'] = <String, dynamic>{
      'id': 'user-a:tmdb:movie:999',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '999',
      'title': 'Deleted Remotely',
      'poster_url': null,
      'status': 'planned',
      'updated_at': t0.toIso8601String(),
      'deleted_at': t0.toIso8601String(),
    };
    gateway.favourites['user-a:tmdb:movie:777'] = <String, dynamic>{
      'id': 'user-a:tmdb:movie:777',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '777',
      'title': 'Remote Fav',
      'poster_url': null,
      'created_at': t0.toIso8601String(),
      'updated_at': t0.toIso8601String(),
      'deleted_at': null,
    };

    // Local changes: watchlist add + favourite add + stale incomplete progress + event + account pref + device pref.
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:100',
        externalId: '100',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Local Movie',
        updatedAt: t0,
      ),
    );
    await repoA.upsertFavouriteItem(
      FavouriteItem(
        id: 'tmdb:movie:100',
        externalId: '100',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Local Movie',
        createdAt: t0,
        updatedAt: t0,
      ),
    );
    await repoA.upsertWatchHistory(
      WatchHistoryItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        positionSeconds: 200,
        durationSeconds: 3600,
        completed: false,
        progressEpoch: 0,
        updatedAt: t0.add(const Duration(minutes: 2)),
      ),
    );
    await repoA.recordWatchHistoryEvent(
      WatchHistoryEvent(
        id: '11111111-2222-4333-8444-555555555555',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        watchedAt: t0,
        durationWatchedSeconds: 200,
      ),
    );
    await db.into(db.accountPreferences).insert(
          AccountPreferencesCompanion.insert(
            accountId: 'user-a',
            preferencesJson: const Value('{"autoplay":true}'),
            updatedAt: t0,
          ),
        );
    await db.into(db.pendingSyncOutbox).insert(
          PendingSyncOutboxCompanion.insert(
            id: 'user-a:user_preferences:user-a',
            accountId: 'user-a',
            entityType: 'user_preferences',
            entityId: 'user-a',
            operation: 'upsert',
            payloadJson: jsonEncode({'preferences_json': '{"autoplay":true}'}),
            createdAt: t0,
          ),
        );
    await db.into(db.sourcePreferences).insert(
          SourcePreferencesCompanion.insert(
            key: 'device_only_pref',
            value: 'keep_local',
            updatedAt: t0,
          ),
        );

    // Concurrent sync calls should coalesce cleanly without duplicate RPC calls.
    await Future.wait([
      adapter.syncIfAvailable(),
      adapter.syncIfAvailable(),
    ]);

    expect(gateway.rpcCalls, 1);
    expect(gateway.watchlist.containsKey('user-a:tmdb:movie:100'), isTrue);
    expect(gateway.favourites.containsKey('user-a:tmdb:movie:100'), isTrue);
    expect(
      gateway.watchHistory
          .containsKey('11111111-2222-4333-8444-555555555555'),
      isTrue,
    );
    expect(gateway.userPreferences['user-a']?['preferences_json'],
        {'autoplay': true});
    expect(
      await (db.select(db.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .get(),
      isEmpty,
    );

    // Remote completed progress won and updated local Drift row.
    final localProg = (await repoA.watchHistory().first).single;
    expect(localProg.completed, isTrue);
    expect(localProg.positionSeconds, 3600);

    // Remote favourite pulled; remote tombstone not resurrected.
    final favs = await repoA.watchFavourites().first;
    expect(favs, hasLength(2));
    final wl = await repoA.watchWatchlist().first;
    expect(wl.map((w) => w.externalId), ['100']);

    // Device preference stayed local.
    expect(await db.select(db.sourcePreferences).get(), hasLength(1));
  });

  test('retries transient errors with Retry-After/backoff, stops on auth expiry, and skips permanent RLS errors',
      () async {
    final recordedDelays = <Duration>[];
    final adapter = SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: () => 'user-a',
      maxTransientAttempts: 3,
      delayFn: (d) async => recordedDelays.add(d),
    );
    addTearDown(adapter.dispose);

    final repoA = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:1',
        externalId: '1',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Retry Movie',
        updatedAt: DateTime.utc(2026, 12, 19),
      ),
    );

    // 1. Transient 429 with Retry-After -> succeeds on 2nd attempt.
    gateway.errorQueue.add(
      const CloudSyncRemoteException(
        message: 'Rate limited',
        statusCode: 429,
        retryAfter: Duration(seconds: 2),
        isTransient: true,
      ),
    );
    final okFlush = await adapter.flushPendingOperations('user-a');
    expect(okFlush.succeeded, isTrue);
    expect(recordedDelays, [const Duration(seconds: 2)]);

    // 2. Auth expired preserves outbox.
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:2',
        externalId: '2',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Auth Expired Movie',
        updatedAt: DateTime.utc(2026, 12, 19),
      ),
    );
    gateway.errorQueue.add(
      const CloudSyncRemoteException(
        message: 'JWT expired',
        statusCode: 401,
        isAuthExpired: true,
      ),
    );
    final expiredFlush = await adapter.flushPendingOperations('user-a');
    expect(expiredFlush.succeeded, isFalse);
    expect(
      await (db.select(db.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .get(),
      hasLength(1),
    );

    // 3. Permanent RLS error (42501) is marked permanent and not endlessly retried.
    gateway.errorQueue.add(
      const CloudSyncRemoteException(
        message: 'new row violates row-level security policy',
        code: '42501',
        statusCode: 403,
        isPermanent: true,
      ),
    );
    final rlsFlush = await adapter.flushPendingOperations('user-a');
    expect(rlsFlush.succeeded, isFalse);
    final row = await (db.select(db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals('user-a')))
        .getSingle();
    expect(row.attemptCount, SupabaseCloudSyncAdapter.permanentFailureSentinel);

    // Subsequent flush skips permanent row without calling gateway again.
    final skippedFlush = await adapter.flushPendingOperations('user-a');
    expect(skippedFlush.attempted, isFalse);
    expect(skippedFlush.succeeded, isFalse);
  });

  test('integrates with SafeSignOutService and GuestMergeService end-to-end',
      () async {
    final authRepo = _FakeAuthRepo(
      const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
    );
    addTearDown(authRepo.dispose);

    final adapter = SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: () => authRepo.currentAccount.id,
      delayFn: (_) async {},
    );
    addTearDown(adapter.dispose);

    final signOutService = SafeSignOutService(
      database: db,
      authRepository: authRepo,
      cloudSyncPort: adapter,
      logger: logger,
    );

    // Guest adds an item, signs in as user-a, merges, then signs out offline (retains),
    // then signs back in and signs out online (flushes & cleans up).
    final guestRepo = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: kGuestAccountId,
    );
    await guestRepo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        updatedAt: DateTime.utc(2026, 12, 19),
      ),
    );

    final mergeService = GuestMergeService(database: db, logger: logger);
    expect((await mergeService.mergeGuestDataToAccount('user-a')).isSuccess,
        isTrue);

    // Fail all transient attempts during offline sign-out -> data retained.
    gateway.errorQueue.addAll([
      const CloudSyncRemoteException(message: 'Offline', isTransient: true),
      const CloudSyncRemoteException(message: 'Offline', isTransient: true),
      const CloudSyncRemoteException(message: 'Offline', isTransient: true),
    ]);
    final offlineOut = await signOutService.signOutSafely();
    expect(offlineOut.valueOrNull!.localDataCleared, isFalse);
    expect(offlineOut.valueOrNull!.retainedPendingCount, 1);

    // Sign back in as user-a -> online sign-out flushes and clears local data.
    authRepo.setAccount(
      const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
    );
    final onlineOut = await signOutService.signOutSafely();
    expect(onlineOut.valueOrNull!.localDataCleared, isTrue);
    expect(onlineOut.valueOrNull!.retainedPendingCount, 0);
    expect(gateway.watchlist.containsKey('user-a:tmdb:movie:550'), isTrue);
    expect(await db.select(db.watchlistEntries).get(), isEmpty);
  });

  test('post-mutation debounced sync triggers for authenticated mutations and never for guest',
      () async {
    final adapter = SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: () => 'user-a',
      debounceDuration: const Duration(milliseconds: 30),
      delayFn: (_) async {},
    );
    addTearDown(adapter.dispose);

    var guestTriggerCount = 0;
    final guestRepo = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: kGuestAccountId,
      onAuthenticatedMutation: () => guestTriggerCount++,
    );
    await guestRepo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:1',
        externalId: '1',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Guest Movie',
        updatedAt: DateTime.utc(2026, 12, 20),
      ),
    );
    expect(guestTriggerCount, 0);
    expect(gateway.watchlist, isEmpty);

    final authRepo = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: 'user-a',
      onAuthenticatedMutation: adapter.scheduleDebouncedSync,
    );
    final now = DateTime.utc(2026, 12, 20);
    await authRepo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:2',
        externalId: '2',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Auth Movie',
        updatedAt: now,
      ),
    );
    await authRepo.upsertFavouriteItem(
      FavouriteItem(
        id: 'tmdb:movie:2',
        externalId: '2',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Auth Movie',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await authRepo.upsertWatchHistory(
      WatchHistoryItem(
        id: 'tmdb:movie:2',
        externalId: '2',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Auth Movie',
        positionSeconds: 120,
        durationSeconds: 3600,
        completed: false,
        updatedAt: now,
      ),
    );
    await authRepo.recordWatchHistoryEvent(
      WatchHistoryEvent(
        id: '22222222-3333-4444-8555-666666666666',
        externalId: '2',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Auth Movie',
        watchedAt: now,
        durationWatchedSeconds: 120,
      ),
    );
    await authRepo.upsertAccountPreferences({'autoplay': false});

    // Wait for debounced sync to fire once and upload all 5 mutations.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(gateway.watchlist.containsKey('user-a:tmdb:movie:2'), isTrue);
    expect(gateway.favourites.containsKey('user-a:tmdb:movie:2'), isTrue);
    expect(gateway.watchProgress.containsKey('user-a:tmdb:movie:2'), isTrue);
    expect(
      gateway.watchHistory
          .containsKey('22222222-3333-4444-8555-666666666666'),
      isTrue,
    );
    expect(
      gateway.userPreferences['user-a']?['preferences_json'],
      {'autoplay': false},
    );
  });

  test('ConnectivitySyncObserver triggers debounced sync only when authenticated with pending outbox',
      () async {
    var activeAccount = kGuestAccountId;
    var scheduledCount = 0;
    var probeCalls = 0;
    var online = false;
    final connectivityCtrl = StreamController<bool>.broadcast();
    addTearDown(connectivityCtrl.close);

    final port = _CountingSyncPort(
      onSchedule: () => scheduledCount++,
    );

    final observer = ConnectivitySyncObserver(
      database: db,
      cloudSyncPort: port,
      activeAccountIdReader: () => activeAccount,
      logger: logger,
      probeConnectivity: () async {
        probeCalls++;
        return online;
      },
      connectivityStream: connectivityCtrl.stream,
      pollInterval: const Duration(hours: 1),
    );
    observer.start();
    addTearDown(observer.dispose);

    // Guest mode: no probe, no sync.
    await observer.checkNow();
    expect(probeCalls, 0);
    expect(scheduledCount, 0);

    // Authenticated with empty outbox: no probe, no sync.
    activeAccount = 'user-a';
    await observer.checkNow();
    expect(probeCalls, 0);
    expect(scheduledCount, 0);

    // Add pending outbox row while offline -> probe runs, no sync scheduled.
    final repoA = LocalLibraryRepository(
      database: db,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:9',
        externalId: '9',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Offline Pending',
        updatedAt: DateTime.utc(2026, 12, 20),
      ),
    );
    await observer.checkNow();
    expect(probeCalls, 1);
    expect(scheduledCount, 0);

    // Connectivity returns -> stream & checkNow trigger debounced sync.
    online = true;
    connectivityCtrl.add(true);
    await Future<void>.delayed(Duration.zero);
    expect(scheduledCount, 1);
  });
}

class _CountingSyncPort implements CloudSyncPort {
  _CountingSyncPort({required this.onSchedule});

  final void Function() onSchedule;

  @override
  bool get isEnabled => true;

  @override
  SyncStatusSnapshot get currentSyncStatus => const SyncStatusSnapshot();

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => const Stream.empty();

  @override
  Future<void> syncIfAvailable() async {}

  @override
  void scheduleDebouncedSync() => onSchedule();

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) async =>
      const SyncFlushResult(attempted: false, succeeded: true);
}
