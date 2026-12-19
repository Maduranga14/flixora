import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../domain/embed_provider.dart';

/// Parsed catalogue entry from a provider API feed.
///
/// Strictly uses TMDB IDs; IMDb fields are ignored.
class EmbedFeedEntry {
  const EmbedFeedEntry({
    required this.tmdbId,
    required this.contentType,
    this.quality,
    this.season,
    this.episode,
  });

  final String tmdbId;
  final EmbedContentType contentType;
  final String? quality;
  final int? season;
  final int? episode;

  String get dedupeKey {
    if (contentType == EmbedContentType.tv &&
        season != null &&
        episode != null) {
      return '${contentType.name}:$tmdbId:s$season:e$episode';
    }
    return '${contentType.name}:$tmdbId';
  }
}

/// Parsed API feed response payload.
class EmbedFeedResponse {
  const EmbedFeedResponse({
    required this.status,
    required this.contentType,
    required this.entries,
  });

  final int status;
  final EmbedContentType contentType;
  final List<EmbedFeedEntry> entries;
}

/// Parses provider API feed JSON responses into deduplicated [EmbedFeedEntry]s.
class EmbedFeedParser {
  const EmbedFeedParser();

  static final RegExp _positiveDigits = RegExp(r'^[1-9][0-9]*$');

  Result<EmbedFeedResponse> parse(
    Object? rawData, {
    required EmbedContentType fallbackType,
  }) {
    if (rawData is! Map<String, dynamic>) {
      return const FailureResult<EmbedFeedResponse>(
        ValidationFailure(
          message: 'Invalid API response: expected JSON object.',
          code: 'invalid_api_response',
        ),
      );
    }

    final status = (rawData['status'] as num?)?.toInt();
    if (status == null) {
      return const FailureResult<EmbedFeedResponse>(
        ValidationFailure(
          message: 'Invalid API response: missing status code.',
          code: 'invalid_api_response',
        ),
      );
    }

    if (status != 200) {
      return FailureResult<EmbedFeedResponse>(
        ValidationFailure(
          message: 'Provider API returned non-OK status: $status.',
          code: 'invalid_api_response',
        ),
      );
    }

    final rawType = rawData['type']?.toString().trim().toLowerCase();
    final contentType = switch (rawType) {
      'movie' || 'movies' => EmbedContentType.movie,
      'tv' || 'series' || 'episode' || 'episodes' => EmbedContentType.tv,
      _ => fallbackType,
    };

    final rawResult = rawData['result'];
    if (rawResult is! List) {
      return const FailureResult<EmbedFeedResponse>(
        ValidationFailure(
          message: 'Invalid API response: missing result array.',
          code: 'invalid_api_response',
        ),
      );
    }

    final seenKeys = <String>{};
    final entries = <EmbedFeedEntry>[];

    for (final item in rawResult) {
      if (item is! Map<String, dynamic>) continue;

      // Strictly use tmdb_id only; ignore any IMDb fields if present.
      final tmdbId = item['tmdb_id']?.toString().trim() ?? '';
      if (!_positiveDigits.hasMatch(tmdbId)) continue;

      final qualityRaw = item['quality']?.toString().trim();
      final quality = (qualityRaw != null && qualityRaw.isNotEmpty)
          ? qualityRaw
          : null;

      final season = (item['season'] as num?)?.toInt();
      final episode = (item['episode'] as num?)?.toInt();

      final entry = EmbedFeedEntry(
        tmdbId: tmdbId,
        contentType: contentType,
        quality: quality,
        season: (season != null && season > 0) ? season : null,
        episode: (episode != null && episode > 0) ? episode : null,
      );

      if (seenKeys.add(entry.dedupeKey)) {
        entries.add(entry);
      }
    }

    return Success<EmbedFeedResponse>(
      EmbedFeedResponse(
        status: status,
        contentType: contentType,
        entries: entries,
      ),
    );
  }
}
