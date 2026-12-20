import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late LocalLibraryRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalLibraryRepository(
      database: db,
      logger: StructuredAppLogger(verbose: false),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('AppDatabase initializes schemaVersion 2 with foreign keys enabled', () async {
    expect(db.schemaVersion, 2);
    final result = await db.customSelect('PRAGMA foreign_keys').getSingle();
    expect(result.data['foreign_keys'], 1);
  });

  test('watchlist prevents duplicates for same provider/type/externalId and isolates providers', () async {
    final tmdbItem = WatchlistItem(
      id: WatchlistItem.buildId(
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        externalId: '1',
      ),
      externalId: '1',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'TMDB Movie 1',
      status: WatchlistStatus.planned,
      updatedAt: DateTime.utc(2026, 1, 1),
    );

    // Same provider/type/externalId with a different id should replace, not duplicate
    final duplicateWithDifferentId = WatchlistItem(
      id: 'alt_id_1',
      externalId: '1',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'TMDB Movie 1 Updated',
      status: WatchlistStatus.watching,
      updatedAt: DateTime.utc(2026, 1, 2),
    );

    // Same externalId '1' but from AniList should coexist cleanly
    final anilistItem = WatchlistItem(
      id: WatchlistItem.buildId(
        provider: MetadataProviderId.anilist,
        mediaType: MediaType.anime,
        externalId: '1',
      ),
      externalId: '1',
      provider: MetadataProviderId.anilist,
      mediaType: MediaType.anime,
      title: 'Cowboy Bebop',
      status: WatchlistStatus.planned,
      updatedAt: DateTime.utc(2026, 1, 3),
    );

    expect((await repo.upsertWatchlistItem(tmdbItem)).isSuccess, isTrue);
    expect(
      (await repo.upsertWatchlistItem(duplicateWithDifferentId)).isSuccess,
      isTrue,
    );
    expect((await repo.upsertWatchlistItem(anilistItem)).isSuccess, isTrue);

    final list = await repo.watchWatchlist().first;
    expect(list, hasLength(2));
    expect(list.first.title, 'Cowboy Bebop');
    expect(list.last.title, 'TMDB Movie 1 Updated');
    expect(list.last.status, WatchlistStatus.watching);

    expect((await repo.removeWatchlistItem(anilistItem.id)).isSuccess, isTrue);
    expect(await repo.watchWatchlist().first, hasLength(1));
  });

  test('watch history distinguishes episodes and updates playback progress', () async {
    final ep1Id = WatchHistoryItem.buildId(
      provider: MetadataProviderId.anilist,
      mediaType: MediaType.anime,
      externalId: '1',
      seasonNumber: 1,
      episodeNumber: 1,
    );
    final ep2Id = WatchHistoryItem.buildId(
      provider: MetadataProviderId.anilist,
      mediaType: MediaType.anime,
      externalId: '1',
      seasonNumber: 1,
      episodeNumber: 2,
    );

    expect(
      (await repo.upsertWatchHistory(
        WatchHistoryItem(
          id: ep1Id,
          externalId: '1',
          provider: MetadataProviderId.anilist,
          mediaType: MediaType.anime,
          title: 'Cowboy Bebop',
          seasonNumber: 1,
          episodeNumber: 1,
          positionSeconds: 420,
          durationSeconds: 1440,
          completed: false,
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      ))
          .isSuccess,
      isTrue,
    );
    expect(
      (await repo.upsertWatchHistory(
        WatchHistoryItem(
          id: ep1Id,
          externalId: '1',
          provider: MetadataProviderId.anilist,
          mediaType: MediaType.anime,
          title: 'Cowboy Bebop',
          seasonNumber: 1,
          episodeNumber: 1,
          positionSeconds: 1440,
          durationSeconds: 1440,
          completed: true,
          updatedAt: DateTime.utc(2026, 1, 3),
        ),
      ))
          .isSuccess,
      isTrue,
    );
    expect(
      (await repo.upsertWatchHistory(
        WatchHistoryItem(
          id: ep2Id,
          externalId: '1',
          provider: MetadataProviderId.anilist,
          mediaType: MediaType.anime,
          title: 'Cowboy Bebop',
          seasonNumber: 1,
          episodeNumber: 2,
          positionSeconds: 60,
          durationSeconds: 1440,
          completed: false,
          updatedAt: DateTime.utc(2026, 1, 4),
        ),
      ))
          .isSuccess,
      isTrue,
    );

    final history = await repo.watchHistory().first;
    expect(history, hasLength(2));
    expect(history[0].episodeNumber, 2);
    expect(history[0].positionSeconds, 60);
    expect(history[1].episodeNumber, 1);
    expect(history[1].completed, isTrue);
    expect(history[1].positionSeconds, 1440);
  });
}
