import 'dart:io';

import 'package:flutter/services.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/platform/platform_info.dart';
import '../domain/app_update_installer.dart';
import '../domain/update_state.dart';

/// Android implementation of [AppUpdateInstaller] backed by the native
/// `dev.flixora.flixora/updater` MethodChannel and Android FileProvider.
class AndroidUpdateInstaller implements AppUpdateInstaller {
  AndroidUpdateInstaller({
    required this.logger,
    MethodChannel? channel,
    this.tempDirectoryProvider,
    this.expectedUpdatesDirOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'dev.flixora.flixora/updater';

  final AppLogger logger;
  final MethodChannel _channel;
  final Future<Directory> Function()? tempDirectoryProvider;
  final Directory? expectedUpdatesDirOverride;

  @override
  Future<bool> canInstallUpdates() async {
    try {
      final allowed = await _channel.invokeMethod<bool>(
        'canRequestPackageInstalls',
      );
      return allowed ?? false;
    } on PlatformException catch (e) {
      logger.warning(
        'AndroidUpdateInstaller',
        'Permission check failed: ${e.code}',
      );
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<Result<bool>> openInstallPermissionSettings() async {
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openUnknownAppSourcesSettings',
      );
      return Success(opened ?? false);
    } on PlatformException catch (e) {
      return FailureResult(
        UnexpectedFailure(
          message: e.message ?? 'Unable to open unknown-app install settings.',
          code: e.code.toLowerCase(),
          cause: e,
        ),
      );
    } on MissingPluginException catch (e) {
      return FailureResult(
        UnexpectedFailure(
          message: 'Android updater channel is not registered.',
          code: 'updater_channel_missing',
          cause: e,
        ),
      );
    }
  }

  @override
  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  ) async {
    try {
      final abiSupported =
          await _channel.invokeMethod<bool>('isArm64Supported') ?? false;
      if (!abiSupported) {
        return const FailureResult(
          ValidationFailure(
            message: 'This device does not support the ARM64 (arm64-v8a) update.',
            code: 'unsupported_abi',
          ),
        );
      }

      final hasPermission = await canInstallUpdates();
      if (!hasPermission) {
        return const Success(
          UpdateInstallPermissionRequired(
            reason:
                'Allow Flixora to install unknown apps in Android settings to continue.',
          ),
        );
      }

      // Perform final canonical path + file-content SHA-256 verification
      // immediately before handing the path to the native installer.
      final validated = await VerifiedArtifactGuard.validate(
        artifact: artifact,
        platform: AppPlatform.android,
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

      final launched = await _channel.invokeMethod<bool>(
        'installApk',
        <String, Object?>{'filePath': verifiedFile.path},
      );
      if (launched == true) {
        return const Success(UpdateInstallLaunched(requiresAppExit: false));
      }
      return const Success(
        UpdateInstallCancelled(reason: 'Package installer did not launch.'),
      );
    } on PlatformException catch (e) {
      if (e.code == 'INSTALL_PERMISSION_REQUIRED') {
        return const Success(
          UpdateInstallPermissionRequired(
            reason:
                'Allow Flixora to install unknown apps in Android settings to continue.',
          ),
        );
      }
      if (e.code == 'CANCELLED') {
        return Success(
          UpdateInstallCancelled(
            reason: e.message ?? 'Installation was cancelled.',
          ),
        );
      }
      return FailureResult(
        UnexpectedFailure(
          message: e.message ?? 'Failed to launch Android package installer.',
          code: e.code.toLowerCase(),
          cause: e,
        ),
      );
    } on MissingPluginException catch (e) {
      return FailureResult(
        UnexpectedFailure(
          message: 'Android updater channel is not registered.',
          code: 'updater_channel_missing',
          cause: e,
        ),
      );
    }
  }
}
