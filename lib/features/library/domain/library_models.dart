import '../../discovery/domain/media_item.dart';

enum WatchlistStatus { planned, watching, completed, dropped }

class WatchlistItem {
  const WatchlistItem({
    required this.id,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.posterUrl,
    this.status = WatchlistStatus.planned,
    required this.updatedAt,
  });

  /// Deterministic composite identifier across metadata providers.
  static String buildId({
    required MetadataProviderId provider,
    required MediaType mediaType,
    required String externalId,
  }) =>
      '${provider.name}:${mediaType.name}:$externalId';

  final String id;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? posterUrl;
  final WatchlistStatus status;
  final DateTime updatedAt;
}

class WatchHistoryItem {
  const WatchHistoryItem({
    required this.id,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.seasonNumber,
    this.episodeNumber,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.completed,
    required this.updatedAt,
  });

  /// Deterministic composite identifier for movies and episodic content.
  static String buildId({
    required MetadataProviderId provider,
    required MediaType mediaType,
    required String externalId,
    int? seasonNumber,
    int? episodeNumber,
  }) {
    final base = '${provider.name}:${mediaType.name}:$externalId';
    if (seasonNumber == null && episodeNumber == null) return base;
    return '$base:s${seasonNumber ?? 0}:e${episodeNumber ?? 0}';
  }

  final String id;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final int? seasonNumber;
  final int? episodeNumber;
  final int positionSeconds;
  final int durationSeconds;
  final bool completed;
  final DateTime updatedAt;
}
