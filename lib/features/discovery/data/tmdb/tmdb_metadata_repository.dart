import 'package:dio/dio.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/media_item.dart';
import '../../domain/metadata_repository.dart';
import '../metadata_cache_store.dart';
import 'tmdb_dtos.dart';

/// TMDB REST API implementation of [MetadataRepository].
class TmdbMetadataRepository implements MetadataRepository {
  TmdbMetadataRepository({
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

  @override
  MetadataProviderId get providerId => MetadataProviderId.tmdb;

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) {
    final path = switch (type) {
      MediaType.movie => '/trending/movie/week',
      MediaType.tv => '/trending/tv/week',
      _ => '/trending/all/week',
    };
    return _fetchPagedList(
      cacheKey: 'tmdb:trending:${type?.name ?? 'all'}:p$page',
      path: path,
      queryParameters: <String, Object?>{'page': page},
      ttl: _feedTtl,
      forcedType: type,
      mediaTypeLabel: type?.name ?? 'all',
      cancelToken: cancelToken,
    );
  }

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) {
    if (type == MediaType.anime) {
      return Future.value(
        const FailureResult<PagedMediaResult>(
          ValidationFailure(
            message: 'TMDB repository handles movies and TV shows only.',
            code: 'unsupported_media_type',
          ),
        ),
      );
    }
    final path = type == MediaType.movie ? '/movie/popular' : '/tv/popular';
    return _fetchPagedList(
      cacheKey: 'tmdb:popular:${type.name}:p$page',
      path: path,
      queryParameters: <String, Object?>{'page': page},
      ttl: _feedTtl,
      forcedType: type,
      mediaTypeLabel: type.name,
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
    final path = switch (type) {
      MediaType.movie => '/search/movie',
      MediaType.tv => '/search/tv',
      _ => '/search/multi',
    };
    return _fetchPagedList(
      cacheKey:
          'tmdb:search:${type?.name ?? 'all'}:${trimmed.toLowerCase()}:p$page',
      path: path,
      queryParameters: <String, Object?>{
        'query': trimmed,
        'page': page,
        'include_adult': false,
      },
      ttl: _searchTtl,
      forcedType: type,
      mediaTypeLabel: type?.name ?? 'all',
      cancelToken: cancelToken,
    );
  }

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async {
    final cacheKey = 'tmdb:details:v2:${type.name}:$externalId';
    final cached = await cache.getValid(cacheKey);
    if (cached != null) {
      final item = tmdbJsonToMediaItem(cached, forcedType: type);
      if (item != null) return Success<MediaItem>(item);
    }

    if (!config.hasTmdbKey) {
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        final item = tmdbJsonToMediaItem(stale, forcedType: type);
        if (item != null) return Success<MediaItem>(item);
      }
      return const FailureResult<MediaItem>(
        ValidationFailure(
          message: 'TMDB API key is not configured.',
          code: 'tmdb_key_missing',
        ),
      );
    }

    final path = type == MediaType.movie
        ? '/movie/$externalId'
        : '/tv/$externalId';
    try {
      final resp = await dio.get<dynamic>(
        '${config.tmdbBaseUrl}$path',
        queryParameters: <String, Object?>{
          'api_key': config.tmdbApiKey,
          'append_to_response': type == MediaType.movie
              ? 'credits,recommendations,similar,release_dates'
              : 'credits,recommendations,similar',
        },
        cancelToken: cancelToken,
      );
      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        return const FailureResult<MediaItem>(
          UnexpectedFailure(
            message: 'Malformed TMDB details response.',
            code: 'malformed_response',
          ),
        );
      }
      final item = tmdbJsonToMediaItem(data, forcedType: type);
      if (item == null) {
        return const FailureResult<MediaItem>(
          NotFoundFailure(
            message: 'Media details could not be parsed.',
            code: 'tmdb_not_found',
          ),
        );
      }
      await cache.put(
        cacheKey: cacheKey,
        provider: providerId,
        mediaType: type.name,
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
        final item = tmdbJsonToMediaItem(stale, forcedType: type);
        if (item != null) {
          logger.info('TMDB', 'Serving stale cached details for $cacheKey');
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
    final cacheKey = 'tmdb:season:$tvId:s$seasonNumber';
    final cached = await cache.getValid(cacheKey);
    if (cached != null) {
      return Success<List<EpisodeSummary>>(
        tmdbSeasonJsonToEpisodes(cached, seasonNumber: seasonNumber),
      );
    }

    if (!config.hasTmdbKey) {
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        return Success<List<EpisodeSummary>>(
          tmdbSeasonJsonToEpisodes(stale, seasonNumber: seasonNumber),
        );
      }
      return const FailureResult<List<EpisodeSummary>>(
        ValidationFailure(
          message: 'TMDB API key is not configured.',
          code: 'tmdb_key_missing',
        ),
      );
    }

    try {
      final resp = await dio.get<dynamic>(
        '${config.tmdbBaseUrl}/tv/$tvId/season/$seasonNumber',
        queryParameters: <String, Object?>{'api_key': config.tmdbApiKey},
        cancelToken: cancelToken,
      );
      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        return const FailureResult<List<EpisodeSummary>>(
          UnexpectedFailure(
            message: 'Malformed TMDB season response.',
            code: 'malformed_response',
          ),
        );
      }
      final episodes = tmdbSeasonJsonToEpisodes(
        data,
        seasonNumber: seasonNumber,
      );
      await cache.put(
        cacheKey: cacheKey,
        provider: providerId,
        mediaType: MediaType.tv.name,
        payload: data,
        ttl: _detailsTtl,
      );
      return Success<List<EpisodeSummary>>(episodes);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return FailureResult<List<EpisodeSummary>>(mapDioExceptionToFailure(e));
      }
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        return Success<List<EpisodeSummary>>(
          tmdbSeasonJsonToEpisodes(stale, seasonNumber: seasonNumber),
        );
      }
      return FailureResult<List<EpisodeSummary>>(mapDioExceptionToFailure(e));
    }
  }

  Future<Result<PagedMediaResult>> _fetchPagedList({
    required String cacheKey,
    required String path,
    required Map<String, Object?> queryParameters,
    required Duration ttl,
    required String mediaTypeLabel,
    MediaType? forcedType,
    CancelToken? cancelToken,
  }) async {
    final cached = await cache.getValid(cacheKey);
    if (cached != null) {
      final parsed = _parsePagedPayload(
        cached,
        forcedType: forcedType,
        fromCache: true,
      );
      if (parsed != null) return Success<PagedMediaResult>(parsed);
    }

    if (!config.hasTmdbKey) {
      final stale = await cache.getStale(cacheKey);
      if (stale != null) {
        final parsed = _parsePagedPayload(
          stale,
          forcedType: forcedType,
          fromCache: true,
        );
        if (parsed != null) return Success<PagedMediaResult>(parsed);
      }
      return const FailureResult<PagedMediaResult>(
        ValidationFailure(
          message: 'TMDB API key is not configured.',
          code: 'tmdb_key_missing',
        ),
      );
    }

    try {
      final resp = await dio.get<dynamic>(
        '${config.tmdbBaseUrl}$path',
        queryParameters: <String, Object?>{
          ...queryParameters,
          'api_key': config.tmdbApiKey,
        },
        cancelToken: cancelToken,
      );
      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        return const FailureResult<PagedMediaResult>(
          UnexpectedFailure(
            message: 'Malformed TMDB response.',
            code: 'malformed_response',
          ),
        );
      }
      final parsed = _parsePagedPayload(
        data,
        forcedType: forcedType,
        fromCache: false,
      );
      if (parsed == null) {
        return const FailureResult<PagedMediaResult>(
          UnexpectedFailure(
            message: 'Missing results in TMDB response.',
            code: 'malformed_response',
          ),
        );
      }
      await cache.put(
        cacheKey: cacheKey,
        provider: providerId,
        mediaType: mediaTypeLabel,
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
        final parsed = _parsePagedPayload(
          stale,
          forcedType: forcedType,
          fromCache: true,
        );
        if (parsed != null) {
          logger.info('TMDB', 'Serving stale cached list for $cacheKey');
          return Success<PagedMediaResult>(parsed);
        }
      }
      return FailureResult<PagedMediaResult>(mapDioExceptionToFailure(e));
    }
  }

  PagedMediaResult? _parsePagedPayload(
    Map<String, dynamic> data, {
    MediaType? forcedType,
    required bool fromCache,
  }) {
    final results = data['results'];
    if (results is! List) return null;

    final items = <MediaItem>[];
    for (final entry in results.whereType<Map<String, dynamic>>()) {
      final item = tmdbJsonToMediaItem(entry, forcedType: forcedType);
      if (item != null) items.add(item);
    }

    final page = (data['page'] as num?)?.toInt() ?? 1;
    final totalPages = (data['total_pages'] as num?)?.toInt() ?? page;
    return PagedMediaResult(
      items: items,
      page: page,
      hasNextPage: page < totalPages,
      fromCache: fromCache,
    );
  }
}
