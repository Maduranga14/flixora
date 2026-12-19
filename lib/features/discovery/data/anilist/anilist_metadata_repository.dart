import 'package:dio/dio.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/media_item.dart';
import '../../domain/metadata_repository.dart';
import '../metadata_cache_store.dart';
import 'anilist_dtos.dart';

/// AniList GraphQL API implementation of [MetadataRepository].
class AniListMetadataRepository implements MetadataRepository {
  AniListMetadataRepository({
    required this.dio,
    required this.config,
    required this.cache,
    required this.logger,
  });

  final Dio dio;
  final AppConfig config;
  final MetadataCacheStore cache;
  final AppLogger logger;

  static const _feedTtl = Duration(hours: 6);
  static const _detailsTtl = Duration(hours: 24);
  static const _searchTtl = Duration(hours: 2);
  static const int _perPage = 20;

  static const String _pageQuery = r'''
query ($page: Int, $perPage: Int, $sort: [MediaSort], $search: String) {
  Page(page: $page, perPage: $perPage) {
    pageInfo {
      currentPage
      hasNextPage
    }
    media(type: ANIME, sort: $sort, search: $search, isAdult: false) {
      id
      title {
        english
        romaji
        native
      }
      description(asHtml: false)
      coverImage {
        extraLarge
        large
      }
      bannerImage
      genres
      averageScore
      episodes
      duration
      season
      seasonYear
      format
      status
    }
  }
}
''';

  static const String _detailsQuery = r'''
query ($id: Int) {
  Media(id: $id, type: ANIME) {
    id
    title {
      english
      romaji
      native
    }
    description(asHtml: false)
    coverImage {
      extraLarge
      large
    }
    bannerImage
    genres
    averageScore
    episodes
    duration
    season
    seasonYear
    format
    status
    studios(isMain: true) {
      nodes {
        name
      }
    }
    relations {
      edges {
        relationType
        node {
          id
          type
          format
          title {
            english
            romaji
            native
          }
          coverImage {
            large
          }
        }
      }
    }
    characters(sort: [ROLE, RELEVANCE, ID], perPage: 12) {
      edges {
        node {
          name {
            full
          }
          image {
            large
          }
        }
        voiceActors(language: JAPANESE, sort: [RELEVANCE, ID]) {
          name {
            full
          }
          image {
            large
          }
        }
      }
    }
  }
}
''';

  @override
  MetadataProviderId get providerId => MetadataProviderId.anilist;

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) {
    return _fetchPage(
      cacheKey: 'anilist:trending:p$page',
      variables: <String, Object?>{
        'page': page,
        'perPage': _perPage,
        'sort': const ['TRENDING_DESC'],
      },
      ttl: _feedTtl,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) {
    return _fetchPage(
      cacheKey: 'anilist:popular:p$page',
      variables: <String, Object?>{
        'page': page,
        'perPage': _perPage,
        'sort': const ['POPULARITY_DESC'],
      },
      ttl: _feedTtl,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return Future.value(
        const Success<PagedMediaResult>(
          PagedMediaResult(items: [], page: 1, hasNextPage: false),
        ),
      );
    }
    return _fetchPage(
      cacheKey: 'anilist:search:${trimmed.toLowerCase()}:p$page',
      variables: <String, Object?>{
        'page': page,
        'perPage': _perPage,
        'sort': const ['SEARCH_MATCH'],
        'search': trimmed,
      },
      ttl: _searchTtl,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async {
    final numericId = int.tryParse(externalId);
    if (numericId == null) {
      return const FailureResult<MediaItem>(
        ValidationFailure(
          message: 'Invalid AniList media ID.',
          code: 'invalid_anilist_id',
        ),
      );
    }

    final cacheKey = 'anilist:details:v2:$externalId';
    final cached = await cache.getValid(cacheKey);
    if (cached != null) {
      final item = _parseDetailsPayload(cached);
      if (item != null) return Success<MediaItem>(item);
    }

    try {
      final resp = await dio.post<dynamic>(
        config.anilistGraphqlUrl,
        data: <String, Object?>{
          'query': _detailsQuery,
          'variables': <String, Object?>{'id': numericId},
        },
        options: Options(extra: const <String, Object?>{'idempotent': true}),
        cancelToken: cancelToken,
      );

      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        return const FailureResult<MediaItem>(
          UnexpectedFailure(
            message: 'Malformed AniList details response.',
            code: 'malformed_response',
          ),
        );
      }

      final item = _parseDetailsPayload(data);
      if (item == null) {
        return const FailureResult<MediaItem>(
          NotFoundFailure(
            message: 'Anime details not found.',
            code: 'anilist_not_found',
          ),
        );
      }

      await cache.put(
        cacheKey: cacheKey,
        provider: providerId,
        mediaType: MediaType.anime.name,
        payload: data,
        ttl: _detailsTtl,
      );
      return Success<MediaItem>(item);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return FailureResult<MediaItem>(mapDioExceptionToFailure(e));
      }
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        final item = _parseDetailsPayload(stale);
        if (item != null) {
          logger.info('AniList', 'Serving stale cached details for $cacheKey');
          return Success<MediaItem>(item);
        }
      }
      return FailureResult<MediaItem>(mapDioExceptionToFailure(e));
    }
  }

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async {
    return const FailureResult<List<EpisodeSummary>>(
      ValidationFailure(
        message: 'AniList does not provide TV season episode breakdowns.',
        code: 'unsupported_operation',
      ),
    );
  }

  Future<Result<PagedMediaResult>> _fetchPage({
    required String cacheKey,
    required Map<String, Object?> variables,
    required Duration ttl,
    CancelToken? cancelToken,
  }) async {
    final cached = await cache.getValid(cacheKey);
    if (cached != null) {
      final parsed = _parsePagePayload(cached, fromCache: true);
      if (parsed != null) return Success<PagedMediaResult>(parsed);
    }

    try {
      final resp = await dio.post<dynamic>(
        config.anilistGraphqlUrl,
        data: <String, Object?>{'query': _pageQuery, 'variables': variables},
        options: Options(extra: const <String, Object?>{'idempotent': true}),
        cancelToken: cancelToken,
      );

      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        return const FailureResult<PagedMediaResult>(
          UnexpectedFailure(
            message: 'Malformed AniList response.',
            code: 'malformed_response',
          ),
        );
      }

      final parsed = _parsePagePayload(data, fromCache: false);
      if (parsed == null) {
        return const FailureResult<PagedMediaResult>(
          UnexpectedFailure(
            message: 'Missing Page data in AniList response.',
            code: 'malformed_response',
          ),
        );
      }

      await cache.put(
        cacheKey: cacheKey,
        provider: providerId,
        mediaType: MediaType.anime.name,
        payload: data,
        ttl: ttl,
      );
      return Success<PagedMediaResult>(parsed);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return FailureResult<PagedMediaResult>(mapDioExceptionToFailure(e));
      }
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        final parsed = _parsePagePayload(stale, fromCache: true);
        if (parsed != null) {
          logger.info('AniList', 'Serving stale cached page for $cacheKey');
          return Success<PagedMediaResult>(parsed);
        }
      }
      return FailureResult<PagedMediaResult>(mapDioExceptionToFailure(e));
    }
  }

  PagedMediaResult? _parsePagePayload(
    Map<String, dynamic> root, {
    required bool fromCache,
  }) {
    final data = root['data'];
    if (data is! Map<String, dynamic>) return null;
    final page = data['Page'];
    if (page is! Map<String, dynamic>) return null;
    final mediaList = page['media'];
    if (mediaList is! List) return null;

    final items = <MediaItem>[];
    for (final m in mediaList.whereType<Map<String, dynamic>>()) {
      final item = anilistJsonToMediaItem(m);
      if (item != null) items.add(item);
    }

    final pageInfo = page['pageInfo'];
    final currentPage = pageInfo is Map<String, dynamic>
        ? (pageInfo['currentPage'] as num?)?.toInt() ?? 1
        : 1;
    final hasNextPage = pageInfo is Map<String, dynamic>
        ? (pageInfo['hasNextPage'] as bool?) ?? false
        : false;

    return PagedMediaResult(
      items: items,
      page: currentPage,
      hasNextPage: hasNextPage,
      fromCache: fromCache,
    );
  }

  MediaItem? _parseDetailsPayload(Map<String, dynamic> root) {
    final data = root['data'];
    if (data is! Map<String, dynamic>) return null;
    final media = data['Media'];
    if (media is! Map<String, dynamic>) return null;
    return anilistJsonToMediaItem(media);
  }
}
