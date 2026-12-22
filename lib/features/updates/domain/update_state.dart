import '../../../core/errors/app_failure.dart';
import 'app_release_info.dart';
import 'semantic_version.dart';

/// Outcome of checking GitHub Releases against the currently installed version.
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

final class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate({
    required this.currentVersion,
    this.latestRelease,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo? latestRelease;
}

final class UpdateAvailable extends UpdateCheckResult {
  const UpdateAvailable({
    required this.currentVersion,
    required this.release,
    required this.platformAsset,
    required this.checksumAsset,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo release;
  final ReleaseAssetInfo platformAsset;
  final ReleaseAssetInfo checksumAsset;
}

/// Progress snapshot emitted while downloading a release artifact.
class UpdateDownloadProgress {
  const UpdateDownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
  });

  final int receivedBytes;
  final int? totalBytes;

  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0);
  }
}

/// Local release artifact that passed SHA-256 verification.
class VerifiedUpdateArtifact {
  const VerifiedUpdateArtifact({
    required this.release,
    required this.asset,
    required this.filePath,
    required this.sha256Hex,
    required this.sizeBytes,
  });

  final AppReleaseInfo release;
  final ReleaseAssetInfo asset;
  final String filePath;
  final String sha256Hex;
  final int sizeBytes;
}

/// Lifecycle states for the in-app update workflow.
sealed class UpdateState {
  const UpdateState();
}

final class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

final class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

final class UpdateUpToDateState extends UpdateState {
  const UpdateUpToDateState({
    required this.currentVersion,
    this.latestRelease,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo? latestRelease;
}

final class UpdateAvailableState extends UpdateState {
  const UpdateAvailableState({
    required this.currentVersion,
    required this.release,
    required this.platformAsset,
    required this.checksumAsset,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo release;
  final ReleaseAssetInfo platformAsset;
  final ReleaseAssetInfo checksumAsset;
}

final class UpdateDownloadingState extends UpdateState {
  const UpdateDownloadingState({
    required this.release,
    required this.asset,
    required this.progress,
  });

  final AppReleaseInfo release;
  final ReleaseAssetInfo asset;
  final UpdateDownloadProgress progress;
}

final class UpdateVerifyingState extends UpdateState {
  const UpdateVerifyingState({
    required this.release,
    required this.asset,
  });

  final AppReleaseInfo release;
  final ReleaseAssetInfo asset;
}

final class UpdateVerifiedState extends UpdateState {
  const UpdateVerifiedState({
    required this.artifact,
  });

  final VerifiedUpdateArtifact artifact;
}

final class UpdateErrorState extends UpdateState {
  const UpdateErrorState({
    required this.failure,
    this.canRetry = true,
  });

  final AppFailure failure;
  final bool canRetry;
}
