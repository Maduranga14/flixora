import 'dart:async';

import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/data/guest_merge_service.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/presentation/pages/watchlist_page.dart';
import 'package:flixora/features/discovery/presentation/widgets/home_content_rail.dart';
import 'package:flixora/features/discovery/presentation/widgets/media_details_chrome.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/library/domain/playback_progress_policy.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/playback_coordinator.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flixora/features/playback/presentation/pages/playback_page.dart';
import 'package:flixora/features/playback/presentation/playback_session_tracker.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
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

  const sampleMovie = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Fight Club',
  );

  group('Playback completion threshold & Continue Watching', () {
    test('marks >= 90% and <= 30s remaining (for >= 2m media) as completed', () {
      expect(
        isPlaybackCompleted(positionSeconds: 89, durationSeconds: 100),
        isFalse,
      );
      expect(
        isPlaybackCompleted(positionSeconds: 90, durationSeconds: 100),
        isTrue,
      );
      expect(
        isPlaybackCompleted(positionSeconds: 571, durationSeconds: 600),
        isTrue,
      );
      expect(
        isPlaybackCompleted(
          positionSeconds: 10,
          durationSeconds: 600,
          explicitlyCompleted: true,
        ),
        isTrue,
      );
    });

    test('shouldShowInContinueWatching excludes completed, zero, and deleted', () {
      final now = DateTime.utc(2026, 12, 20);
      final partial = WatchHistoryItem(
        id: 'tmdb:movie:550',
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        positionSeconds: 600,
        durationSeconds: 3600,
        completed: false,
        updatedAt: now,
      );
      final nearEnd = WatchHistoryItem(
        id: 'tmdb:movie:551',
        externalId: '551',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Near End',
        positionSeconds: 3580,
        durationSeconds: 3600,
        completed: false,
        updatedAt: now,
      );
      final zeroPos = WatchHistoryItem(
        id: 'tmdb:movie:552',
        externalId: '552',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Not Started',
        positionSeconds: 0,
        durationSeconds: 3600,
        completed: false,
        updatedAt: now,
      );
      final deleted = WatchHistoryItem(
        id: 'tmdb:movie:553',
        externalId: '553',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Deleted',
        positionSeconds: 500,
        durationSeconds: 3600,
        completed: false,
        updatedAt: now,
        deletedAt: now,
      );

      expect(shouldShowInContinueWatching(partial), isTrue);
      expect(shouldShowInContinueWatching(nearEnd), isFalse);
      expect(shouldShowInContinueWatching(zeroPos), isFalse);
      expect(shouldShowInContinueWatching(deleted), isFalse);
    });

    testWidgets('ContinueWatchingRail renders only active incomplete items', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 20);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContinueWatchingRail(
              items: [
                WatchHistoryItem(
                  id: 'tmdb:movie:1',
                  externalId: '1',
                  provider: MetadataProviderId.tmdb,
                  mediaType: MediaType.movie,
                  title: 'In Progress Movie',
                  positionSeconds: 300,
                  durationSeconds: 1800,
                  completed: false,
                  updatedAt: now,
                ),
                WatchHistoryItem(
                  id: 'tmdb:movie:2',
                  externalId: '2',
                  provider: MetadataProviderId.tmdb,
                  mediaType: MediaType.movie,
                  title: 'Finished Movie',
                  positionSeconds: 1750,
                  durationSeconds: 1800,
                  completed: false,
                  updatedAt: now,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('In Progress Movie'), findsOneWidget);
      expect(find.text('Finished Movie'), findsNothing);
      expect(find.text('17%'), findsOneWidget);
      expect(find.text('5m / 30m • 25m left'), findsOneWidget);
    });

    testWidgets('ContinueWatchingRail shows empty state when no active items', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ContinueWatchingRail(items: [])),
        ),
      );

      expect(find.text('Continue Watching'), findsOneWidget);
      expect(
        find.textContaining('No unfinished titles right now'),
        findsOneWidget,
      );
    });
  });

  group('PlaybackSessionTracker', () {
    test(
      'throttles playing updates, saves on pause/exit, and avoids duplicate events',
      () async {
        final repo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: kGuestAccountId,
        );
        var now = DateTime.utc(2026, 12, 20, 10, 0, 0);
        final tracker = PlaybackSessionTracker(
          libraryRepository: repo,
          item: sampleMovie,
          throttleInterval: const Duration(seconds: 10),
          clock: () => now,
        );
        await tracker.initializeEpoch();

        // Loading / idle without genuine playback should not persist or record event.
        await tracker.onStateUpdate(
          const PlaybackState(status: PlaybackStatus.loading),
        );
        expect(await repo.watchHistory().first, isEmpty);

        // First genuine playing tick at 5s saves immediately.
        await tracker.onStateUpdate(
          const PlaybackState(
            status: PlaybackStatus.playing,
            position: Duration(seconds: 5),
            duration: Duration(seconds: 1200),
          ),
        );
        var progress = await repo.watchHistory().first;
        expect(progress, hasLength(1));
        expect(progress.first.positionSeconds, 5);

        // Tick 4s later (within 10s throttle) should NOT overwrite position 5.
        now = now.add(const Duration(seconds: 4));
        await tracker.onStateUpdate(
          const PlaybackState(
            status: PlaybackStatus.playing,
            position: Duration(seconds: 9),
            duration: Duration(seconds: 1200),
          ),
        );
        progress = await repo.watchHistory().first;
        expect(progress.first.positionSeconds, 5);

        // Pause saves immediately even inside throttle window.
        now = now.add(const Duration(seconds: 2));
        await tracker.onStateUpdate(
          const PlaybackState(
            status: PlaybackStatus.paused,
            position: Duration(seconds: 11),
            duration: Duration(seconds: 1200),
          ),
        );
        progress = await repo.watchHistory().first;
        expect(progress.first.positionSeconds, 11);

        // Flush on exit saves final position and records exactly 1 event.
        now = now.add(const Duration(seconds: 3));
        const finalState = PlaybackState(
          status: PlaybackStatus.paused,
          position: Duration(seconds: 14),
          duration: Duration(seconds: 1200),
        );
        await tracker.flushOnExit(finalState);
        // Repeated flush or manual record call must not duplicate WatchHistoryEvent.
        await tracker.flushOnExit(finalState);
        await tracker.recordSessionIfGenuine(durationWatchedSeconds: 14);

        final events = await repo.watchHistoryEvents().first;
        expect(events, hasLength(1));
        expect(events.first.externalId, '550');
      },
    );

    test('non-genuine session (immediate error) records zero events', () async {
      final repo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: kGuestAccountId,
      );
      final tracker = PlaybackSessionTracker(
        libraryRepository: repo,
        item: sampleMovie,
      );
      await tracker.onStateUpdate(
        const PlaybackState(status: PlaybackStatus.loading),
      );
      await tracker.flushOnExit(
        const PlaybackState(status: PlaybackStatus.error),
      );

      expect(await repo.watchHistory().first, isEmpty);
      expect(await repo.watchHistoryEvents().first, isEmpty);
    });

    test('explicit restart increments progressEpoch and resets position', () async {
      final repo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: kGuestAccountId,
      );
      await repo.upsertWatchHistory(
        WatchHistoryItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Fight Club',
          positionSeconds: 1200,
          durationSeconds: 1200,
          completed: true,
          progressEpoch: 2,
          updatedAt: DateTime.utc(2026, 12, 20),
        ),
      );

      final tracker = PlaybackSessionTracker(
        libraryRepository: repo,
        item: sampleMovie,
      );
      await tracker.restart(durationSeconds: 1200);

      final progress = await repo.watchHistory().first;
      expect(progress, hasLength(1));
      expect(progress.first.progressEpoch, 3);
      expect(progress.first.positionSeconds, 0);
      expect(progress.first.completed, isFalse);
    });
  });

  group('Favourites UI & Account-Switch Rebinding', () {
    testWidgets(
      'DetailsFavouriteButton toggles offline and rebinds across account switches',
      (tester) async {
        final testAccountProvider =
            NotifierProvider<_TestAccountNotifier, String>(
              _TestAccountNotifier.new,
            );
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            activeAccountIdProvider.overrideWith(
              (ref) => ref.watch(testAccountProvider),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: DetailsFavouriteButton(item: sampleMovie)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Favourite'), findsOneWidget);
        await tester.tap(find.text('Favourite'));
        await tester.pumpAndSettle();
        expect(find.text('Favourited'), findsOneWidget);

        // Switch account from guest -> user-a: should isolate and show un-favourited.
        container.read(testAccountProvider.notifier).setAccount('user-a');
        await tester.pumpAndSettle();
        expect(find.text('Favourite'), findsOneWidget);

        // Switch back to guest: guest's favourite is preserved.
        container
            .read(testAccountProvider.notifier)
            .setAccount(kGuestAccountId);
        await tester.pumpAndSettle();
        expect(find.text('Favourited'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('WatchlistPage switches between Watchlist and Favourites tabs', (
      tester,
    ) async {
      final repo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: kGuestAccountId,
      );
      final now = DateTime.utc(2026, 12, 20);
      await repo.upsertWatchlistItem(
        WatchlistItem(
          id: 'tmdb:movie:550',
          externalId: '550',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Watchlist Title',
          updatedAt: now,
        ),
      );
      await repo.upsertFavouriteItem(
        FavouriteItem(
          id: 'tmdb:movie:999',
          externalId: '999',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Favourite Title',
          createdAt: now,
          updatedAt: now,
        ),
      );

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
          child: const MaterialApp(home: WatchlistPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Watchlist Title'), findsOneWidget);
      expect(find.text('Favourite Title'), findsNothing);

      await tester.tap(find.text('Favourites'));
      await tester.pumpAndSettle();

      expect(find.text('Favourite Title'), findsOneWidget);
      expect(find.text('Watchlist Title'), findsNothing);
    });
  });

  group('GuestMergeService AccountPreferences deterministic merge', () {
    test(
      'preserves existing account keys, fills missing guest keys, and rolls back on failure',
      () async {
        final guestRepo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: kGuestAccountId,
        );
        final userRepo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: 'user-1',
        );

        await guestRepo.upsertAccountPreferences({
          'auto_resume_enabled': false,
          'guest_only_key': 'from_guest',
        });
        await userRepo.upsertAccountPreferences({
          'auto_resume_enabled': true,
          'user_only_key': 'keep_me',
        });

        final mergeService = GuestMergeService(database: db, logger: logger);
        final summary = await mergeService.inspectGuestData();
        expect(summary.preferencesCount, 1);
        expect(summary.hasData, isTrue);

        // Simulated failure must roll back transaction and keep guest prefs intact.
        final failedRes = await mergeService.mergeGuestDataToAccount(
          'user-1',
          beforeDeleteGuestHook: () async => throw StateError('disk failure'),
        );
        expect(failedRes.isFailure, isTrue);
        expect(
          (await guestRepo.getAccountPreferences()).valueOrNull,
          {'auto_resume_enabled': false, 'guest_only_key': 'from_guest'},
        );

        // Successful merge preserves user-1's auto_resume_enabled=true and adds guest_only_key.
        final mergeRes = await mergeService.mergeGuestDataToAccount('user-1');
        expect(mergeRes.isSuccess, isTrue);
        expect(mergeRes.valueOrNull?.mergedPreferencesCount, 1);

        final mergedUserPrefs = (await userRepo.getAccountPreferences()).valueOrNull;
        expect(mergedUserPrefs, {
          'auto_resume_enabled': true,
          'user_only_key': 'keep_me',
          'guest_only_key': 'from_guest',
        });
        expect((await guestRepo.getAccountPreferences()).valueOrNull, isEmpty);

        // Idempotent re-run leaves merged prefs unchanged.
        final secondMerge = await mergeService.mergeGuestDataToAccount('user-1');
        expect(secondMerge.isSuccess, isTrue);
        expect(secondMerge.valueOrNull?.mergedPreferencesCount, 0);
      },
    );
  });

  group('Watch History UI, Account Isolation & Resume Safety', () {
    test(
      'unavailable playback source error does not reset existing saved progress',
      () async {
        final repo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: kGuestAccountId,
        );
        await repo.upsertWatchHistory(
          WatchHistoryItem(
            id: 'tmdb:tv:1399:s1:e2',
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'Game of Thrones',
            seasonNumber: 1,
            episodeNumber: 2,
            positionSeconds: 420,
            durationSeconds: 3000,
            completed: false,
            updatedAt: DateTime.utc(2026, 12, 20),
          ),
        );

        final tracker = PlaybackSessionTracker(
          libraryRepository: repo,
          item: const MediaItem(
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'Game of Thrones',
          ),
          seasonNumber: 1,
          episodeNumber: 2,
        );
        await tracker.onStateUpdate(
          const PlaybackState(status: PlaybackStatus.loading),
        );
        await tracker.onStateUpdate(
          const PlaybackState(status: PlaybackStatus.error),
        );
        await tracker.flushOnExit(
          const PlaybackState(status: PlaybackStatus.error),
        );

        final history = await repo.watchHistory().first;
        expect(history, hasLength(1));
        expect(history.first.positionSeconds, 420);
        expect(history.first.seasonNumber, 1);
        expect(history.first.episodeNumber, 2);
      },
    );

    testWidgets(
      'WatchlistPage History tab shows progress (including completed), distinct sessions, removal, empty state, and account isolation',
      (tester) async {
        final guestRepo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: kGuestAccountId,
        );
        final now = DateTime.utc(2026, 12, 20, 12, 0);
        await guestRepo.upsertWatchHistory(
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
        await guestRepo.recordWatchHistoryEvent(
          WatchHistoryEvent(
            id: 'evt:1',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            watchedAt: now.subtract(const Duration(days: 1)),
            durationWatchedSeconds: 600,
          ),
        );
        await guestRepo.recordWatchHistoryEvent(
          WatchHistoryEvent(
            id: 'evt:2',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            watchedAt: now,
            durationWatchedSeconds: 1200,
          ),
        );

        final testAccountProvider =
            NotifierProvider<_TestAccountNotifier, String>(
              _TestAccountNotifier.new,
            );
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            activeAccountIdProvider.overrideWith(
              (ref) => ref.watch(testAccountProvider),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: WatchlistPage(initialTab: LibraryTab.history),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Both Playback Progress (completed) and Viewing Sessions (2 events) render distinctly.
        expect(find.text('Playback Progress'), findsOneWidget);
        expect(find.text('Viewing Sessions'), findsOneWidget);
        expect(find.text('Completed'), findsOneWidget);
        expect(find.text('Fight Club'), findsNWidgets(3));

        // Switch to user-a (empty) -> shows empty state with zero guest leakage.
        container.read(testAccountProvider.notifier).setAccount('user-a');
        await tester.pumpAndSettle();
        expect(find.text('No Watch History yet'), findsOneWidget);

        // Switch back to guest and remove the progress entry.
        container
            .read(testAccountProvider.notifier)
            .setAccount(kGuestAccountId);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Remove from Watch History'));
        await tester.pumpAndSettle();

        expect(find.text('Playback Progress'), findsNothing);
        expect(find.text('Viewing Sessions'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping ContinueWatchingRail card navigates to PlaybackPage with saved startPosition, seasonNumber, and episodeNumber',
      (tester) async {
        final fakeCoordinator = _FakePlaybackCoordinator();
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            playbackCoordinatorProvider.overrideWithValue(fakeCoordinator),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: ContinueWatchingRail(
                  items: [
                    WatchHistoryItem(
                      id: 'tmdb:tv:1399:s2:e5',
                      externalId: '1399',
                      provider: MetadataProviderId.tmdb,
                      mediaType: MediaType.tv,
                      title: 'Game of Thrones',
                      seasonNumber: 2,
                      episodeNumber: 5,
                      positionSeconds: 420,
                      durationSeconds: 3000,
                      completed: false,
                      updatedAt: DateTime.utc(2026, 12, 20),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Game of Thrones'));
        await tester.pumpAndSettle();

        final page = tester.widget<PlaybackPage>(find.byType(PlaybackPage));
        expect(page.item.externalId, '1399');
        expect(page.seasonNumber, 2);
        expect(page.episodeNumber, 5);
        expect(page.startPosition, const Duration(seconds: 420));

        expect(fakeCoordinator.lastLoadedItem?.externalId, '1399');
        expect(fakeCoordinator.lastSeasonNumber, 2);
        expect(fakeCoordinator.lastEpisodeNumber, 5);
        expect(fakeCoordinator.lastStartPosition, const Duration(seconds: 420));
      },
    );

    testWidgets(
      'tapping Resume in WatchlistPage History tab navigates to PlaybackPage with saved startPosition, seasonNumber, and episodeNumber',
      (tester) async {
        final guestRepo = LocalLibraryRepository(
          database: db,
          logger: logger,
          activeAccountId: kGuestAccountId,
        );
        await guestRepo.upsertWatchHistory(
          WatchHistoryItem(
            id: 'tmdb:tv:1399:s3:e9',
            externalId: '1399',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.tv,
            title: 'Game of Thrones',
            seasonNumber: 3,
            episodeNumber: 9,
            positionSeconds: 915,
            durationSeconds: 3200,
            completed: false,
            updatedAt: DateTime.utc(2026, 12, 20),
          ),
        );

        final fakeCoordinator = _FakePlaybackCoordinator();
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            playbackCoordinatorProvider.overrideWithValue(fakeCoordinator),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: WatchlistPage(initialTab: LibraryTab.history),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Resume'));
        await tester.pumpAndSettle();

        final page = tester.widget<PlaybackPage>(find.byType(PlaybackPage));
        expect(page.item.externalId, '1399');
        expect(page.seasonNumber, 3);
        expect(page.episodeNumber, 9);
        expect(page.startPosition, const Duration(seconds: 915));

        expect(fakeCoordinator.lastLoadedItem?.externalId, '1399');
        expect(fakeCoordinator.lastSeasonNumber, 3);
        expect(fakeCoordinator.lastEpisodeNumber, 9);
        expect(fakeCoordinator.lastStartPosition, const Duration(seconds: 915));
      },
    );
  });
}

class _TestAccountNotifier extends Notifier<String> {
  @override
  String build() => kGuestAccountId;

  void setAccount(String id) => state = id;
}

class _FakeVideoPlayerBackend implements VideoPlayerBackend {
  final StreamController<PlaybackState> _controller =
      StreamController<PlaybackState>.broadcast();
  final PlaybackState _state = const PlaybackState(status: PlaybackStatus.idle);

  @override
  PlaybackState get currentState => _state;

  @override
  Stream<PlaybackState> get stateStream => _controller.stream;

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

class _FakePlaybackCoordinator implements PlaybackCoordinator {
  final _backend = _FakeVideoPlayerBackend();
  final _stateController = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = const PlaybackState(status: PlaybackStatus.ready);

  MediaItem? lastLoadedItem;
  int? lastSeasonNumber;
  int? lastEpisodeNumber;
  Duration? lastStartPosition;

  @override
  PlayableSource? get activeSource => null;

  @override
  List<PlayableSource> get availableSources => const [];

  @override
  VideoPlayerBackend get backend => _backend;

  @override
  PlaybackState get currentPlaybackState => _state;

  @override
  Stream<PlaybackState> get playbackStateStream => _stateController.stream;

  @override
  Future<Result<void>> loadForMedia(
    MediaItem item, {
    int? seasonNumber,
    int? episodeNumber,
    Duration? startPosition,
  }) async {
    lastLoadedItem = item;
    lastSeasonNumber = seasonNumber;
    lastEpisodeNumber = episodeNumber;
    lastStartPosition = startPosition;
    _state = const PlaybackState(status: PlaybackStatus.ready);
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }
    return const Success<void>(null);
  }

  @override
  Future<Result<void>> loadAndPlay(
    List<PlayableSource> candidates, {
    Duration? startPosition,
  }) async =>
      const Success<void>(null);

  @override
  Future<Result<void>> switchSource(PlayableSource source) async =>
      const Success<void>(null);

  @override
  Future<void> retryActiveOrNext() async {}

  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _backend.dispose();
  }
}
