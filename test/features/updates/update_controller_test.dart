import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/platform/platform_info.dart';
import 'package:flixora/features/updates/data/github_release_client.dart';
import 'package:flixora/features/updates/data/update_download_service.dart';
import 'package:flixora/features/updates/domain/app_release_info.dart';
import 'package:flixora/features/updates/domain/app_update_installer.dart';
import 'package:flixora/features/updates/domain/app_version_reader.dart';
import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flixora/features/updates/domain/update_state.dart';
import 'package:flixora/features/updates/presentation/providers/update_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVersionReader implements AppVersionReader {
  _FakeVersionReader(this.version);

  final SemanticVersion version;
  int calls = 0;

  @override
  Future<SemanticVersion> readInstalledVersion() async {
    calls++;
    return version;
  }
}

class _FakeReleaseClient extends GitHubReleaseClient {
  _FakeReleaseClient({required super.logger}) : super(dio: Dio());

  int checkCalls = 0;
  Future<Result<UpdateCheckResult>> Function(
    SemanticVersion currentVersion,
    AppPlatform platform,
    CancelToken? cancelToken,
  )? handler;

  @override
  Future<Result<UpdateCheckResult>> checkForUpdate({
    required SemanticVersion currentVersion,
    required AppPlatform platform,
    CancelToken? cancelToken,
  }) async {
    checkCalls++;
    return handler!(currentVersion, platform, cancelToken);
  }
}

class _FakeDownloadService extends UpdateDownloadService {
  _FakeDownloadService({required super.logger}) : super(dio: Dio());

  int downloadCalls = 0;
  Future<Result<VerifiedUpdateArtifact>> Function({
    required AppReleaseInfo release,
    required ReleaseAssetInfo asset,
    required ReleaseAssetInfo checksumAsset,
    void Function(UpdateDownloadProgress progress)? onProgress,
    VoidCallback? onVerifying,
    CancelToken? cancelToken,
  })? handler;

  @override
  Future<Result<VerifiedUpdateArtifact>> downloadAndVerify({
    required AppReleaseInfo release,
    required ReleaseAssetInfo asset,
    required ReleaseAssetInfo checksumAsset,
    void Function(UpdateDownloadProgress progress)? onProgress,
    VoidCallback? onVerifying,
    CancelToken? cancelToken,
  }) {
    downloadCalls++;
    return handler!(
      release: release,
      asset: asset,
      checksumAsset: checksumAsset,
      onProgress: onProgress,
      onVerifying: onVerifying,
      cancelToken: cancelToken,
    );
  }
}

class _FakeInstaller implements AppUpdateInstaller {
  int installCalls = 0;
  int settingsCalls = 0;
  Future<Result<UpdateInstallOutcome>> Function(VerifiedUpdateArtifact)?
      onInstall;
  Future<Result<bool>> Function()? onOpenSettings;

  @override
  Future<bool> canInstallUpdates() async => true;

  @override
  Future<Result<bool>> openInstallPermissionSettings() async {
    settingsCalls++;
    return onOpenSettings != null ? onOpenSettings!() : const Success(true);
  }

  @override
  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  ) async {
    installCalls++;
    return onInstall!(artifact);
  }
}

void main() {
  final logger = StructuredAppLogger(verbose: false);
  final v051 = SemanticVersion.tryParse('0.5.1')!;
  final v060 = SemanticVersion.tryParse('0.6.0')!;

  final setupAsset = ReleaseAssetInfo(
    name: 'flixora-v0.6.0-windows-x64-setup.exe',
    downloadUrl: Uri.parse(
      'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/flixora-v0.6.0-windows-x64-setup.exe',
    ),
    sizeBytes: 1024,
  );
  final checksumAsset = ReleaseAssetInfo(
    name: 'SHA256SUMS.txt',
    downloadUrl: Uri.parse(
      'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/SHA256SUMS.txt',
    ),
    sizeBytes: 128,
  );
  final release060 = AppReleaseInfo(
    tagName: 'v0.6.0',
    version: v060,
    name: 'Flixora v0.6.0',
    releaseNotes: 'Fixes and improvements.',
    isDraft: false,
    isPrerelease: false,
    assets: <ReleaseAssetInfo>[setupAsset, checksumAsset],
  );
  final verifiedArtifact = VerifiedUpdateArtifact(
    release: release060,
    asset: setupAsset,
    filePath: '/tmp/flixora_updates/flixora-v0.6.0-windows-x64-setup.exe',
    sha256Hex: 'a' * 64,
    sizeBytes: 1024,
  );

  ProviderContainer createContainer({
    AppPlatform platform = AppPlatform.windows,
    required _FakeVersionReader versionReader,
    required _FakeReleaseClient releaseClient,
    required _FakeDownloadService downloadService,
    required _FakeInstaller installer,
  }) {
    return ProviderContainer(
      overrides: [
        platformInfoProvider.overrideWithValue(
          PlatformInfo(
            platform: platform,
            formFactor: platform == AppPlatform.android
                ? DeviceFormFactor.phone
                : DeviceFormFactor.desktop,
            supportsFullscreenToggle: true,
            supportsHardwareAcceleration: true,
          ),
        ),
        appVersionReaderProvider.overrideWithValue(versionReader),
        gitHubReleaseClientProvider.overrideWithValue(releaseClient),
        updateDownloadServiceProvider.overrideWithValue(downloadService),
        appUpdateInstallerProvider.overrideWithValue(installer),
      ],
    );
  }

  test('does not perform automatic network check on initialization', () {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger);
    final downloadService = _FakeDownloadService(logger: logger);
    final installer = _FakeInstaller();

    final container = createContainer(
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(container.dispose);

    expect(container.read(updateControllerProvider), isA<UpdateUiIdle>());
    expect(releaseClient.checkCalls, 0);
    expect(downloadService.downloadCalls, 0);
    expect(installer.installCalls, 0);
  });

  test('handles up-to-date and update-available flows', () async {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) async => Success(
            UpdateUpToDate(currentVersion: v051),
          );
    final downloadService = _FakeDownloadService(logger: logger);
    final installer = _FakeInstaller();

    final container = createContainer(
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(container.dispose);

    final controller = container.read(updateControllerProvider.notifier);
    await controller.checkForUpdates();
    expect(container.read(updateControllerProvider), isA<UpdateUiUpToDate>());

    releaseClient.handler = (_, _, _) async => Success(
          UpdateAvailable(
            currentVersion: v051,
            release: release060,
            platformAsset: setupAsset,
            checksumAsset: checksumAsset,
          ),
        );
    await controller.checkForUpdates();
    expect(container.read(updateControllerProvider), isA<UpdateUiAvailable>());
  });

  test('handles GitHub rate limit error and retries cleanly', () async {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) async => const FailureResult(
            NetworkFailure(
              message: 'GitHub update check rate limit reached.',
              code: 'github_rate_limited',
              statusCode: 403,
              isRetryable: true,
            ),
          );
    final downloadService = _FakeDownloadService(logger: logger);
    final installer = _FakeInstaller();

    final container = createContainer(
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(container.dispose);

    final controller = container.read(updateControllerProvider.notifier);
    await controller.checkForUpdates();

    final errState = container.read(updateControllerProvider);
    expect(errState, isA<UpdateUiError>());
    expect((errState as UpdateUiError).failure.code, 'github_rate_limited');
    expect(errState.canRetry, isTrue);

    releaseClient.handler = (_, _, _) async => Success(
          UpdateUpToDate(currentVersion: v051),
        );
    await controller.retry();
    expect(container.read(updateControllerProvider), isA<UpdateUiUpToDate>());
  });

  test('reports download progress, supports cancellation, and blocks install on checksum failure', () async {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) async => Success(
            UpdateAvailable(
              currentVersion: v051,
              release: release060,
              platformAsset: setupAsset,
              checksumAsset: checksumAsset,
            ),
          );
    final downloadCompleter = Completer<Result<VerifiedUpdateArtifact>>();
    CancelToken? capturedToken;
    final downloadService = _FakeDownloadService(logger: logger)
      ..handler = ({
        required release,
        required asset,
        required checksumAsset,
        onProgress,
        onVerifying,
        cancelToken,
      }) {
        capturedToken = cancelToken;
        onProgress?.call(
          const UpdateDownloadProgress(receivedBytes: 512, totalBytes: 1024),
        );
        return downloadCompleter.future;
      };
    final installer = _FakeInstaller();

    final container = createContainer(
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(container.dispose);

    final controller = container.read(updateControllerProvider.notifier);
    await controller.checkForUpdates();

    final downloadFuture = controller.downloadUpdate();
    await Future<void>.delayed(Duration.zero);
    final dlState = container.read(updateControllerProvider);
    expect(dlState, isA<UpdateUiDownloading>());
    expect((dlState as UpdateUiDownloading).progress.fraction, 0.5);

    controller.cancelDownload();
    expect(capturedToken?.isCancelled, isTrue);
    downloadCompleter.complete(
      const FailureResult(
        NetworkFailure(message: 'Cancelled', code: 'cancelled'),
      ),
    );
    await downloadFuture;

    final cancelledState = container.read(updateControllerProvider);
    expect(cancelledState, isA<UpdateUiAvailable>());
    expect((cancelledState as UpdateUiAvailable).notice, 'Download cancelled.');

    // Checksum verification failure prevents installation
    downloadService.handler = ({
      required release,
      required asset,
      required checksumAsset,
      onProgress,
      onVerifying,
      cancelToken,
    }) async {
      onVerifying?.call();
      return const FailureResult(
        ValidationFailure(
          message: 'SHA-256 mismatch',
          code: 'checksum_mismatch',
        ),
      );
    };
    await controller.downloadUpdate();
    expect(container.read(updateControllerProvider), isA<UpdateUiError>());
    await controller.installUpdate();
    expect(installer.installCalls, 0);
  });

  test('Android permission denied preserves verified artifact and requires explicit Retry Install', () async {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) async => Success(
            UpdateAvailable(
              currentVersion: v051,
              release: release060,
              platformAsset: setupAsset,
              checksumAsset: checksumAsset,
            ),
          );
    final downloadService = _FakeDownloadService(logger: logger)
      ..handler = ({
        required release,
        required asset,
        required checksumAsset,
        onProgress,
        onVerifying,
        cancelToken,
      }) async =>
          Success(verifiedArtifact);
    final installer = _FakeInstaller()
      ..onInstall = (_) async => const Success(
            UpdateInstallPermissionRequired(reason: 'Enable unknown sources'),
          );

    final container = createContainer(
      platform: AppPlatform.android,
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(container.dispose);

    final controller = container.read(updateControllerProvider.notifier);
    await controller.checkForUpdates();
    await controller.downloadUpdate();
    expect(container.read(updateControllerProvider), isA<UpdateUiVerified>());

    await controller.installUpdate();
    final permState = container.read(updateControllerProvider);
    expect(permState, isA<UpdateUiPermissionRequired>());
    expect((permState as UpdateUiPermissionRequired).artifact, verifiedArtifact);

    // Opening settings must NOT automatically trigger installation
    await controller.openPermissionSettings();
    expect(installer.settingsCalls, 1);
    expect(installer.installCalls, 1);

    // Explicit Retry Install after permission granted
    installer.onInstall =
        (_) async => const Success(UpdateInstallLaunched(requiresAppExit: false));
    await controller.installUpdate();
    expect(installer.installCalls, 2);
    expect(
      container.read(updateControllerProvider),
      isA<UpdateUiInstallLaunched>(),
    );
  });

  test('rejects unsupported platforms and ignores duplicate concurrent operations', () async {
    final versionReader = _FakeVersionReader(v051);
    final checkCompleter = Completer<Result<UpdateCheckResult>>();
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) => checkCompleter.future;
    final downloadService = _FakeDownloadService(logger: logger);
    final installer = _FakeInstaller();

    final unsupportedContainer = createContainer(
      platform: AppPlatform.unsupported,
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(unsupportedContainer.dispose);

    await unsupportedContainer
        .read(updateControllerProvider.notifier)
        .checkForUpdates();
    final err =
        unsupportedContainer.read(updateControllerProvider) as UpdateUiError;
    expect(err.failure.code, 'unsupported_platform');
    expect(err.canRetry, isFalse);
    expect(releaseClient.checkCalls, 0);

    // Duplicate concurrent checks on Windows
    final winContainer = createContainer(
      platform: AppPlatform.windows,
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );
    addTearDown(winContainer.dispose);

    final winCtrl = winContainer.read(updateControllerProvider.notifier);
    final f1 = winCtrl.checkForUpdates();
    final f2 = winCtrl.checkForUpdates();
    await Future<void>.delayed(Duration.zero);
    expect(releaseClient.checkCalls, 1);

    checkCompleter.complete(Success(UpdateUpToDate(currentVersion: v051)));
    await Future.wait([f1, f2]);
    expect(winContainer.read(updateControllerProvider), isA<UpdateUiUpToDate>());
  });

  test('cancels active CancelToken when controller is disposed', () async {
    final versionReader = _FakeVersionReader(v051);
    final releaseClient = _FakeReleaseClient(logger: logger)
      ..handler = (_, _, _) async => Success(
            UpdateAvailable(
              currentVersion: v051,
              release: release060,
              platformAsset: setupAsset,
              checksumAsset: checksumAsset,
            ),
          );
    CancelToken? capturedToken;
    final completer = Completer<Result<VerifiedUpdateArtifact>>();
    final downloadService = _FakeDownloadService(logger: logger)
      ..handler = ({
        required release,
        required asset,
        required checksumAsset,
        onProgress,
        onVerifying,
        cancelToken,
      }) {
        capturedToken = cancelToken;
        return completer.future;
      };
    final installer = _FakeInstaller();

    final container = createContainer(
      versionReader: versionReader,
      releaseClient: releaseClient,
      downloadService: downloadService,
      installer: installer,
    );

    final ctrl = container.read(updateControllerProvider.notifier);
    await ctrl.checkForUpdates();
    final dlFuture = ctrl.downloadUpdate();
    await Future<void>.delayed(Duration.zero);

    container.dispose();
    expect(capturedToken?.isCancelled, isTrue);

    completer.complete(
      const FailureResult(NetworkFailure(message: 'Cancelled', code: 'cancelled')),
    );
    await dlFuture;
  });
}
