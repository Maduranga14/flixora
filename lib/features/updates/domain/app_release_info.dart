import 'semantic_version.dart';

/// Metadata for a single downloadable asset attached to a GitHub Release.
class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.contentType,
    this.apiDigestSha256,
  });

  final String name;
  final Uri downloadUrl;
  final int sizeBytes;
  final String? contentType;

  /// Optional 64-char hex SHA-256 digest from GitHub's `asset.digest` field.
  final String? apiDigestSha256;
}

/// Normalized representation of a GitHub Release.
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.releaseNotes,
    required this.isDraft,
    required this.isPrerelease,
    required this.assets,
    this.publishedAt,
    this.htmlUrl,
  });

  final String tagName;
  final SemanticVersion version;
  final String name;
  final String releaseNotes;
  final bool isDraft;
  final bool isPrerelease;
  final List<ReleaseAssetInfo> assets;
  final DateTime? publishedAt;
  final Uri? htmlUrl;

  /// Only published, non-draft, non-prerelease versions are eligible for
  /// standard in-app updates.
  bool get isEligibleStable =>
      !isDraft && !isPrerelease && !version.isPreRelease;
}
