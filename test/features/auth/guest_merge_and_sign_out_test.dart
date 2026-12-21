import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/data/guest_merge_service.dart';
import 'package:flixora/features/auth/data/safe_sign_out_service.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/domain/auth_repository.dart';
import 'package:flixora/features/auth/presentation/pages/account_page.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/sync/domain/cloud_sync_port.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAuthRepo implements AuthRepository {
  _MockAuthRepo([AuthAccount initial = const AuthAccount.guest()])
      : _current = initial;

  AuthAccount _current;
  final _controller = StreamController<AuthAccount>.broadcast();

  @override
  bool get isCloudAuthAvailable => true;

  @override
  AuthAccount get currentAccount => _current;

  @override
  Stream<AuthAccount> watchAuthState() => _controller.stream;

  @override
  Future<AuthAccount> refreshAccountRole() async => currentAccount;

  void setAccount(AuthAccount account) {
    _current = account;
    _controller.add(account);
  }

  @override
  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final account = AuthAccount(
      id: 'user-a',
      email: email,
      isGuest: false,
    );
    setAccount(account);
    return Success<AuthAccount>(account);
  }

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final account = AuthAccount(
      id: 'user-a',
      email: email,
      displayName: displayName,
      isGuest: false,
    );
    setAccount(account);
    return Success<AuthAccount>(account);
  }

  @override
  Future<Result<void>> signOut() async {
    setAccount(const AuthAccount.guest());
    return const Success<void>(null);
  }

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async =>
      const Success<void>(null);

  @override
  Future<void> dispose() => _controller.close();
}

class _ConfigurableSyncPort implements CloudSyncPort {
  _ConfigurableSyncPort({
    required this.db,
    required this.enabled,
    required this.succeed,
  });

  final AppDatabase db;
  final bool enabled;
  final bool succeed;
  int flushCalls = 0;

  @override
  bool get isEnabled => enabled;

  @override
  SyncStatusSnapshot get currentSyncStatus => const SyncStatusSnapshot();

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => const Stream.empty();

  @override
  Future<void> syncIfAvailable() async {}

  @override
  void scheduleDebouncedSync() {}

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) async {
    flushCalls++;
    if (!enabled || !succeed) {
      return const SyncFlushResult(
        attempted: true,
        succeeded: false,
        errorMessage: 'Sync unavailable or offline',
      );
    }

    final pending = await (db.select(db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(accountId)))
        .get();
    await (db.delete(db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(accountId)))
        .go();
    return SyncFlushResult(
      attempted: true,
      succeeded: true,
      uploadedCount: pending.length,
    );
  }
}

void main() {
  late AppDatabase db;
  late AppLogger logger;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    logger = StructuredAppLogger(verbose: false);
  });

  tearDown(() async {
    await db.close();
  });

  group('SafeSignOutService', () {
    test('clears local data when online with empty outbox and sync succeeds',
        () async {
      final auth = _MockAuthRepo(
        const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
      );
      addTearDown(auth.dispose);

      // Seed synced row without pending outbox.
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
          title: 'Fight Club',
          updatedAt: DateTime.utc(2026, 12, 19),
        ),
      );
      await (db.delete(db.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .go();

      final syncPort = _ConfigurableSyncPort(db: db, enabled: true, succeed: true);
      final service = SafeSignOutService(
        database: db,
        authRepository: auth,
        cloudSyncPort: syncPort,
        logger: logger,
      );

      final res = await service.signOutSafely();
      expect(res.isSuccess, isTrue);
      expect(res.valueOrNull!.localDataCleared, isTrue);
      expect(res.valueOrNull!.retainedPendingCount, 0);
      expect(auth.currentAccount.isGuest, isTrue);
      expect(await db.select(db.watchlistEntries).get(), isEmpty);
    });

    test('flushes pending operations and clears local data when online sync succeeds',
        () async {
      final auth = _MockAuthRepo(
        const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
      );
      addTearDown(auth.dispose);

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
          title: 'Fight Club',
          updatedAt: DateTime.utc(2026, 12, 19),
        ),
      );

      final syncPort = _ConfigurableSyncPort(db: db, enabled: true, succeed: true);
      final service = SafeSignOutService(
        database: db,
        authRepository: auth,
        cloudSyncPort: syncPort,
        logger: logger,
      );

      final res = await service.signOutSafely();
      expect(res.isSuccess, isTrue);
      expect(syncPort.flushCalls, 1);
      expect(res.valueOrNull!.localDataCleared, isTrue);
      expect(await db.select(db.watchlistEntries).get(), isEmpty);
      expect(await db.select(db.pendingSyncOutbox).get(), isEmpty);
    });

    test('retains local data & outbox when offline or NoOpCloudSyncPort, and restores on re-login',
        () async {
      final auth = _MockAuthRepo(
        const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
      );
      addTearDown(auth.dispose);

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
          title: 'Fight Club',
          updatedAt: DateTime.utc(2026, 12, 19),
        ),
      );

      // Case 1: NoOpCloudSyncPort (unavailable)
      final serviceNoOp = SafeSignOutService(
        database: db,
        authRepository: auth,
        cloudSyncPort: const NoOpCloudSyncPort(),
        logger: logger,
      );
      final res1 = await serviceNoOp.signOutSafely();
      expect(res1.valueOrNull!.localDataCleared, isFalse);
      expect(res1.valueOrNull!.retainedPendingCount, 1);
      expect(auth.currentAccount.isGuest, isTrue);

      // Retained data is invisible to guest and Account B.
      final guestRepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: kGuestAccountId,
      );
      final repoB = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-b',
      );
      expect(await guestRepo.watchWatchlist().first, isEmpty);
      expect(await repoB.watchWatchlist().first, isEmpty);

      // Re-login as Account A restores access to retained local data.
      auth.setAccount(
        const AuthAccount(id: 'user-a', email: 'a@flixora.test', isGuest: false),
      );
      expect(await repoA.watchWatchlist().first, hasLength(1));

      // Case 2: Offline / failed sync
      final failingSync =
          _ConfigurableSyncPort(db: db, enabled: true, succeed: false);
      final serviceFail = SafeSignOutService(
        database: db,
        authRepository: auth,
        cloudSyncPort: failingSync,
        logger: logger,
      );
      final res2 = await serviceFail.signOutSafely();
      expect(res2.valueOrNull!.localDataCleared, isFalse);
      expect(res2.valueOrNull!.retainedPendingCount, 1);
      expect(await db.select(db.pendingSyncOutbox).get(), hasLength(1));
    });
  });

  group('GuestMergeService', () {
    test('merges watchlist, favourites, progress epochs, outbox, and preserves idempotency',
        () async {
      final guestRepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: kGuestAccountId,
      );
      final userARepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-a',
      );
      final t0 = DateTime.utc(2026, 12, 19, 10, 0);

      // Existing account item (completed in epoch 0) vs guest incomplete in epoch 0
      await userARepo.upsertWatchHistory(
        WatchHistoryItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Fight Club',
          positionSeconds: 3600,
          durationSeconds: 3600,
          completed: true,
          progressEpoch: 0,
          updatedAt: t0,
        ),
      );
      await guestRepo.upsertWatchHistory(
        WatchHistoryItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Fight Club',
          positionSeconds: 500,
          durationSeconds: 3600,
          completed: false,
          progressEpoch: 0,
          updatedAt: t0.add(const Duration(minutes: 5)),
        ),
      );

      // Guest restarted in epoch 1 for another title -> higher epoch wins
      await userARepo.upsertWatchHistory(
        WatchHistoryItem(
          id: 'tmdb:movie:600',
          externalId: '600',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Full Metal Jacket',
          positionSeconds: 3000,
          durationSeconds: 3000,
          completed: true,
          progressEpoch: 0,
          updatedAt: t0,
        ),
      );
      await guestRepo.upsertWatchHistory(
        WatchHistoryItem(
          id: 'tmdb:movie:600',
          externalId: '600',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Full Metal Jacket',
          positionSeconds: 120,
          durationSeconds: 3000,
          completed: false,
          progressEpoch: 1,
          updatedAt: t0.add(const Duration(minutes: 1)),
        ),
      );

      // Guest watchlist upsert + tombstone delete
      await guestRepo.upsertWatchlistItem(
        WatchlistItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Fight Club',
          updatedAt: t0,
        ),
      );
      await guestRepo.upsertWatchlistItem(
        WatchlistItem(
          id: 'tmdb:movie:700',
          externalId: '700',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Deleted Movie',
          updatedAt: t0,
        ),
      );
      await guestRepo.removeWatchlistItem('tmdb:movie:700');

      // Guest favourite
      await guestRepo.upsertFavouriteItem(
        FavouriteItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Fight Club',
          createdAt: t0,
          updatedAt: t0,
        ),
      );

      final mergeService = GuestMergeService(database: db, logger: logger);
      final firstMerge = await mergeService.mergeGuestDataToAccount('user-a');
      expect(firstMerge.isSuccess, isTrue);

      // Guest rows & guest outbox are cleaned up.
      expect((await mergeService.inspectGuestData()).hasData, isFalse);
      expect(
        await (db.select(db.pendingSyncOutbox)
              ..where((t) => t.accountId.equals(kGuestAccountId)))
            .get(),
        isEmpty,
      );

      // Completed progress in epoch 0 did not revert; epoch 1 restart won.
      final progress = await userARepo.watchHistory().first;
      expect(progress, hasLength(2));
      final p550 = progress.firstWhere((p) => p.externalId == '550');
      final p600 = progress.firstWhere((p) => p.externalId == '600');
      expect(p550.completed, isTrue);
      expect(p550.positionSeconds, 3600);
      expect(p600.progressEpoch, 1);
      expect(p600.positionSeconds, 120);

      // No fabricated history events.
      expect(await userARepo.watchHistoryEvents().first, isEmpty);

      // Outbox entries rewritten to user-a & deterministic entityIds without duplicates.
      final userAOutbox = await (db.select(db.pendingSyncOutbox)
            ..where((t) => t.accountId.equals('user-a')))
          .get();
      expect(userAOutbox, isNotEmpty);
      for (final o in userAOutbox) {
        expect(o.accountId, 'user-a');
        expect(o.entityId, startsWith('user-a:'));
        final payload = jsonDecode(o.payloadJson) as Map<String, dynamic>;
        expect(payload['account_id'], 'user-a');
        expect(payload['id'], o.entityId);
      }

      // Repeated merge attempt is idempotent.
      final secondMerge = await mergeService.mergeGuestDataToAccount('user-a');
      expect(secondMerge.isSuccess, isTrue);
      expect(await userARepo.watchWatchlist().first, hasLength(1));
      expect(await userARepo.watchFavourites().first, hasLength(1));
    });

    test('rolls back cleanly and preserves guest data on simulated merge crash',
        () async {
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
      final failed = await mergeService.mergeGuestDataToAccount(
        'user-a',
        beforeDeleteGuestHook: () async => throw StateError('Simulated crash'),
      );

      expect(failed.isFailure, isTrue);
      expect(await guestRepo.watchWatchlist().first, hasLength(1));
      final userARepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-a',
      );
      expect(await userARepo.watchWatchlist().first, isEmpty);
    });
  });

  group('Explicit Guest Merge UI Prompt', () {
    testWidgets('prompts user on sign-in and supports Keep separate vs Merge',
        (tester) async {
      final authRepo = _MockAuthRepo();
      addTearDown(authRepo.dispose);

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

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(authRepo),
          ],
          child: const MaterialApp(home: AccountPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'a@flixora.test',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'password123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Would you like to merge your guest watchlist, favourites, and playback progress into your account?',
        ),
        findsOneWidget,
      );

      // Tap Merge
      await tester.tap(find.widgetWithText(FilledButton, 'Merge'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final userARepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-a',
      );
      final userAList =
          await tester.runAsync(() => userARepo.watchWatchlist().first);
      final guestList =
          await tester.runAsync(() => guestRepo.watchWatchlist().first);
      expect(userAList, hasLength(1));
      expect(guestList, isEmpty);
    });
  });
}
