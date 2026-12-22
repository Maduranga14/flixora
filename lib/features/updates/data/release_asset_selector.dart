import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/platform/platform_info.dart';
import '../domain/app_release_info.dart';

/// Validates that release asset and redirect URLs point strictly to approved
/// HTTPS GitHub release hosts.
class ApprovedReleaseUrlValidator {
  const ApprovedReleaseUrlValidator._();

  static const Set<String> approvedHosts = <String>{
    'github.com',
    'api.github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'github-releases.githubusercontent.com',
  };

  static bool isApprovedDownloadUrl(Uri? uri) {
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    return approvedHosts.contains(host);
  }
}

/// Selects the expected platform installer and checksum assets from a release.
class ReleaseAssetSelector {
  const ReleaseAssetSelector();

  static const String checksumAssetName = 'SHA256SUMS.txt';

  static String? expectedAssetNameForPlatform({
    required String tagName,
    required AppPlatform platform,
  }) {
    final trimmedTag = tagName.trim();
    if (trimmedTag.isEmpty) return null;
    switch (platform) {
      case AppPlatform.android:
        return 'flixora-$trimmedTag-android-arm64.apk';
      case AppPlatform.windows:
        return 'flixora-$trimmedTag-windows-x64-setup.exe';
      case AppPlatform.unsupported:
        return null;
    }
  }

  Result<({ReleaseAssetInfo platformAsset, ReleaseAssetInfo checksumAsset})>
      select({
    required AppReleaseInfo release,
    required AppPlatform platform,
  }) {
    final expectedName = expectedAssetNameForPlatform(
      tagName: release.tagName,
      platform: platform,
    );
    if (expectedName == null) {
      return const FailureResult(
        ValidationFailure(
          message: 'In-app updates are not supported on this platform.',
          code: 'unsupported_platform',
        ),
      );
    }

    ReleaseAssetInfo? platformAsset;
    ReleaseAssetInfo? checksumAsset;

    for (final asset in release.assets) {
      if (asset.name == expectedName) {
        platformAsset = asset;
      } else if (asset.name == checksumAssetName) {
        checksumAsset = asset;
      }
    }

    if (platformAsset == null) {
      return FailureResult(
        NotFoundFailure(
          message:
              'Release ${release.tagName} does not contain the expected installer ($expectedName).',
          code: 'missing_platform_asset',
        ),
      );
    }

    if (checksumAsset == null) {
      return FailureResult(
        NotFoundFailure(
          message:
              'Release ${release.tagName} is missing $checksumAssetName for verification.',
          code: 'missing_checksum_asset',
        ),
      );
    }

    if (!ApprovedReleaseUrlValidator.isApprovedDownloadUrl(
          platformAsset.downloadUrl,
        ) ||
        !ApprovedReleaseUrlValidator.isApprovedDownloadUrl(
          checksumAsset.downloadUrl,
        )) {
      return const FailureResult(
        ValidationFailure(
          message: 'Release asset URL failed host security validation.',
          code: 'unapproved_asset_url',
        ),
      );
    }

    return Success((
      platformAsset: platformAsset,
      checksumAsset: checksumAsset,
    ));
  }
}

/// Parses GNU `sha256sum` (`SHA256SUMS.txt`) manifests.
class Sha256SumsParser {
  const Sha256SumsParser._();

  static final RegExp _linePattern = RegExp(
    r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$',
  );

  static String? extractExpectedHash({
    required String manifestContent,
    required String targetFileName,
  }) {
    final normalizedTarget = _basename(targetFileName.trim());
    if (normalizedTarget.isEmpty || manifestContent.trim().isEmpty) {
      return null;
    }

    String? matchedHash;
    for (final rawLine in manifestContent.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = _linePattern.firstMatch(line);
      if (match == null) continue;
      final hash = match.group(1)!.toLowerCase();
      final entryFile = _basename(match.group(2)!.trim());
      if (entryFile == normalizedTarget) {
        if (matchedHash != null) {
          // Reject ambiguous manifests with multiple entries for the same file.
          return null;
        }
        matchedHash = hash;
      }
    }
    return matchedHash;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }
}
