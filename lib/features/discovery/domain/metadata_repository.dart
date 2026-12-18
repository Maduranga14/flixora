import 'package:dio/dio.dart';

import '../../../core/errors/result.dart';
import 'media_item.dart';

/// Contract for metadata discovery providers (e.g. TMDB, AniList).
///
/// Intentionally decoupled from playable-source resolution.
abstract interface class MetadataRepository {
  MetadataProviderId get providerId;

  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  });

  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  });

  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  });

  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  });

  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  });
}
