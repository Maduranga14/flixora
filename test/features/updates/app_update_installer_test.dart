import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/platform/platform_info.dart';
import 'package:flixora/features/updates/data/android_update_installer.dart';
import 'package:flixora/features/updates/data/unsupported_update_installer.dart';
import 'package:flixora/features/updates/data/windows_update_installer.dart';
import 'package:flixora/features/updates/domain/app_release_info.dart';
import 'package:flixora/features/updates/domain/app_update_installer.dart';
import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flixora/features/updates/domain/update_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final logger = StructuredAppLogger(verbose: false);
  late Directory tempDir;
  late Directory updatesDir;
  late Directory appSupportDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('flixora_installer_test_');
    updatesDir = Directory(p.join(tempDir.path, 'flixora_updates'))
      ..createSync(recursive: true);
    appSupportDir = Directory(p.join(tempDir.path, 'app_support', 'db'))
      ..createSync(recursive: true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(AndroidUpdateInstaller.channelName),
      null,
    );
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  final release = AppReleaseInfo(
    tagName: 'v0.6.0',
    version: SemanticVersion.tryParse('v0.6.0')!,
    name: 'Flixora v0.6.0',
    releaseNotes: 'Notes',
    isDraft: false,
    isPrerelease: false,
    assets: const <ReleaseAssetInfo>[],
  );

  String writeFileWithHash(String filePath, String contents) {
    final bytes = utf8.encode(contents);
    File(filePath).writeAsBytesSync(bytes, flush: true);
    return sha256.convert(bytes).toString();
  }

  VerifiedUpdateArtifact makeArtifact({
    required String assetName,
    required String filePath,
    required String sha256Hex,
  }) {
    return VerifiedUpdateArtifact(
      release: release,
      asset: ReleaseAssetInfo(
        name: assetName,
        downloadUrl: Uri.parse(
          'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/$assetName',
        ),
        sizeBytes: 128,
      ),
      filePath: filePath,
      sha256Hex: sha256Hex,
      sizeBytes: 128,
    );
  }

  void mockAndroidChannel(
    Future<Object?> Function(MethodCall call) handler,
  ) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(AndroidUpdateInstaller.channelName),
      handler,
    );
  }

  group('VerifiedArtifactGuard', () {
    test('accepts file when canonical path and actual SHA-256 match', () async {
      final exePath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      final hash = writeFileWithHash(exePath, 'valid-installer-bytes');

      final res = await VerifiedArtifactGuard.validate(
        artifact: makeArtifact(
          assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
          filePath: exePath,
          sha256Hex: hash.toUpperCase(),
        ),
        platform: AppPlatform.windows,
        expectedUpdatesDirOverride: updatesDir,
      );

      expect(res, isA<Success<File>>());
      expect(
        p.equals(res.valueOrNull!.path, File(exePath).resolveSymbolicLinksSync()),
        isTrue,
      );
    });

    test('rejects SHA-256 mismatch and file modified after artifact creation', () async {
      final exePath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      final originalHash = writeFileWithHash(exePath, 'original-installer-bytes');

      final mismatchRes = await VerifiedArtifactGuard.validate(
        artifact: makeArtifact(
          assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
          filePath: exePath,
          sha256Hex: 'b' * 64,
        ),
        platform: AppPlatform.windows,
        expectedUpdatesDirOverride: updatesDir,
      );
      expect(mismatchRes.failureOrNull?.code, 'artifact_checksum_mismatch');

      // Simulate file tampering after Phase 5.3 verification created the artifact
      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
        filePath: exePath,
        sha256Hex: originalHash,
      );
      writeFileWithHash(exePath, 'tampered-installer-bytes');

      final tamperedRes = await VerifiedArtifactGuard.validate(
        artifact: artifact,
        platform: AppPlatform.windows,
        expectedUpdatesDirOverride: updatesDir,
      );
      expect(tamperedRes.failureOrNull?.code, 'artifact_checksum_mismatch');
    });

    test('rejects missing file, malformed hash, wrong extension, and files outside expected updates dir', () async {
      final apkPath = p.join(updatesDir.path, 'flixora-v0.6.0-android-arm64.apk');
      final apkHash = writeFileWithHash(apkPath, 'apk-bytes');

      expect(
        (await VerifiedArtifactGuard.validate(
          artifact: makeArtifact(
            assetName: 'flixora-v0.6.0-android-arm64.apk',
            filePath: apkPath,
            sha256Hex: 'not-a-sha256',
          ),
          platform: AppPlatform.android,
          expectedUpdatesDirOverride: updatesDir,
        ))
            .failureOrNull
            ?.code,
        'unverified_artifact',
      );

      final zipPath = p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64.zip');
      final zipHash = writeFileWithHash(zipPath, 'zip-bytes');
      expect(
        (await VerifiedArtifactGuard.validate(
          artifact: makeArtifact(
            assetName: 'flixora-v0.6.0-windows-x64.zip',
            filePath: zipPath,
            sha256Hex: zipHash,
          ),
          platform: AppPlatform.windows,
          expectedUpdatesDirOverride: updatesDir,
        ))
            .failureOrNull
            ?.code,
        'invalid_platform_asset',
      );

      // Even if a directory happens to be named `flixora_updates` elsewhere, reject it
      final decoyDir = Directory(p.join(tempDir.path, 'decoy', 'flixora_updates'))
        ..createSync(recursive: true);
      final decoyExe =
          p.join(decoyDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      final decoyHash = writeFileWithHash(decoyExe, 'decoy-bytes');
      expect(
        (await VerifiedArtifactGuard.validate(
          artifact: makeArtifact(
            assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
            filePath: decoyExe,
            sha256Hex: decoyHash,
          ),
          platform: AppPlatform.windows,
          expectedUpdatesDirOverride: updatesDir,
        ))
            .failureOrNull
            ?.code,
        'untrusted_artifact_location',
      );

      final missingPath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      expect(
        (await VerifiedArtifactGuard.validate(
          artifact: makeArtifact(
            assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
            filePath: missingPath,
            sha256Hex: apkHash,
          ),
          platform: AppPlatform.windows,
          expectedUpdatesDirOverride: updatesDir,
        ))
            .failureOrNull
            ?.code,
        'missing_artifact_file',
      );
    });

    test('rejects symlink escaping the expected update directory when OS supports symlinks', () async {
      final outsideTarget =
          p.join(tempDir.path, 'outside-target.exe');
      final outsideHash = writeFileWithHash(outsideTarget, 'outside-bytes');
      final linkPath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');

      var created = false;
      try {
        Link(linkPath).createSync(outsideTarget);
        created = true;
      } on FileSystemException {
        // Windows without Developer Mode / elevated privilege disallows symlinks.
        created = false;
      }

      if (created) {
        final res = await VerifiedArtifactGuard.validate(
          artifact: makeArtifact(
            assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
            filePath: linkPath,
            sha256Hex: outsideHash,
          ),
          platform: AppPlatform.windows,
          expectedUpdatesDirOverride: updatesDir,
        );
        expect(res.failureOrNull?.code, 'untrusted_artifact_location');
      }
    });
  });

  group('AndroidUpdateInstaller', () {
    test('checks permission availability and opens permission settings', () async {
      mockAndroidChannel((call) async {
        switch (call.method) {
          case 'canRequestPackageInstalls':
            return true;
          case 'openUnknownAppSourcesSettings':
            return true;
          default:
            return null;
        }
      });

      final installer = AndroidUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
      );
      expect(await installer.canInstallUpdates(), isTrue);

      final settingsRes = await installer.openInstallPermissionSettings();
      expect(settingsRes.valueOrNull, isTrue);
    });

    test('rejects unsupported ABI and handles unavailable installer and MissingPluginException', () async {
      final apkPath = p.join(updatesDir.path, 'flixora-v0.6.0-android-arm64.apk');
      final apkHash = writeFileWithHash(apkPath, 'apk-bytes');
      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-android-arm64.apk',
        filePath: apkPath,
        sha256Hex: apkHash,
      );

      // Unsupported ABI
      mockAndroidChannel((call) async {
        if (call.method == 'isArm64Supported') return false;
        return null;
      });
      final installer = AndroidUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
      );
      final abiRes = await installer.installVerifiedUpdate(artifact);
      expect(abiRes.failureOrNull?.code, 'unsupported_abi');

      // Installer unavailable
      mockAndroidChannel((call) async {
        if (call.method == 'isArm64Supported') return true;
        if (call.method == 'canRequestPackageInstalls') return true;
        throw PlatformException(
          code: 'INSTALLER_UNAVAILABLE',
          message: 'No installer activity',
        );
      });
      final unavailableRes = await installer.installVerifiedUpdate(artifact);
      expect(unavailableRes.failureOrNull?.code, 'installer_unavailable');

      // MissingPluginException
      mockAndroidChannel((call) => throw MissingPluginException('missing'));
      final missingPluginRes = await installer.installVerifiedUpdate(artifact);
      expect(missingPluginRes.failureOrNull?.code, 'updater_channel_missing');
    });

    test('returns UpdateInstallPermissionRequired when permission is missing', () async {
      final apkPath = p.join(updatesDir.path, 'flixora-v0.6.0-android-arm64.apk');
      final apkHash = writeFileWithHash(apkPath, 'apk-bytes');
      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-android-arm64.apk',
        filePath: apkPath,
        sha256Hex: apkHash,
      );

      mockAndroidChannel((call) async {
        switch (call.method) {
          case 'isArm64Supported':
            return true;
          case 'canRequestPackageInstalls':
            return false;
          default:
            return null;
        }
      });

      final installer = AndroidUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
      );
      final res = await installer.installVerifiedUpdate(artifact);
      expect(res.valueOrNull, isA<UpdateInstallPermissionRequired>());
    });

    test('launches verified APK installer and handles signing mismatch and cancellation', () async {
      final apkPath = p.join(updatesDir.path, 'flixora-v0.6.0-android-arm64.apk');
      final apkHash = writeFileWithHash(apkPath, 'apk-bytes');
      final canonicalApkPath = File(apkPath).resolveSymbolicLinksSync();
      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-android-arm64.apk',
        filePath: apkPath,
        sha256Hex: apkHash,
      );

      mockAndroidChannel((call) async {
        switch (call.method) {
          case 'isArm64Supported':
            return true;
          case 'canRequestPackageInstalls':
            return true;
          case 'installApk':
            expect(
              call.arguments,
              <String, Object?>{'filePath': canonicalApkPath},
            );
            return true;
          default:
            return null;
        }
      });

      final installer = AndroidUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
      );
      final okRes = await installer.installVerifiedUpdate(artifact);
      expect(okRes.valueOrNull, isA<UpdateInstallLaunched>());
      expect((okRes.valueOrNull! as UpdateInstallLaunched).requiresAppExit, isFalse);

      // Signing mismatch failure
      mockAndroidChannel((call) async {
        if (call.method == 'isArm64Supported') return true;
        if (call.method == 'canRequestPackageInstalls') return true;
        throw PlatformException(
          code: 'SIGNING_IDENTITY_MISMATCH',
          message: 'Signing mismatch',
        );
      });
      final mismatchRes = await installer.installVerifiedUpdate(artifact);
      expect(mismatchRes.failureOrNull?.code, 'signing_identity_mismatch');

      // Cancelled outcome
      mockAndroidChannel((call) async {
        if (call.method == 'isArm64Supported') return true;
        if (call.method == 'canRequestPackageInstalls') return true;
        throw PlatformException(code: 'CANCELLED', message: 'Cancelled by user');
      });
      final cancelRes = await installer.installVerifiedUpdate(artifact);
      expect(cancelRes.valueOrNull, isA<UpdateInstallCancelled>());
    });
  });

  group('WindowsUpdateInstaller', () {
    test('rejects .zip artifact without launching process or exiting', () async {
      final zipPath = p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64.zip');
      final zipHash = writeFileWithHash(zipPath, 'zip-bytes');
      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-windows-x64.zip',
        filePath: zipPath,
        sha256Hex: zipHash,
      );

      var processCalled = false;
      var exitCalled = false;
      final installer = WindowsUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
        processStarter: (exe, args, {mode = ProcessStartMode.detached}) async {
          processCalled = true;
          return null;
        },
        onExitRequested: () => exitCalled = true,
      );

      final res = await installer.installVerifiedUpdate(artifact);
      expect(res.failureOrNull?.code, 'invalid_platform_asset');
      expect(processCalled, isFalse);
      expect(exitCalled, isFalse);
    });

    test('launches verified setup exe in detached mode, requests exit, and preserves user data', () async {
      final dbFile = File(p.join(appSupportDir.path, 'flixora.sqlite'))
        ..writeAsStringSync('user-sqlite-data');
      final exePath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      final exeHash = writeFileWithHash(exePath, 'exe-bytes');
      final canonicalExePath = File(exePath).resolveSymbolicLinksSync();

      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
        filePath: exePath,
        sha256Hex: exeHash,
      );

      String? launchedExe;
      List<String>? launchedArgs;
      ProcessStartMode? launchedMode;
      var exitCalled = false;

      final installer = WindowsUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
        processStarter: (exe, args, {mode = ProcessStartMode.detached}) async {
          launchedExe = exe;
          launchedArgs = args;
          launchedMode = mode;
          return null;
        },
        onExitRequested: () => exitCalled = true,
      );

      final res = await installer.installVerifiedUpdate(artifact);
      expect(res.valueOrNull, isA<UpdateInstallLaunched>());
      expect((res.valueOrNull! as UpdateInstallLaunched).requiresAppExit, isTrue);
      expect(launchedExe, canonicalExePath);
      expect(launchedArgs, isEmpty);
      expect(launchedMode, ProcessStartMode.detached);
      expect(exitCalled, isTrue);
      expect(File(exePath).existsSync(), isTrue);
      expect(dbFile.readAsStringSync(), 'user-sqlite-data');
    });

    test('handles installer launch failure without exiting or deleting installer or database', () async {
      final dbFile = File(p.join(appSupportDir.path, 'flixora.sqlite'))
        ..writeAsStringSync('user-sqlite-data');
      final exePath =
          p.join(updatesDir.path, 'flixora-v0.6.0-windows-x64-setup.exe');
      final exeHash = writeFileWithHash(exePath, 'exe-bytes');

      final artifact = makeArtifact(
        assetName: 'flixora-v0.6.0-windows-x64-setup.exe',
        filePath: exePath,
        sha256Hex: exeHash,
      );

      var exitCalled = false;
      final installer = WindowsUpdateInstaller(
        logger: logger,
        expectedUpdatesDirOverride: updatesDir,
        processStarter: (exe, args, {mode = ProcessStartMode.detached}) async {
          throw const ProcessException('setup.exe', <String>[], 'Access denied');
        },
        onExitRequested: () => exitCalled = true,
      );

      final res = await installer.installVerifiedUpdate(artifact);
      expect(res, isA<FailureResult<UpdateInstallOutcome>>());
      expect(res.failureOrNull, isA<UnexpectedFailure>());
      expect(res.failureOrNull?.code, 'windows_installer_launch_failed');
      expect(exitCalled, isFalse);
      expect(File(exePath).existsSync(), isTrue);
      expect(dbFile.readAsStringSync(), 'user-sqlite-data');
    });
  });

  group('UnsupportedUpdateInstaller', () {
    test('rejects installation safely on unsupported platforms', () async {
      const installer = UnsupportedUpdateInstaller();
      expect(await installer.canInstallUpdates(), isFalse);
      expect(
        (await installer.openInstallPermissionSettings()).failureOrNull?.code,
        'unsupported_platform',
      );

      final apkPath = p.join(updatesDir.path, 'flixora-v0.6.0-android-arm64.apk');
      final apkHash = writeFileWithHash(apkPath, 'apk-bytes');
      final res = await installer.installVerifiedUpdate(
        makeArtifact(
          assetName: 'flixora-v0.6.0-android-arm64.apk',
          filePath: apkPath,
          sha256Hex: apkHash,
        ),
      );
      expect(res.failureOrNull?.code, 'unsupported_platform');
    });
  });
}
