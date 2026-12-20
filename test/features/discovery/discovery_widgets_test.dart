import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/pages/media_details_page.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/discovery/presentation/widgets/flixora_top_nav.dart';
import 'package:flixora/features/discovery/presentation/widgets/media_details_chrome.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMetadataRepository implements MetadataRepository {
  _FakeMetadataRepository(this.providerId, this.items);

  @override
  final MetadataProviderId providerId;
  final List<MediaItem> items;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async {
    return Success<MediaItem>(items.first);
  }

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    return Success<PagedMediaResult>(
      PagedMediaResult(items: items, page: page, hasNextPage: false),
    );
  }

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    return Success<PagedMediaResult>(
      PagedMediaResult(items: items, page: page, hasNextPage: false),
    );
  }

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async {
    return const Success<List<EpisodeSummary>>([
      EpisodeSummary(
        episodeNumber: 1,
        seasonNumber: 1,
        name: 'Pilot Episode',
        runtimeMinutes: 45,
      ),
    ]);
  }

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final filtered = items
        .where((i) => i.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Success<PagedMediaResult>(
      PagedMediaResult(items: filtered, page: page, hasNextPage: false),
    );
  }
}

void main() {
  const sampleMovie = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Fight Club',
    overview: 'Sample overview',
    releaseYear: 1999,
    rating: 8.4,
    genres: ['Drama'],
  );

  const sampleAnime = MediaItem(
    externalId: '1',
    provider: MetadataProviderId.anilist,
    mediaType: MediaType.anime,
    title: 'Cowboy Bebop',
    overview: 'Space western',
    seasonLabel: 'Spring 1998',
    episodeCount: 26,
    relations: [
      MediaRelation(
        relationType: 'SIDE STORY',
        externalId: '5',
        provider: MetadataProviderId.anilist,
        mediaType: MediaType.anime,
        title: 'Cowboy Bebop: The Movie',
      ),
    ],
  );

  Widget buildApp(AppDatabase db) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        watchHistoryStreamProvider.overrideWith(
          (ref) => Stream.value(const <WatchHistoryItem>[]),
        ),
        watchlistStreamProvider.overrideWith(
          (ref) => Stream.value(const <WatchlistItem>[]),
        ),
        tmdbMetadataRepositoryProvider.overrideWithValue(
          _FakeMetadataRepository(MetadataProviderId.tmdb, [sampleMovie]),
        ),
        anilistMetadataRepositoryProvider.overrideWithValue(
          _FakeMetadataRepository(MetadataProviderId.anilist, [sampleAnime]),
        ),
      ],
      child: const FlixoraApp(),
    );
  }

  testWidgets(
    'uses NavigationBar on phone width and FlixoraTopNav on desktop width',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      // Phone viewport (<600)
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(buildApp(db));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(FlixoraTopNav), findsNothing);
      expect(find.text('Trending Now'), findsOneWidget);

      // Desktop 1280x720 (>=600)
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pumpAndSettle();

      expect(find.byType(FlixoraTopNav), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);

      // Desktop 1680x900
      tester.view.physicalSize = const Size(1680, 900);
      await tester.pumpAndSettle();

      expect(find.byType(FlixoraTopNav), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    },
  );

  testWidgets(
    'SearchPage debounces query and displays provider-badged results',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(buildApp(db));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Bebop');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Cowboy Bebop'), findsWidgets);
      expect(find.text('AniList'), findsWidgets);
    },
  );

  testWidgets(
    'MediaDetailsPage displays details, relations, and Play Authorized Sources action',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            watchlistStreamProvider.overrideWith(
              (ref) => Stream.value(const <WatchlistItem>[]),
            ),
            favouritesStreamProvider.overrideWith(
              (ref) => Stream.value(const <FavouriteItem>[]),
            ),
            anilistMetadataRepositoryProvider.overrideWithValue(
              _FakeMetadataRepository(MetadataProviderId.anilist, [
                sampleAnime,
              ]),
            ),
          ],
          child: const MaterialApp(
            home: MediaDetailsPage(initialItem: sampleAnime),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cowboy Bebop'), findsWidgets);
      expect(find.text('Related Anime'), findsOneWidget);
      expect(find.text('Cowboy Bebop: The Movie'), findsOneWidget);
      expect(find.text('Find Authorized Sources'), findsOneWidget);
    },
  );

  testWidgets(
    'MediaDetailsPage renders MovieDetailsView with cast and Watch Now',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      const sampleMovie = MediaItem(
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        overview: 'An insomniac office worker...',
        releaseYear: 1999,
        runtimeMinutes: 139,
        certification: 'R',
        rating: 8.4,
        voteCount: 28000,
        genres: ['Drama'],
        productionCompanies: ['20th Century Fox'],
        cast: [CastMember(name: 'Brad Pitt', character: 'Tyler Durden')],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            watchlistStreamProvider.overrideWith(
              (ref) => Stream.value(const <WatchlistItem>[]),
            ),
            favouritesStreamProvider.overrideWith(
              (ref) => Stream.value(const <FavouriteItem>[]),
            ),
            tmdbMetadataRepositoryProvider.overrideWithValue(
              _FakeMetadataRepository(MetadataProviderId.tmdb, [sampleMovie]),
            ),
          ],
          child: const MaterialApp(
            home: MediaDetailsPage(initialItem: sampleMovie),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fight Club'), findsOneWidget);
      expect(find.text('Watch Now'), findsOneWidget);
      expect(find.text('Brad Pitt'), findsOneWidget);
      expect(find.text('20th Century Fox'), findsOneWidget);
    },
  );

  testWidgets('MediaDetailsPage renders TvDetailsView with seasons', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    const sampleTv = MediaItem(
      externalId: '1399',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.tv,
      title: 'Game of Thrones',
      overview: 'Seven noble families fight...',
      releaseYear: 2011,
      seasonCount: 8,
      episodeCount: 73,
      status: 'Ended',
      seasons: [
        SeasonSummary(seasonNumber: 1, name: 'Season 1', episodeCount: 10),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          watchlistStreamProvider.overrideWith(
            (ref) => Stream.value(const <WatchlistItem>[]),
          ),
          favouritesStreamProvider.overrideWith(
            (ref) => Stream.value(const <FavouriteItem>[]),
          ),
          tmdbMetadataRepositoryProvider.overrideWithValue(
            _FakeMetadataRepository(MetadataProviderId.tmdb, [sampleTv]),
          ),
        ],
        child: const MaterialApp(home: MediaDetailsPage(initialItem: sampleTv)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Game of Thrones'), findsOneWidget);
    expect(find.text('Watch Series'), findsOneWidget);
    expect(find.text('Seasons & Episodes'), findsOneWidget);
    expect(find.text('Season 1 (10)'), findsOneWidget);
  });
}
