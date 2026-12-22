import 'dart:io';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/platform/platform_info.dart';
import '../domain/app_update_installer.dart';
import '../domain/update_state.dart';

typedef WindowsProcessStarter = Future<Process?> Function(
  String executable,
  List<String> arguments, {
  ProcessStartMode mode,
});

/// Windows implementation of [AppUpdateInstaller] that launches only a
/// verified Inno Setup `.exe` installer in detached mode and then requests
/// clean application exit so locked binaries can be updated safely.
class WindowsUpdateInstaller implements AppUpdateInstaller {
  WindowsUpdateInstaller({
    required this.logger,
    WindowsProcessStarter? processStarter,
    void Function()? onExitRequested,
    this.tempDirectoryProvider,
    this.expectedUpdatesDirOverride,
  })  : _processStarter = processStarter ?? _defaultProcessStarter,
        _onExitRequested = onExitRequested ?? _defaultExit;

  final AppLogger logger;
  final WindowsProcessStarter _processStarter;
  final void Function() _onExitRequested;
  final Future<Directory> Function()? tempDirectoryProvider;
  final Directory? expectedUpdatesDirOverride;

  static Future<Process?> _defaultProcessStarter(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode = ProcessStartMode.detached,
  }) {
    return Process.start(executable, arguments, mode: mode);
  }

  static void _defaultExit() => exit(0);

  @override
  Future<bool> canInstallUpdates() async => true;

  @override
  Future<Result<bool>> openInstallPermissionSettings() async =>
      const Success(true);

  @override
  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  ) async {
    // Re-verify canonical cache containment and file SHA-256 immediately
    // before launching the installer executable.
    final validated = await VerifiedArtifactGuard.validate(
      artifact: artifact,
      platform: AppPlatform.windows,
      tempDirectoryProvider: tempDirectoryProvider,
      expectedUpdatesDirOverride: expectedUpdatesDirOverride,
    );
    final File verifiedFile;
    switch (validated) {
      case FailureResult<File>(:final failure):
        return FailureResult(failure);
      case Success<File>(:final value):
        verifiedFile = value;
    }

    try {
      await _processStarter(
        verifiedFile.path,
        const <String>[],
        mode: ProcessStartMode.detached,
      );
      logger.info(
        'WindowsUpdateInstaller',
        'Launched verified installer for ${artifact.release.tagName}; requesting app exit.',
      );
      _onExitRequested();
      return const Success(UpdateInstallLaunched(requiresAppExit: true));
    } catch (e) {
      logger.warning(
        'WindowsUpdateInstaller',
        'Failed to launch Windows installer.',
        e,
      );
      return FailureResult(
        UnexpectedFailure(
          message: 'Unable to launch the Windows update installer.',
          code: 'windows_installer_launch_failed',
          cause: e,
        ),
      );
    }
  }
}
