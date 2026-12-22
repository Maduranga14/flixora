import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/platform/platform_info.dart';
import '../data/release_asset_selector.dart';
import 'update_state.dart';

/// Outcome of requesting installation of a [VerifiedUpdateArtifact].
sealed class UpdateInstallOutcome {
  const UpdateInstallOutcome();
}

final class UpdateInstallLaunched extends UpdateInstallOutcome {
  const UpdateInstallLaunched({this.requiresAppExit = false});

  /// True on Windows where the running application must close so the
  /// detached Inno Setup installer can replace executable and DLL files.
  final bool requiresAppExit;
}

final class UpdateInstallPermissionRequired extends UpdateInstallOutcome {
  const UpdateInstallPermissionRequired({required this.reason});

  final String reason;
}

final class UpdateInstallCancelled extends UpdateInstallOutcome {
  const UpdateInstallCancelled({required this.reason});

  final String reason;
}

/// Platform-isolated contract for installing a verified update artifact.
abstract interface class AppUpdateInstaller {
  Future<bool> canInstallUpdates();

  Future<Result<bool>> openInstallPermissionSettings();

  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  );
}

/// Enforces that only an intact, SHA-256-verified artifact residing inside the
/// canonical update cache directory can be handed to an OS installer.
class VerifiedArtifactGuard {
  const VerifiedArtifactGuard._();

  static final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');

  static Future<Result<File>> validate({
    required VerifiedUpdateArtifact artifact,
    required AppPlatform platform,
    Future<Directory> Function()? tempDirectoryProvider,
    Directory? expectedUpdatesDirOverride,
  }) async {
    if (platform == AppPlatform.unsupported) {
      return const FailureResult(
        ValidationFailure(
          message: 'In-app installation is not supported on this platform.',
          code: 'unsupported_platform',
        ),
      );
    }

    final expectedHex = artifact.sha256Hex.trim().toLowerCase();
    if (!_sha256HexPattern.hasMatch(expectedHex)) {
      return const FailureResult(
        ValidationFailure(
          message: 'Update artifact has not passed SHA-256 verification.',
          code: 'unverified_artifact',
        ),
      );
    }

    final expectedAssetName = ReleaseAssetSelector.expectedAssetNameForPlatform(
      tagName: artifact.release.tagName,
      platform: platform,
    );
    if (expectedAssetName == null ||
        artifact.asset.name != expectedAssetName) {
      return const FailureResult(
        ValidationFailure(
          message: 'Update artifact does not match the expected platform installer.',
          code: 'invalid_platform_asset',
        ),
      );
    }

    final expectedExt = platform == AppPlatform.android ? '.apk' : '.exe';
    final rawPath = artifact.filePath.trim();
    if (rawPath.isEmpty ||
        !rawPath.toLowerCase().endsWith(expectedExt) ||
        p.basename(rawPath) != expectedAssetName) {
      return const FailureResult(
        ValidationFailure(
          message: 'Update artifact file path or extension is invalid.',
          code: 'invalid_artifact_path',
        ),
      );
    }

    final Directory expectedDir;
    try {
      expectedDir = expectedUpdatesDirOverride ??
          Directory(
            p.join(
              (await (tempDirectoryProvider ?? getTemporaryDirectory)()).path,
              'flixora_updates',
            ),
          );
      if (!await expectedDir.exists()) {
        return const FailureResult(
          NotFoundFailure(
            message: 'Verified update cache directory does not exist.',
            code: 'missing_updates_cache',
          ),
        );
      }
    } catch (e) {
      return FailureResult(
        UnexpectedFailure(
          message: 'Unable to resolve verified update cache directory.',
          code: 'updates_cache_error',
          cause: e,
        ),
      );
    }

    final String canonicalUpdatesDir;
    try {
      canonicalUpdatesDir = await expectedDir.resolveSymbolicLinks();
    } catch (e) {
      return FailureResult(
        ValidationFailure(
          message: 'Unable to canonicalize update cache directory.',
          code: 'untrusted_artifact_location',
          cause: e,
        ),
      );
    }

    final entityType = await FileSystemEntity.type(
      rawPath,
      followLinks: false,
    );
    if (entityType == FileSystemEntityType.notFound) {
      return const FailureResult(
        NotFoundFailure(
          message: 'Verified update file could not be found on disk.',
          code: 'missing_artifact_file',
        ),
      );
    }
    if (entityType == FileSystemEntityType.link) {
      return const FailureResult(
        ValidationFailure(
          message: 'Symbolic links are not permitted as update installers.',
          code: 'untrusted_artifact_location',
        ),
      );
    }

    final candidateFile = File(rawPath);
    final String canonicalFilePath;
    try {
      canonicalFilePath = await candidateFile.resolveSymbolicLinks();
    } catch (e) {
      return FailureResult(
        NotFoundFailure(
          message: 'Verified update file could not be resolved on disk.',
          code: 'missing_artifact_file',
          cause: e,
        ),
      );
    }

    if (!p.isWithin(canonicalUpdatesDir, canonicalFilePath) ||
        !p.equals(p.dirname(canonicalFilePath), canonicalUpdatesDir)) {
      return const FailureResult(
        ValidationFailure(
          message: 'Update artifact must reside inside the verified update cache.',
          code: 'untrusted_artifact_location',
        ),
      );
    }

    final verifiedFile = File(canonicalFilePath);
    if (!await verifiedFile.exists() ||
        !await FileSystemEntity.isFile(canonicalFilePath)) {
      return const FailureResult(
        NotFoundFailure(
          message: 'Verified update file could not be found on disk.',
          code: 'missing_artifact_file',
        ),
      );
    }

    try {
      final digest = await sha256.bind(verifiedFile.openRead()).first;
      final actualHex = digest.toString().toLowerCase();
      if (actualHex != expectedHex) {
        return const FailureResult(
          ValidationFailure(
            message:
                'Installer file failed final SHA-256 verification before installation.',
            code: 'artifact_checksum_mismatch',
          ),
        );
      }
    } catch (e) {
      return FailureResult(
        ValidationFailure(
          message: 'Unable to read installer file for SHA-256 verification.',
          code: 'unreadable_artifact',
          cause: e,
        ),
      );
    }

    return Success(verifiedFile);
  }
}
