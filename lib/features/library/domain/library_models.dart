import '../../discovery/domain/media_item.dart';

const String kGuestAccountId = 'guest';

enum WatchlistStatus { planned, watching, completed, dropped }

class WatchlistItem {
  const WatchlistItem({
    required this.id,
    this.accountId = kGuestAccountId,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.posterUrl,
    this.status = WatchlistStatus.planned,
    required this.updatedAt,
    this.deletedAt,
  });

  /// Deterministic composite identifier across metadata providers.
  static String buildId({
    required MetadataProviderId provider,
    required MediaType mediaType,
    required String externalId,
  }) =>
      '${provider.name}:${mediaType.name}:$externalId';

  final String id;
  final String accountId;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? posterUrl;
  final WatchlistStatus status;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class WatchHistoryItem {
  const WatchHistoryItem({
    required this.id,
    this.accountId = kGuestAccountId,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.seasonNumber,
    this.episodeNumber,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.completed,
    this.progressEpoch = 0,
    required this.updatedAt,
    this.deletedAt,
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
  final String accountId;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final int? seasonNumber;
  final int? episodeNumber;
  final int positionSeconds;
  final int durationSeconds;
  final bool completed;
  final int progressEpoch;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class FavouriteItem {
  const FavouriteItem({
    required this.id,
    this.accountId = kGuestAccountId,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.posterUrl,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  static String buildId({
    required MetadataProviderId provider,
    required MediaType mediaType,
    required String externalId,
  }) =>
      '${provider.name}:${mediaType.name}:$externalId';

  final String id;
  final String accountId;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? posterUrl;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class WatchHistoryEvent {
  const WatchHistoryEvent({
    required this.id,
    this.accountId = kGuestAccountId,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    this.seasonNumber,
    this.episodeNumber,
    required this.watchedAt,
    required this.durationWatchedSeconds,
  });

  final String id;
  final String accountId;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final int? seasonNumber;
  final int? episodeNumber;
  final DateTime watchedAt;
  final int durationWatchedSeconds;
}
