import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/discovery/presentation/widgets/media_details_chrome.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyRepo implements MetadataRepository {
  _EmptyRepo(this.providerId);

  @override
  final MetadataProviderId providerId;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async => const Success<MediaItem>(
    MediaItem(
      externalId: '1',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'Sample',
    ),
  );

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async => const Success<List<EpisodeSummary>>([]);

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );
}

void main() {
  testWidgets('FlixoraApp renders discovery shell with Riverpod overrides', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          watchHistoryStreamProvider.overrideWith(
            (ref) => Stream.value(const <WatchHistoryItem>[]),
          ),
          watchlistStreamProvider.overrideWith(
            (ref) => Stream.value(const <WatchlistItem>[]),
          ),
          tmdbMetadataRepositoryProvider.overrideWithValue(
            _EmptyRepo(MetadataProviderId.tmdb),
          ),
          anilistMetadataRepositoryProvider.overrideWithValue(
            _EmptyRepo(MetadataProviderId.anilist),
          ),
        ],
        child: const FlixoraApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Discover'), findsWidgets);
  });
}
