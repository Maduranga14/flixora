/// Transport/format type for a playable media source.
enum SourceType {
  directHttp,
  hls,
  torrentDeferred,
  embeddedDeferred,
}

/// Normalized playable stream descriptor produced by a [SourceProvider].
class PlayableSource {
  const PlayableSource({
    required this.id,
    required this.providerName,
    required this.type,
    required this.uri,
    this.label,
    this.qualityHeight,
    this.licenseInfo,
    this.headers = const <String, String>{},
  });

  final String id;
  final String providerName;
  final SourceType type;
  final Uri uri;
  final String? label;
  final int? qualityHeight;
  final String? licenseInfo;
  final Map<String, String> headers;
}
