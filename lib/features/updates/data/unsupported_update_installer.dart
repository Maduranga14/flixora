import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../domain/app_update_installer.dart';
import '../domain/update_state.dart';

/// Safe no-op installer for unsupported platforms.
class UnsupportedUpdateInstaller implements AppUpdateInstaller {
  const UnsupportedUpdateInstaller();

  @override
  Future<bool> canInstallUpdates() async => false;

  @override
  Future<Result<bool>> openInstallPermissionSettings() async {
    return const FailureResult(
      ValidationFailure(
        message: 'In-app installation is not supported on this platform.',
        code: 'unsupported_platform',
      ),
    );
  }

  @override
  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  ) async {
    return const FailureResult(
      ValidationFailure(
        message: 'In-app installation is not supported on this platform.',
        code: 'unsupported_platform',
      ),
    );
  }
}
