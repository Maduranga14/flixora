import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/dashboard/domain/user_dashboard_models.dart';
import 'package:flixora/features/dashboard/presentation/pages/user_dashboard_page.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/presentation/widgets/flixora_top_nav.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/sync/domain/cloud_sync_port.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

  group('UserDashboardStats', () {
    test('computes real counts and watch time without fabricating values', () {
      final now = DateTime.utc(2026, 12, 20, 12, 0);
      final stats = UserDashboardStats.fromLibraryData(
        watchlist: [
          WatchlistItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            updatedAt: now,
          ),
          WatchlistItem(
            id: 'tmdb:movie:551',
            externalId: '551',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Deleted',
            updatedAt: now,
            deletedAt: now,
          ),
        ],
        favourites: [
          FavouriteItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            createdAt: now,
            updatedAt: now,
          ),
        ],
        progressItems: [
          WatchHistoryItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            positionSeconds: 1800,
            durationSeconds: 1800,
            completed: true,
            updatedAt: now,
          ),
          WatchHistoryItem(
            id: 'tmdb:tv:1399:s1:e1',
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'GoT',
            seasonNumber: 1,
            episodeNumber: 1,
            positionSeconds: 3000,
            durationSeconds: 3000,
            completed: true,
            updatedAt: now,
          ),
          WatchHistoryItem(
            id: 'tmdb:tv:1399:s1:e2',
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'GoT',
            seasonNumber: 1,
            episodeNumber: 2,
            positionSeconds: 420,
            durationSeconds: 3000,
            completed: false,
            updatedAt: now,
          ),
        ],
        historyEvents: [
          WatchHistoryEvent(
            id: 'evt:1',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            watchedAt: now,
            durationWatchedSeconds: 1800,
          ),
          WatchHistoryEvent(
            id: 'evt:2',
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'GoT',
            seasonNumber: 1,
            episodeNumber: 1,
            watchedAt: now,
            durationWatchedSeconds: 3000,
          ),
        ],
      );

      expect(stats.watchlistCount, 1);
      expect(stats.favouritesCount, 1);
      expect(stats.moviesWatched, 1);
      expect(stats.episodesWatched, 1);
      expect(stats.inProgressCount, 1);
      expect(stats.totalSessionsCount, 2);
      expect(stats.totalWatchSeconds, 4800);
      expect(stats.lastActivityAt, now);
    });
  });

  group('UserDashboardPage', () {
    testWidgets('renders all 6 sections and empty states in Guest Mode offline', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(logger),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: UserDashboardPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome, Guest'), findsOneWidget);
      expect(find.text('Guest Mode (Local)'), findsOneWidget);
      expect(find.text('Personal Statistics'), findsOneWidget);
      expect(find.text('Continue Watching'), findsOneWidget);
      expect(find.text('My Collections'), findsOneWidget);
      expect(find.text('No sessions yet'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Recent Viewing History'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Recent Viewing History'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Account & Synchronization'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Account & Synchronization'), findsOneWidget);
      expect(find.text('Cloud Sync: Local only (Guest Mode)'), findsOneWidget);
    });

    testWidgets(
      'displays authenticated stats, pending sync count, and isolates guest vs user data',
      (tester) async {
        final userRepo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: 'user-1',
        );
        final now = DateTime.utc(2026, 12, 20, 12, 0);
        await userRepo.upsertWatchlistItem(
          WatchlistItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            updatedAt: now,
          ),
        );
        await userRepo.upsertWatchHistory(
          WatchHistoryItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            positionSeconds: 1800,
            durationSeconds: 1800,
            completed: true,
            updatedAt: now,
          ),
        );

        final accountNotifier =
            NotifierProvider<_TestAuthAccountNotifier, AuthAccount>(
              _TestAuthAccountNotifier.new,
            );
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            currentAuthAccountProvider.overrideWith(
              (ref) => ref.watch(accountNotifier),
            ),
            cloudSyncPortProvider.overrideWithValue(const _FakeEnabledSyncPort()),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: UserDashboardPage()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Welcome back, Alex'), findsOneWidget);
        expect(find.text('Authenticated'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Cloud Sync: Pending upload (2)'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Cloud Sync: Pending upload (2)'), findsOneWidget);
        expect(find.text('Sync Now'), findsOneWidget);

        // Switch to guest: authenticated user data must not leak into guest dashboard.
        container
            .read(accountNotifier.notifier)
            .setAccount(const AuthAccount.guest());
        await tester.pumpAndSettle();

        expect(find.text('Cloud Sync: Local only (Guest Mode)'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Welcome, Guest'),
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Welcome, Guest'), findsOneWidget);
        expect(find.text('Fight Club'), findsNothing);
      },
    );

    testWidgets('FlixoraTopNav user icon opens dropdown list with Dashboard, History, and Sign In / Sign Out', (
      tester,
    ) async {
      int? selectedIdx;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FlixoraTopNav(
                selectedIndex: 0,
                isAuthenticated: false,
                onSelectIndex: (idx) => selectedIdx = idx,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.person_outline_rounded));
      await tester.pumpAndSettle();

      expect(find.text('User Dashboard'), findsOneWidget);
      expect(find.text('Watch History'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);

      await tester.tap(find.text('User Dashboard'));
      await tester.pumpAndSettle();

      expect(selectedIdx, 8);

      // Authenticated state shows Sign Out in the dropdown.
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FlixoraTopNav(
                selectedIndex: 0,
                isAuthenticated: true,
                onSelectIndex: (idx) => selectedIdx = idx,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.person_rounded));
      await tester.pumpAndSettle();

      expect(find.text('User Dashboard'), findsOneWidget);
      expect(find.text('Watch History'), findsOneWidget);
      expect(find.text('Sign Out'), findsOneWidget);
    });
  });
}

class _TestAuthAccountNotifier extends Notifier<AuthAccount> {
  @override
  AuthAccount build() => const AuthAccount(
    id: 'user-1',
    email: 'alex@example.com',
    displayName: 'Alex',
    isGuest: false,
  );

  void setAccount(AuthAccount account) => state = account;
}

class _FakeEnabledSyncPort implements CloudSyncPort {
  const _FakeEnabledSyncPort();

  @override
  bool get isEnabled => true;

  @override
  SyncStatusSnapshot get currentSyncStatus => const SyncStatusSnapshot();

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => const Stream.empty();

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) async =>
      const SyncFlushResult(attempted: true, succeeded: true);

  @override
  void scheduleDebouncedSync() {}

  @override
  Future<void> syncIfAvailable() async {}
}
