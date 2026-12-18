import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/config/app_environment.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/network/dio_client.dart';
import 'package:flixora/features/discovery/data/anilist/anilist_metadata_repository.dart';
import 'package:flixora/features/discovery/data/metadata_cache_store.dart';
import 'package:flixora/features/discovery/data/tmdb/tmdb_metadata_repository.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;
  int callCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    callCount++;
    return onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, [int statusCode = 200]) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  late AppDatabase db;
  late DateTime now;
  late MetadataCacheStore cache;
  late StructuredAppLogger logger;

  const tmdbConfig = AppConfig(
    environment: AppEnvironment.development,
    tmdbApiKey: 'demo_key',
    tmdbBaseUrl: 'https://api.themoviedb.org/3',
    anilistGraphqlUrl: 'https://graphql.anilist.co',
    internetArchiveBaseUrl: 'https://archive.org',
    enableVerboseLogging: false,
    connectTimeout: Duration(seconds: 5),
    receiveTimeout: Duration(seconds: 5),
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 1, 1);
    logger = StructuredAppLogger(verbose: false);
    cache = MetadataCacheStore(
      database: db,
      logger: logger,
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('TmdbMetadataRepository', () {
    test('fetches popular movies, caches result, and serves stale cache on network error', () async {
      var failNetwork = false;
      final adapter = _MockAdapter((options) async {
        if (failNetwork) {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'offline',
          );
        }
        return _jsonResponse({
          'page': 1,
          'total_pages': 2,
          'results': [
            {
              'id': 550,
              'title': 'Fight Club',
              'overview': 'Insomnia...',
              'poster_path': '/poster.jpg',
              'release_date': '1999-10-15',
              'vote_average': 8.4,
              'genre_ids': [18],
            }
          ],
        });
      });

      final dio = DioClientFactory(config: tmdbConfig, logger: logger)
          .create(retryBaseDelay: const Duration(milliseconds: 1), maxRetries: 0);
      dio.httpClientAdapter = adapter;

      final repo = TmdbMetadataRepository(
        dio: dio,
        config: tmdbConfig,
        cache: cache,
        logger: logger,
      );

      final first = await repo.getPopular(type: MediaType.movie, page: 1);
      expect(first.isSuccess, isTrue);
      expect(first.valueOrNull!.items.single.title, 'Fight Club');
      expect(first.valueOrNull!.items.single.genres, ['Drama']);
      expect(first.valueOrNull!.hasNextPage, isTrue);
      expect(first.valueOrNull!.fromCache, isFalse);
      expect(adapter.callCount, 1);

      // Fresh cache hit should not invoke network
      final cached = await repo.getPopular(type: MediaType.movie, page: 1);
      expect(cached.isSuccess, isTrue);
      expect(cached.valueOrNull!.fromCache, isTrue);
      expect(adapter.callCount, 1);

      // Expire cache and simulate network failure -> stale fallback
      now = now.add(const Duration(hours: 12));
      failNetwork = true;
      final staleFallback = await repo.getPopular(type: MediaType.movie, page: 1);
      expect(staleFallback.isSuccess, isTrue);
      expect(staleFallback.valueOrNull!.fromCache, isTrue);
      expect(staleFallback.valueOrNull!.items.single.externalId, '550');

      dio.close();
    });

    test('fetches TV details and season episodes', () async {
      final adapter = _MockAdapter((options) async {
        if (options.path.endsWith('/season/1')) {
          return _jsonResponse({
            'episodes': [
              {
                'episode_number': 1,
                'season_number': 1,
                'name': 'Pilot',
                'runtime': 58,
              }
            ],
          });
        }
        return _jsonResponse({
          'id': 1396,
          'name': 'Breaking Bad',
          'number_of_seasons': 5,
          'number_of_episodes': 62,
          'seasons': [
            {'season_number': 1, 'name': 'Season 1', 'episode_count': 7}
          ],
        });
      });

      final dio = DioClientFactory(config: tmdbConfig, logger: logger).create();
      dio.httpClientAdapter = adapter;

      final repo = TmdbMetadataRepository(
        dio: dio,
        config: tmdbConfig,
        cache: cache,
        logger: logger,
      );

      final details = await repo.getDetails(externalId: '1396', type: MediaType.tv);
      expect(details.isSuccess, isTrue);
      expect(details.valueOrNull!.seasons, hasLength(1));

      final episodes = await repo.getTvSeasonDetails(tvId: '1396', seasonNumber: 1);
      expect(episodes.isSuccess, isTrue);
      expect(episodes.valueOrNull!.single.name, 'Pilot');
      expect(episodes.valueOrNull!.single.runtimeMinutes, 58);

      dio.close();
    });

    test('returns ValidationFailure when TMDB key is missing and does not cache malformed response', () async {
      const noKeyConfig = AppConfig(
        environment: AppEnvironment.development,
        tmdbApiKey: '',
        tmdbBaseUrl: 'https://api.themoviedb.org/3',
        anilistGraphqlUrl: 'https://graphql.anilist.co',
        internetArchiveBaseUrl: 'https://archive.org',
        enableVerboseLogging: false,
        connectTimeout: Duration(seconds: 5),
        receiveTimeout: Duration(seconds: 5),
      );
      final dio = Dio();
      final repo = TmdbMetadataRepository(
        dio: dio,
        config: noKeyConfig,
        cache: cache,
        logger: logger,
      );

      final missingKeyRes = await repo.getTrending();
      expect(missingKeyRes.isFailure, isTrue);
      expect(missingKeyRes.failureOrNull!.code, 'tmdb_key_missing');

      // Malformed payload with valid key should not be cached
      final badAdapter = _MockAdapter(
        (options) async => _jsonResponse({'unexpected': true}),
      );
      dio.httpClientAdapter = badAdapter;
      final repoWithKey = TmdbMetadataRepository(
        dio: dio,
        config: tmdbConfig,
        cache: cache,
        logger: logger,
      );
      final badRes = await repoWithKey.getTrending();
      expect(badRes.isFailure, isTrue);
      expect(await cache.getStale('tmdb:trending:all:p1'), isNull);
      dio.close();
    });
  });

  group('AniListMetadataRepository', () {
    test('fetches popular anime and details with relations', () async {
      final adapter = _MockAdapter((options) async {
        final body = options.data as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('Media(id:')) {
          return _jsonResponse({
            'data': {
              'Media': {
                'id': 1,
                'title': {'english': 'Cowboy Bebop', 'romaji': 'Cowboy Bebop'},
                'description': '<p>Space bounty hunters.</p>',
                'averageScore': 86,
                'episodes': 26,
                'format': 'TV',
                'status': 'FINISHED',
                'season': 'SPRING',
                'seasonYear': 1998,
                'genres': ['Action', 'Sci-Fi'],
                'relations': {
                  'edges': [
                    {
                      'relationType': 'SIDE_STORY',
                      'node': {
                        'id': 5,
                        'type': 'ANIME',
                        'format': 'MOVIE',
                        'title': {'english': 'Cowboy Bebop: The Movie'},
                        'coverImage': {'large': 'https://img.example/movie.jpg'},
                      }
                    }
                  ]
                }
              }
            }
          });
        }
        return _jsonResponse({
          'data': {
            'Page': {
              'pageInfo': {'currentPage': 1, 'hasNextPage': true},
              'media': [
                {
                  'id': 1,
                  'title': {'english': 'Cowboy Bebop'},
                  'averageScore': 86,
                  'episodes': 26,
                  'seasonYear': 1998,
                }
              ]
            }
          }
        });
      });

      final dio = DioClientFactory(config: tmdbConfig, logger: logger).create();
      dio.httpClientAdapter = adapter;

      final repo = AniListMetadataRepository(
        dio: dio,
        config: tmdbConfig,
        cache: cache,
        logger: logger,
      );

      final popular = await repo.getPopular(type: MediaType.anime, page: 1);
      expect(popular.isSuccess, isTrue);
      expect(popular.valueOrNull!.items.single.title, 'Cowboy Bebop');
      expect(popular.valueOrNull!.items.single.rating, closeTo(8.6, 0.01));

      final details = await repo.getDetails(
        externalId: '1',
        type: MediaType.anime,
      );
      expect(details.isSuccess, isTrue);
      expect(details.valueOrNull!.overview, 'Space bounty hunters.');
      expect(details.valueOrNull!.seasonLabel, 'Spring 1998');
      expect(details.valueOrNull!.relations, hasLength(1));
      expect(details.valueOrNull!.relations.single.relationType, 'SIDE STORY');

      dio.close();
    });
  });
}
