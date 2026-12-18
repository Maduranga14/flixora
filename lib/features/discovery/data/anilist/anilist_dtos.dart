import '../../domain/media_item.dart';

String _stripBasicHtml(String raw) {
  return raw
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .trim();
}

String? _formatSeasonLabel(String? season, int? year) {
  if (season == null && year == null) return null;
  if (season != null && year != null) {
    final niceSeason =
        season[0].toUpperCase() + season.substring(1).toLowerCase();
    return '$niceSeason $year';
  }
  return year?.toString() ?? season;
}

/// Maps an AniList GraphQL `Media` JSON object into a domain [MediaItem].
MediaItem? anilistJsonToMediaItem(Map<String, dynamic> json) {
  final id = json['id']?.toString();
  final titleMap = json['title'];
  if (id == null || id.isEmpty || titleMap is! Map<String, dynamic>) {
    return null;
  }

  final title = (titleMap['english'] ?? titleMap['romaji'] ?? titleMap['native'])
      ?.toString()
      .trim();
  if (title == null || title.isEmpty) return null;

  final cover = json['coverImage'];
  String? posterUrl;
  if (cover is Map<String, dynamic>) {
    posterUrl = (cover['extraLarge'] ?? cover['large'])?.toString();
  }

  final rawDesc = json['description']?.toString();
  final overview =
      (rawDesc != null && rawDesc.isNotEmpty) ? _stripBasicHtml(rawDesc) : null;

  final avgScore = (json['averageScore'] as num?)?.toDouble();
  final rating = (avgScore != null && avgScore > 0) ? avgScore / 10.0 : null;

  final genres = (json['genres'] is List)
      ? (json['genres'] as List).map((e) => e.toString()).toList()
      : const <String>[];

  final seasonYear = (json['seasonYear'] as num?)?.toInt();
  final season = json['season']?.toString();

  final relations = <MediaRelation>[];
  final relContainer = json['relations'];
  if (relContainer is Map<String, dynamic> && relContainer['edges'] is List) {
    for (final edge
        in (relContainer['edges'] as List).whereType<Map<String, dynamic>>()) {
      final relType = edge['relationType']?.toString();
      final node = edge['node'];
      if (relType == null || node is! Map<String, dynamic>) continue;
      if (node['type']?.toString() != 'ANIME') continue;

      final nodeId = node['id']?.toString();
      final nodeTitleMap = node['title'];
      if (nodeId == null || nodeTitleMap is! Map<String, dynamic>) continue;
      final nodeTitle = (nodeTitleMap['english'] ??
              nodeTitleMap['romaji'] ??
              nodeTitleMap['native'])
          ?.toString()
          .trim();
      if (nodeTitle == null || nodeTitle.isEmpty) continue;

      final nodeCover = node['coverImage'];
      final nodePoster = nodeCover is Map<String, dynamic>
          ? nodeCover['large']?.toString()
          : null;

      relations.add(
        MediaRelation(
          relationType: relType.replaceAll('_', ' '),
          externalId: nodeId,
          provider: MetadataProviderId.anilist,
          mediaType: MediaType.anime,
          title: nodeTitle,
          format: node['format']?.toString(),
          posterUrl: nodePoster,
        ),
      );
    }
  }

  return MediaItem(
    externalId: id,
    provider: MetadataProviderId.anilist,
    mediaType: MediaType.anime,
    title: title,
    overview: overview,
    posterUrl: posterUrl,
    backdropUrl: json['bannerImage']?.toString(),
    releaseYear: seasonYear,
    seasonLabel: _formatSeasonLabel(season, seasonYear),
    rating: rating,
    genres: genres,
    runtimeMinutes: (json['duration'] as num?)?.toInt(),
    episodeCount: (json['episodes'] as num?)?.toInt(),
    status: json['status']?.toString(),
    format: json['format']?.toString(),
    relations: relations,
  );
}
