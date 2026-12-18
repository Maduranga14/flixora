import '../../domain/media_item.dart';

const String _tmdbImageBase = 'https://image.tmdb.org/t/p';

String? tmdbPosterUrl(String? path) =>
    (path == null || path.isEmpty) ? null : '$_tmdbImageBase/w500$path';

String? tmdbBackdropUrl(String? path) =>
    (path == null || path.isEmpty) ? null : '$_tmdbImageBase/w1280$path';

const Map<int, String> _tmdbGenreNames = <int, String>{
  28: 'Action',
  12: 'Adventure',
  16: 'Animation',
  35: 'Comedy',
  80: 'Crime',
  99: 'Documentary',
  18: 'Drama',
  10751: 'Family',
  14: 'Fantasy',
  36: 'History',
  27: 'Horror',
  10402: 'Music',
  9648: 'Mystery',
  10749: 'Romance',
  878: 'Sci-Fi',
  10770: 'TV Movie',
  53: 'Thriller',
  10752: 'War',
  37: 'Western',
  10759: 'Action & Adventure',
  10762: 'Kids',
  10763: 'News',
  10764: 'Reality',
  10765: 'Sci-Fi & Fantasy',
  10766: 'Soap',
  10767: 'Talk',
  10768: 'War & Politics',
};

int? _parseYear(String? date) {
  if (date == null || date.length < 4) return null;
  return int.tryParse(date.substring(0, 4));
}

List<String> _parseGenres(Map<String, dynamic> json) {
  final rawGenres = json['genres'];
  if (rawGenres is List) {
    return rawGenres
        .whereType<Map<String, dynamic>>()
        .map((g) => g['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();
  }
  final rawIds = json['genre_ids'];
  if (rawIds is List) {
    return rawIds
        .whereType<int>()
        .map((id) => _tmdbGenreNames[id])
        .whereType<String>()
        .toList();
  }
  return const <String>[];
}

/// Maps a TMDB list or detail JSON object into a domain [MediaItem].
MediaItem? tmdbJsonToMediaItem(
  Map<String, dynamic> json, {
  MediaType? forcedType,
}) {
  final rawMediaType = json['media_type']?.toString();
  final MediaType? mediaType;
  if (forcedType != null) {
    mediaType = forcedType;
  } else if (rawMediaType == 'movie') {
    mediaType = MediaType.movie;
  } else if (rawMediaType == 'tv') {
    mediaType = MediaType.tv;
  } else if (json.containsKey('title')) {
    mediaType = MediaType.movie;
  } else if (json.containsKey('name')) {
    mediaType = MediaType.tv;
  } else {
    mediaType = null;
  }

  if (mediaType == null || rawMediaType == 'person') {
    return null;
  }

  final id = json['id']?.toString();
  final title = (json['title'] ?? json['name'])?.toString().trim();
  if (id == null || id.isEmpty || title == null || title.isEmpty) {
    return null;
  }

  final releaseDate =
      (json['release_date'] ?? json['first_air_date'])?.toString();
  final voteAverage = (json['vote_average'] as num?)?.toDouble();

  int? runtimeMinutes = (json['runtime'] as num?)?.toInt();
  if (runtimeMinutes == null && json['episode_run_time'] is List) {
    final list = (json['episode_run_time'] as List).whereType<num>().toList();
    if (list.isNotEmpty) {
      runtimeMinutes = list.first.toInt();
    }
  }

  final seasons = <SeasonSummary>[];
  if (json['seasons'] is List) {
    for (final s in (json['seasons'] as List).whereType<Map<String, dynamic>>()) {
      final num? sNum = s['season_number'] as num?;
      final name = s['name']?.toString();
      if (sNum == null || name == null) continue;
      seasons.add(
        SeasonSummary(
          seasonNumber: sNum.toInt(),
          name: name,
          episodeCount: (s['episode_count'] as num?)?.toInt(),
          airDate: s['air_date']?.toString(),
          posterUrl: tmdbPosterUrl(s['poster_path']?.toString()),
          overview: s['overview']?.toString(),
        ),
      );
    }
  }

  return MediaItem(
    externalId: id,
    provider: MetadataProviderId.tmdb,
    mediaType: mediaType,
    title: title,
    overview: json['overview']?.toString(),
    posterUrl: tmdbPosterUrl(json['poster_path']?.toString()),
    backdropUrl: tmdbBackdropUrl(json['backdrop_path']?.toString()),
    releaseDate: (releaseDate != null && releaseDate.isNotEmpty) ? releaseDate : null,
    releaseYear: _parseYear(releaseDate),
    rating: (voteAverage != null && voteAverage > 0) ? voteAverage : null,
    genres: _parseGenres(json),
    runtimeMinutes: runtimeMinutes,
    episodeCount: (json['number_of_episodes'] as num?)?.toInt(),
    seasonCount: (json['number_of_seasons'] as num?)?.toInt(),
    status: json['status']?.toString(),
    seasons: seasons,
  );
}

List<EpisodeSummary> tmdbSeasonJsonToEpisodes(
  Map<String, dynamic> json, {
  required int seasonNumber,
}) {
  final rawEpisodes = json['episodes'];
  if (rawEpisodes is! List) return const <EpisodeSummary>[];

  final episodes = <EpisodeSummary>[];
  for (final ep in rawEpisodes.whereType<Map<String, dynamic>>()) {
    final epNum = (ep['episode_number'] as num?)?.toInt();
    final name = ep['name']?.toString();
    if (epNum == null || name == null) continue;
    final vote = (ep['vote_average'] as num?)?.toDouble();
    episodes.add(
      EpisodeSummary(
        episodeNumber: epNum,
        seasonNumber: (ep['season_number'] as num?)?.toInt() ?? seasonNumber,
        name: name,
        overview: ep['overview']?.toString(),
        airDate: ep['air_date']?.toString(),
        runtimeMinutes: (ep['runtime'] as num?)?.toInt(),
        stillUrl: tmdbPosterUrl(ep['still_path']?.toString()),
        rating: (vote != null && vote > 0) ? vote : null,
      ),
    );
  }
  return episodes;
}
