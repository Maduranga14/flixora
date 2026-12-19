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

  final title =
      (titleMap['english'] ?? titleMap['romaji'] ?? titleMap['native'])
          ?.toString()
          .trim();
  if (title == null || title.isEmpty) return null;

  final cover = json['coverImage'];
  String? posterUrl;
  if (cover is Map<String, dynamic>) {
    posterUrl = (cover['extraLarge'] ?? cover['large'])?.toString();
  }

  final rawDesc = json['description']?.toString();
  final overview = (rawDesc != null && rawDesc.isNotEmpty)
      ? _stripBasicHtml(rawDesc)
      : null;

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
      final nodeTitle =
          (nodeTitleMap['english'] ??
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

  final rawNative = (titleMap['native'] ?? titleMap['romaji'])
      ?.toString()
      .trim();
  final originalTitle =
      (rawNative != null && rawNative.isNotEmpty && rawNative != title)
      ? rawNative
      : null;

  final studios = <String>[];
  final studiosContainer = json['studios'];
  if (studiosContainer is Map<String, dynamic> &&
      studiosContainer['nodes'] is List) {
    for (final node
        in (studiosContainer['nodes'] as List)
            .whereType<Map<String, dynamic>>()) {
      final name = node['name']?.toString().trim();
      if (name != null && name.isNotEmpty) studios.add(name);
    }
  }

  final cast = <CastMember>[];
  final charactersContainer = json['characters'];
  if (charactersContainer is Map<String, dynamic> &&
      charactersContainer['edges'] is List) {
    for (final edge
        in (charactersContainer['edges'] as List)
            .whereType<Map<String, dynamic>>()) {
      final charNode = edge['node'];
      final charName =
          (charNode is Map<String, dynamic> &&
              charNode['name'] is Map<String, dynamic>)
          ? charNode['name']['full']?.toString().trim()
          : null;
      final charImg =
          (charNode is Map<String, dynamic> &&
              charNode['image'] is Map<String, dynamic>)
          ? charNode['image']['large']?.toString()
          : null;

      final vas = edge['voiceActors'];
      final firstVa = (vas is List && vas.isNotEmpty && vas.first is Map)
          ? vas.first as Map<String, dynamic>
          : null;
      final vaName = (firstVa != null && firstVa['name'] is Map)
          ? firstVa['name']['full']?.toString().trim()
          : null;
      final vaImg = (firstVa != null && firstVa['image'] is Map)
          ? firstVa['image']['large']?.toString()
          : null;

      final displayName = (vaName != null && vaName.isNotEmpty)
          ? vaName
          : charName;
      if (displayName == null || displayName.isEmpty) continue;

      cast.add(
        CastMember(
          name: displayName,
          character: (vaName != null && vaName.isNotEmpty) ? charName : null,
          profileUrl: vaImg ?? charImg,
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
    originalTitle: originalTitle,
    studios: studios,
    cast: cast,
  );
}
