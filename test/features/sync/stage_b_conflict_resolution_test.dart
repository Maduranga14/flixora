import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/sync/data/cloud_sync_remote_gateway.dart';
import 'package:flixora/features/sync/data/library_conflict_resolver.dart';
import 'package:flixora/features/sync/data/supabase_cloud_sync_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

class _ConflictTestGateway implements CloudSyncRemoteGateway {
  final Map<String, Map<String, dynamic>> watchlist = {};
  final Map<String, Map<String, dynamic>> favourites = {};
  final List<CloudSyncRemoteException> errorQueue = [];
  int totalCalls = 0;

  void _maybeThrow() {
    totalCalls++;
    if (errorQueue.isNotEmpty) {
      throw errorQueue.removeAt(0);
    }
  }

  Map<String, dynamic> _resolveAndStore(
    Map<String, Map<String, dynamic>> store,
    Map<String, dynamic> incoming,
  ) {
    final id = incoming['id'] as String;
    final existing = store[id];
    if (existing == null ||
        LibraryConflictResolver.shouldIncomingWin(
          incomingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(incoming),
          existingUpdatedAt: LibraryConflictResolver.parseUpdatedAt(existing),
          incomingDeletedAt: LibraryConflictResolver.parseDeletedAt(incoming),
          existingDeletedAt: LibraryConflictResolver.parseDeletedAt(existing),
        )) {
      store[id] = Map<String, dynamic>.from(incoming);
    }
    return Map<String, dynamic>.from(store[id]!);
  }

  @override
  Future<Map<String, dynamic>> upsertWatchlistRow(
    Map<String, dynamic> row,
  ) async {
    _maybeThrow();
    return _resolveAndStore(watchlist, row);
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
  Future<Map<String, dynamic>> upsertFavouriteRow(
    Map<String, dynamic> row,
  ) async {
    _maybeThrow();
    return _resolveAndStore(favourites, row);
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
  ) async =>
      <String, dynamic>{};

  @override
  Future<List<Map<String, dynamic>>> fetchWatchProgressRows(
    String userId,
  ) async =>
      const [];

  @override
  Future<void> upsertWatchHistoryEventRow(Map<String, dynamic> row) async {}

  @override
  Future<List<Map<String, dynamic>>> fetchWatchHistoryEventRows(
    String userId,
  ) async =>
      const [];

  @override
  Future<void> upsertUserPreferencesRow(Map<String, dynamic> row) async {}

  @override
  Future<Map<String, dynamic>?> fetchUserPreferencesRow(
    String userId,
  ) async =>
      null;
}

void main() {
  late AppDatabase dbDeviceA;
  late AppDatabase dbDeviceB;
  late _ConflictTestGateway gateway;
  late AppLogger logger;

  setUp(() {
    dbDeviceA = AppDatabase(NativeDatabase.memory());
    dbDeviceB = AppDatabase(NativeDatabase.memory());
    gateway = _ConflictTestGateway();
    logger = StructuredAppLogger(verbose: false);
  });

  tearDown(() async {
    await dbDeviceA.close();
    await dbDeviceB.close();
  });

  SupabaseCloudSyncAdapter makeAdapter(
    AppDatabase db,
    String Function() accountReader,
  ) {
    return SupabaseCloudSyncAdapter(
      database: db,
      gateway: gateway,
      logger: logger,
      activeAccountIdReader: accountReader,
      delayFn: (_) async {},
    );
  }

  test('newer remote update beats older local update for watchlist and favourites',
      () async {
    final tOld = DateTime.utc(2026, 12, 20, 10, 0);
    final tNew = DateTime.utc(2026, 12, 20, 10, 5);

    // Remote already has newer update from Device A.
    gateway.watchlist['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club (Newer Remote)',
      'poster_url': null,
      'status': 'completed',
      'updated_at': tNew.toIso8601String(),
      'deleted_at': null,
    };
    gateway.favourites['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club (Newer Remote Fav)',
      'poster_url': null,
      'created_at': tOld.toIso8601String(),
      'updated_at': tNew.toIso8601String(),
      'deleted_at': null,
    };

    // Device B has older offline updates.
    final repoB = LocalLibraryRepository(
      database: dbDeviceB,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoB.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club (Stale Local)',
        status: WatchlistStatus.planned,
        updatedAt: tOld,
      ),
    );
    await repoB.upsertFavouriteItem(
      FavouriteItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club (Stale Local Fav)',
        createdAt: tOld,
        updatedAt: tOld,
      ),
    );

    final adapterB = makeAdapter(dbDeviceB, () => 'user-a');
    addTearDown(adapterB.dispose);
    await adapterB.syncIfAvailable();

    // Remote must retain newer values, and Device B local must converge to remote.
    expect(
      gateway.watchlist['user-a:tmdb:movie:550']!['status'],
      'completed',
    );
    expect(
      gateway.favourites['user-a:tmdb:movie:550']!['title'],
      'Fight Club (Newer Remote Fav)',
    );
    final localWl = (await repoB.watchWatchlist().first).single;
    expect(localWl.status, WatchlistStatus.completed);
    expect(localWl.title, 'Fight Club (Newer Remote)');
    final localFav = (await repoB.watchFavourites().first).single;
    expect(localFav.title, 'Fight Club (Newer Remote Fav)');
    expect(await dbDeviceB.select(dbDeviceB.pendingSyncOutbox).get(), isEmpty);
  });

  test('newer local update beats older remote update', () async {
    final tOld = DateTime.utc(2026, 12, 20, 10, 0);
    final tNew = DateTime.utc(2026, 12, 20, 10, 10);

    gateway.watchlist['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club (Older Remote)',
      'poster_url': null,
      'status': 'planned',
      'updated_at': tOld.toIso8601String(),
      'deleted_at': null,
    };

    final repoA = LocalLibraryRepository(
      database: dbDeviceA,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club (Newer Local)',
        status: WatchlistStatus.watching,
        updatedAt: tNew,
      ),
    );

    final adapterA = makeAdapter(dbDeviceA, () => 'user-a');
    addTearDown(adapterA.dispose);
    await adapterA.syncIfAvailable();

    expect(
      gateway.watchlist['user-a:tmdb:movie:550']!['status'],
      'watching',
    );
    expect(
      gateway.watchlist['user-a:tmdb:movie:550']!['title'],
      'Fight Club (Newer Local)',
    );
  });

  test('delete on Device A vs stale update on Device B preserves tombstone (no resurrection)',
      () async {
    final tOld = DateTime.utc(2026, 12, 20, 10, 0);
    final tDelete = DateTime.utc(2026, 12, 20, 10, 5);

    gateway.watchlist['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club',
      'poster_url': null,
      'status': 'planned',
      'updated_at': tDelete.toIso8601String(),
      'deleted_at': tDelete.toIso8601String(),
    };
    gateway.favourites['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club',
      'poster_url': null,
      'created_at': tOld.toIso8601String(),
      'updated_at': tDelete.toIso8601String(),
      'deleted_at': tDelete.toIso8601String(),
    };

    // Device B has stale offline upserts from tOld.
    final repoB = LocalLibraryRepository(
      database: dbDeviceB,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoB.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        status: WatchlistStatus.watching,
        updatedAt: tOld,
      ),
    );
    await repoB.upsertFavouriteItem(
      FavouriteItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        createdAt: tOld,
        updatedAt: tOld,
      ),
    );

    final adapterB = makeAdapter(dbDeviceB, () => 'user-a');
    addTearDown(adapterB.dispose);
    await adapterB.syncIfAvailable();

    expect(
      gateway.watchlist['user-a:tmdb:movie:550']!['deleted_at'],
      isNotNull,
    );
    expect(
      gateway.favourites['user-a:tmdb:movie:550']!['deleted_at'],
      isNotNull,
    );
    expect(await repoB.watchWatchlist().first, isEmpty);
    expect(await repoB.watchFavourites().first, isEmpty);
  });

  test('update on Device A vs stale delete on Device B preserves newer active item',
      () async {
    final tStaleDelete = DateTime.utc(2026, 12, 20, 10, 0);
    final tNewerActive = DateTime.utc(2026, 12, 20, 10, 8);

    // Remote has newer active item from Device A.
    gateway.watchlist['user-a:tmdb:movie:550'] = {
      'id': 'user-a:tmdb:movie:550',
      'user_id': 'user-a',
      'provider': 'tmdb',
      'media_type': 'movie',
      'external_id': '550',
      'title': 'Fight Club (Re-added)',
      'poster_url': null,
      'status': 'planned',
      'updated_at': tNewerActive.toIso8601String(),
      'deleted_at': null,
    };

    // Device B has an older offline tombstone delete.
    await dbDeviceB.into(dbDeviceB.watchlistEntries).insert(
          WatchlistEntriesCompanion.insert(
            id: 'user-a:tmdb:movie:550',
            accountId: const Value('user-a'),
            externalId: '550',
            provider: 'tmdb',
            mediaType: 'movie',
            title: 'Fight Club',
            updatedAt: tStaleDelete,
            deletedAt: Value(tStaleDelete),
            syncState: const Value('pending_delete'),
          ),
        );
    await dbDeviceB.into(dbDeviceB.pendingSyncOutbox).insert(
          PendingSyncOutboxCompanion.insert(
            id: 'user-a:watchlist:user-a:tmdb:movie:550',
            accountId: 'user-a',
            entityType: 'watchlist',
            entityId: 'user-a:tmdb:movie:550',
            operation: 'delete',
            payloadJson: '{}',
            createdAt: tStaleDelete,
          ),
        );

    final adapterB = makeAdapter(dbDeviceB, () => 'user-a');
    addTearDown(adapterB.dispose);
    await adapterB.syncIfAvailable();

    expect(gateway.watchlist['user-a:tmdb:movie:550']!['deleted_at'], isNull);
    final repoB = LocalLibraryRepository(
      database: dbDeviceB,
      logger: logger,
      activeAccountId: 'user-a',
    );
    final items = await repoB.watchWatchlist().first;
    expect(items, hasLength(1));
    expect(items.single.title, 'Fight Club (Re-added)');
  });

  test('simultaneous changes with equal timestamps resolve deterministically (tombstone wins)',
      () {
    final tEqual = DateTime.utc(2026, 12, 20, 12, 0, 0);

    // Tombstone incoming beats active existing at equal timestamp.
    expect(
      LibraryConflictResolver.shouldIncomingWin(
        incomingUpdatedAt: tEqual,
        existingUpdatedAt: tEqual,
        incomingDeletedAt: tEqual,
        existingDeletedAt: null,
      ),
      isTrue,
    );

    // Active incoming does NOT resurrect tombstone existing at equal timestamp.
    expect(
      LibraryConflictResolver.shouldIncomingWin(
        incomingUpdatedAt: tEqual,
        existingUpdatedAt: tEqual,
        incomingDeletedAt: null,
        existingDeletedAt: tEqual,
      ),
      isFalse,
    );

    // Active vs active at equal timestamp is idempotent (keeps existing).
    expect(
      LibraryConflictResolver.shouldIncomingWin(
        incomingUpdatedAt: tEqual,
        existingUpdatedAt: tEqual,
        incomingDeletedAt: null,
        existingDeletedAt: null,
      ),
      isFalse,
    );
  });

  test('handles retry idempotency, offline retention, two-account isolation, and guest exclusion',
      () async {
    final t0 = DateTime.utc(2026, 12, 20, 12, 0);

    // Guest mutation never issues cloud requests.
    final guestRepo = LocalLibraryRepository(
      database: dbDeviceA,
      logger: logger,
      activeAccountId: kGuestAccountId,
    );
    await guestRepo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Guest Item',
        updatedAt: t0,
      ),
    );
    final guestAdapter = makeAdapter(dbDeviceA, () => kGuestAccountId);
    addTearDown(guestAdapter.dispose);
    await guestAdapter.syncIfAvailable();
    expect(gateway.totalCalls, 0);

    // Offline mutation on Account A is retained on transient failure, then succeeds on retry.
    final repoA = LocalLibraryRepository(
      database: dbDeviceA,
      logger: logger,
      activeAccountId: 'user-a',
    );
    await repoA.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'User A Item',
        updatedAt: t0,
      ),
    );
    final repoB = LocalLibraryRepository(
      database: dbDeviceB,
      logger: logger,
      activeAccountId: 'user-b',
    );
    await repoB.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'User B Item',
        updatedAt: t0,
      ),
    );

    gateway.errorQueue.addAll([
      const CloudSyncRemoteException(message: 'Offline 1', isTransient: true),
      const CloudSyncRemoteException(message: 'Offline 2', isTransient: true),
      const CloudSyncRemoteException(message: 'Offline 3', isTransient: true),
    ]);

    final adapterA = makeAdapter(dbDeviceA, () => 'user-a');
    addTearDown(adapterA.dispose);
    await adapterA.syncIfAvailable();
    // Outbox preserved when all retries fail.
    expect(
      await (dbDeviceA.select(dbDeviceA.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .get(),
      hasLength(1),
    );
    expect(gateway.watchlist, isEmpty);

    // Retry succeeds and repeated sync is idempotent.
    await adapterA.syncIfAvailable();
    await adapterA.syncIfAvailable();
    expect(
      await (dbDeviceA.select(dbDeviceA.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .get(),
      isEmpty,
    );

    // Account B syncs independently without affecting Account A.
    final adapterB = makeAdapter(dbDeviceB, () => 'user-b');
    addTearDown(adapterB.dispose);
    await adapterB.syncIfAvailable();

    expect(gateway.watchlist['user-a:tmdb:movie:550']!['title'], 'User A Item');
    expect(gateway.watchlist['user-b:tmdb:movie:550']!['title'], 'User B Item');
  });
}
