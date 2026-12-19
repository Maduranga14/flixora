/// Supported media categories in Flixora.
enum MediaType { movie, tv, anime }

/// Metadata provider identifiers (kept separate from playable source providers).
enum MetadataProviderId { tmdb, anilist }

/// Summary of a TV season returned in show details.
class SeasonSummary {
  const SeasonSummary({
    required this.seasonNumber,
    required this.name,
    this.episodeCount,
    this.airDate,
    this.posterUrl,
    this.overview,
  });

  final int seasonNumber;
  final String name;
  final int? episodeCount;
  final String? airDate;
  final String? posterUrl;
  final String? overview;
}

/// Summary of a TV episode returned for a specific season.
class EpisodeSummary {
  const EpisodeSummary({
    required this.episodeNumber,
    required this.seasonNumber,
    required this.name,
    this.overview,
    this.airDate,
    this.runtimeMinutes,
    this.stillUrl,
    this.rating,
  });

  final int episodeNumber;
  final int seasonNumber;
  final String name;
  final String? overview;
  final String? airDate;
  final int? runtimeMinutes;
  final String? stillUrl;
  final double? rating;
}

/// Related media entry (e.g. AniList prequel/sequel/side story).
class MediaRelation {
  const MediaRelation({
    required this.relationType,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.format,
    this.posterUrl,
  });

  final String relationType;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? format;
  final String? posterUrl;
}

/// Cast member summary from provider credits.
class CastMember {
  const CastMember({required this.name, this.character, this.profileUrl});

  final String name;
  final String? character;
  final String? profileUrl;
}

/// Canonical metadata model returned by discovery repositories.
///
/// Preserves [externalId] and [provider] without assuming IDs are
/// interchangeable across TMDB and AniList.
class MediaItem {
  const MediaItem({
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.overview,
    this.posterUrl,
    this.backdropUrl,
    this.releaseYear,
    this.releaseDate,
    this.rating,
    this.genres = const <String>[],
    this.runtimeMinutes,
    this.episodeCount,
    this.seasonCount,
    this.status,
    this.format,
    this.seasonLabel,
    this.seasons = const <SeasonSummary>[],
    this.relations = const <MediaRelation>[],
    this.originalTitle,
    this.voteCount,
    this.certification,
    this.lastAirDate,
    this.productionCompanies = const <String>[],
    this.studios = const <String>[],
    this.cast = const <CastMember>[],
    this.recommendations = const <MediaItem>[],
    this.similar = const <MediaItem>[],
  });

  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? overview;
  final String? posterUrl;
  final String? backdropUrl;
  final int? releaseYear;
  final String? releaseDate;
  final double? rating;
  final List<String> genres;
  final int? runtimeMinutes;
  final int? episodeCount;
  final int? seasonCount;
  final String? status;
  final String? format;
  final String? seasonLabel;
  final List<SeasonSummary> seasons;
  final List<MediaRelation> relations;
  final String? originalTitle;
  final int? voteCount;
  final String? certification;
  final String? lastAirDate;
  final List<String> productionCompanies;
  final List<String> studios;
  final List<CastMember> cast;
  final List<MediaItem> recommendations;
  final List<MediaItem> similar;

  /// Stable composite key used for local caching and library references.
  String get compositeId => '${provider.name}:${mediaType.name}:$externalId';
}

/// Paginated list of [MediaItem]s returned by discovery endpoints.
class PagedMediaResult {
  const PagedMediaResult({
    required this.items,
    required this.page,
    required this.hasNextPage,
    this.fromCache = false,
  });

  final List<MediaItem> items;
  final int page;
  final bool hasNextPage;
  final bool fromCache;
}
