/// Transport/format type for a playable media source.
enum SourceType {
  directHttp,
  hls,
  torrentDeferred,
  embeddedDeferred,
}

/// Content classification for a playable source.
enum SourceContentKind {
  fullMovie('Full Movie'),
  trailer('Trailer'),
  teaser('Teaser'),
  clip('Clip'),
  promotional('Promotional'),
  unknown('Unverified');

  const SourceContentKind(this.displayLabel);
  final String displayLabel;

  bool get isShortForm =>
      this == trailer || this == teaser || this == clip || this == promotional;
}

/// Subtitle/caption track associated with a [PlayableSource].
class SubtitleTrack {
  const SubtitleTrack({
    required this.uri,
    required this.label,
    this.language,
  });

  final Uri uri;
  final String label;
  final String? language;
}

/// Rights and license metadata for a [PlayableSource].
class SourceLicenseInfo {
  const SourceLicenseInfo({
    required this.name,
    this.url,
    required this.isAuthorized,
    this.attributionRequired = false,
    this.attributionText,
  });

  final String name;
  final String? url;
  final bool isAuthorized;
  final bool attributionRequired;
  final String? attributionText;
}

/// Normalized playable stream descriptor produced by a [SourceProvider].
class PlayableSource {
  const PlayableSource({
    required this.id,
    required this.providerName,
    required this.type,
    required this.uri,
    required this.license,
    this.contentKind = SourceContentKind.unknown,
    this.classificationReason,
    this.duration,
    this.label,
    this.qualityHeight,
    this.language,
    this.subtitles = const <SubtitleTrack>[],
    this.headers = const <String, String>{},
    this.expiresAt,
    this.reliabilityScore = 0.5,
    this.isAvailable = true,
  });

  final String id;
  final String providerName;
  final SourceType type;
  final Uri uri;
  final SourceLicenseInfo license;
  final SourceContentKind contentKind;
  final String? classificationReason;
  final Duration? duration;
  final String? label;
  final int? qualityHeight;
  final String? language;
  final List<SubtitleTrack> subtitles;
  final Map<String, String> headers;
  final DateTime? expiresAt;
  final double reliabilityScore;
  final bool isAvailable;

  bool get isExpired =>
      expiresAt != null && DateTime.now().toUtc().isAfter(expiresAt!);

  bool get isPlayableAndAuthorized =>
      isAvailable &&
      !isExpired &&
      license.isAuthorized &&
      (type == SourceType.directHttp || type == SourceType.hls);

  /// Whether this source is an authorized HTTPS deferred embed candidate.
  ///
  /// Kept strictly separate from [isPlayableAndAuthorized] so MediaKit and
  /// [DefaultPlaybackCoordinator] never treat HTML embeds as direct streams.
  bool get isAuthorizedEmbed =>
      isAvailable &&
      !isExpired &&
      license.isAuthorized &&
      type == SourceType.embeddedDeferred &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}
