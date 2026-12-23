import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/platform/platform_info.dart';
import '../../data/android_update_installer.dart';
import '../../data/github_release_client.dart';
import '../../data/unsupported_update_installer.dart';
import '../../data/update_download_service.dart';
import '../../data/windows_update_installer.dart';
import '../../domain/app_release_info.dart';
import '../../domain/app_update_installer.dart';
import '../../domain/app_version_reader.dart';
import '../../domain/semantic_version.dart';
import '../../domain/update_state.dart';

final appVersionReaderProvider = Provider<AppVersionReader>((ref) {
  return const PackageInfoAppVersionReader();
});

final installedAppVersionProvider = FutureProvider<SemanticVersion>((ref) {
  return ref.watch(appVersionReaderProvider).readInstalledVersion();
});

final gitHubReleaseClientProvider = Provider<GitHubReleaseClient>((ref) {
  return GitHubReleaseClient(
    dio: ref.watch(dioProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final updateDownloadServiceProvider = Provider<UpdateDownloadService>((ref) {
  return UpdateDownloadService(
    dio: ref.watch(dioProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final appUpdateInstallerProvider = Provider<AppUpdateInstaller>((ref) {
  final platform = ref.watch(platformInfoProvider).platform;
  final logger = ref.watch(appLoggerProvider);
  switch (platform) {
    case AppPlatform.android:
      return AndroidUpdateInstaller(logger: logger);
    case AppPlatform.windows:
      return WindowsUpdateInstaller(logger: logger);
    case AppPlatform.unsupported:
      return const UnsupportedUpdateInstaller();
  }
});

/// UI state for the user-triggered software update workflow.
sealed class UpdateUiState {
  const UpdateUiState();

  bool get isBusy =>
      this is UpdateUiChecking ||
      this is UpdateUiDownloading ||
      this is UpdateUiVerifying ||
      this is UpdateUiInstalling;
}

final class UpdateUiIdle extends UpdateUiState {
  const UpdateUiIdle({this.notice});

  final String? notice;
}

final class UpdateUiChecking extends UpdateUiState {
  const UpdateUiChecking();
}

final class UpdateUiUpToDate extends UpdateUiState {
  const UpdateUiUpToDate({
    required this.currentVersion,
    this.latestRelease,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo? latestRelease;
}

final class UpdateUiAvailable extends UpdateUiState {
  const UpdateUiAvailable({
    required this.currentVersion,
    required this.release,
    required this.platformAsset,
    required this.checksumAsset,
    this.notice,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo release;
  final ReleaseAssetInfo platformAsset;
  final ReleaseAssetInfo checksumAsset;
  final String? notice;
}

final class UpdateUiDownloading extends UpdateUiState {
  const UpdateUiDownloading({
    required this.currentVersion,
    required this.release,
    required this.platformAsset,
    required this.checksumAsset,
    required this.progress,
  });

  final SemanticVersion currentVersion;
  final AppReleaseInfo release;
  final ReleaseAssetInfo platformAsset;
  final ReleaseAssetInfo checksumAsset;
  final UpdateDownloadProgress progress;
}

final class UpdateUiVerifying extends UpdateUiState {
  const UpdateUiVerifying({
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

final class UpdateUiVerified extends UpdateUiState {
  const UpdateUiVerified({
    required this.artifact,
    this.notice,
  });

  final VerifiedUpdateArtifact artifact;
  final String? notice;
}

final class UpdateUiPermissionRequired extends UpdateUiState {
  const UpdateUiPermissionRequired({
    required this.artifact,
    required this.reason,
    this.settingsNotice,
  });

  final VerifiedUpdateArtifact artifact;
  final String reason;
  final String? settingsNotice;
}

final class UpdateUiInstalling extends UpdateUiState {
  const UpdateUiInstalling({required this.artifact});

  final VerifiedUpdateArtifact artifact;
}

final class UpdateUiInstallLaunched extends UpdateUiState {
  const UpdateUiInstallLaunched({
    required this.artifact,
    required this.requiresAppExit,
  });

  final VerifiedUpdateArtifact artifact;
  final bool requiresAppExit;
}

final class UpdateUiError extends UpdateUiState {
  const UpdateUiError({
    required this.failure,
    this.currentVersion,
    this.release,
    this.platformAsset,
    this.checksumAsset,
    this.artifact,
    this.canRetry = true,
  });

  final AppFailure failure;
  final SemanticVersion? currentVersion;
  final AppReleaseInfo? release;
  final ReleaseAssetInfo? platformAsset;
  final ReleaseAssetInfo? checksumAsset;
  final VerifiedUpdateArtifact? artifact;
  final bool canRetry;
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateUiState>(UpdateController.new);

/// Coordinates user-triggered update checking, verified download, cancellation,
/// and platform installation without auto-checking on startup.
class UpdateController extends Notifier<UpdateUiState> {
  CancelToken? _activeCancelToken;
  int _operationEpoch = 0;
  bool _disposed = false;

  @override
  UpdateUiState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _operationEpoch++;
      _activeCancelToken?.cancel('Controller disposed');
      _activeCancelToken = null;
    });
    return const UpdateUiIdle();
  }

  bool _isStale(int epoch) => _disposed || epoch != _operationEpoch;

  Future<void> checkForUpdates() async {
    if (state.isBusy) return;

    final platform = ref.read(platformInfoProvider).platform;
    if (platform == AppPlatform.unsupported) {
      state = const UpdateUiError(
        failure: ValidationFailure(
          message: 'In-app updates are not supported on this platform.',
          code: 'unsupported_platform',
        ),
        canRetry: false,
      );
      return;
    }

    final epoch = ++_operationEpoch;
    state = const UpdateUiChecking();

    final SemanticVersion currentVersion;
    try {
      currentVersion = await ref.read(appVersionReaderProvider).readInstalledVersion();
    } catch (e) {
      if (_isStale(epoch)) return;
      state = UpdateUiError(
        failure: UnexpectedFailure(
          message: 'Unable to determine the currently installed app version.',
          code: 'version_read_failed',
          cause: e,
        ),
      );
      return;
    }
    if (_isStale(epoch)) return;

    final token = CancelToken();
    _activeCancelToken = token;

    final result = await ref.read(gitHubReleaseClientProvider).checkForUpdate(
          currentVersion: currentVersion,
          platform: platform,
          cancelToken: token,
        );

    if (identical(_activeCancelToken, token)) {
      _activeCancelToken = null;
    }
    if (_isStale(epoch)) return;

    switch (result) {
      case Success<UpdateCheckResult>(:final value):
        switch (value) {
          case UpdateUpToDate(:final currentVersion, :final latestRelease):
            state = UpdateUiUpToDate(
              currentVersion: currentVersion,
              latestRelease: latestRelease,
            );
          case UpdateAvailable(
              :final currentVersion,
              :final release,
              :final platformAsset,
              :final checksumAsset,
            ):
            state = UpdateUiAvailable(
              currentVersion: currentVersion,
              release: release,
              platformAsset: platformAsset,
              checksumAsset: checksumAsset,
            );
        }
      case FailureResult<UpdateCheckResult>(:final failure):
        state = UpdateUiError(
          failure: failure,
          currentVersion: currentVersion,
          canRetry: failure.code != 'unsupported_platform',
        );
    }
  }

  Future<void> downloadUpdate() async {
    if (state.isBusy) return;

    final platform = ref.read(platformInfoProvider).platform;
    if (platform == AppPlatform.unsupported) {
      state = const UpdateUiError(
        failure: ValidationFailure(
          message: 'In-app updates are not supported on this platform.',
          code: 'unsupported_platform',
        ),
        canRetry: false,
      );
      return;
    }

    final SemanticVersion currentVersion;
    final AppReleaseInfo release;
    final ReleaseAssetInfo platformAsset;
    final ReleaseAssetInfo checksumAsset;

    switch (state) {
      case UpdateUiAvailable(
          currentVersion: final v,
          release: final r,
          platformAsset: final a,
          checksumAsset: final c,
        ):
        currentVersion = v;
        release = r;
        platformAsset = a;
        checksumAsset = c;
      case UpdateUiError(
          currentVersion: final v?,
          release: final r?,
          platformAsset: final a?,
          checksumAsset: final c?,
          artifact: null,
        ):
        currentVersion = v;
        release = r;
        platformAsset = a;
        checksumAsset = c;
      default:
        return;
    }

    final epoch = ++_operationEpoch;
    final token = CancelToken();
    _activeCancelToken = token;

    state = UpdateUiDownloading(
      currentVersion: currentVersion,
      release: release,
      platformAsset: platformAsset,
      checksumAsset: checksumAsset,
      progress: UpdateDownloadProgress(
        receivedBytes: 0,
        totalBytes: platformAsset.sizeBytes > 0 ? platformAsset.sizeBytes : null,
      ),
    );

    final result =
        await ref.read(updateDownloadServiceProvider).downloadAndVerify(
              release: release,
              asset: platformAsset,
              checksumAsset: checksumAsset,
              cancelToken: token,
              onProgress: (progress) {
                if (_isStale(epoch)) return;
                if (state is UpdateUiDownloading) {
                  state = UpdateUiDownloading(
                    currentVersion: currentVersion,
                    release: release,
                    platformAsset: platformAsset,
                    checksumAsset: checksumAsset,
                    progress: progress,
                  );
                }
              },
              onVerifying: () {
                if (_isStale(epoch)) return;
                state = UpdateUiVerifying(
                  currentVersion: currentVersion,
                  release: release,
                  platformAsset: platformAsset,
                  checksumAsset: checksumAsset,
                );
              },
            );

    if (identical(_activeCancelToken, token)) {
      _activeCancelToken = null;
    }
    if (_isStale(epoch)) return;

    switch (result) {
      case Success<VerifiedUpdateArtifact>(:final value):
        state = UpdateUiVerified(artifact: value);
      case FailureResult<VerifiedUpdateArtifact>(:final failure):
        if (failure.code == 'cancelled') {
          state = UpdateUiAvailable(
            currentVersion: currentVersion,
            release: release,
            platformAsset: platformAsset,
            checksumAsset: checksumAsset,
            notice: 'Download cancelled.',
          );
          return;
        }
        state = UpdateUiError(
          failure: failure,
          currentVersion: currentVersion,
          release: release,
          platformAsset: platformAsset,
          checksumAsset: checksumAsset,
        );
    }
  }

  void cancelDownload() {
    if (state is! UpdateUiDownloading && state is! UpdateUiChecking) {
      return;
    }
    _activeCancelToken?.cancel('Cancelled by user');
  }

  Future<void> installUpdate() async {
    if (state.isBusy) return;

    final platform = ref.read(platformInfoProvider).platform;
    if (platform == AppPlatform.unsupported) {
      state = const UpdateUiError(
        failure: ValidationFailure(
          message: 'In-app installation is not supported on this platform.',
          code: 'unsupported_platform',
        ),
        canRetry: false,
      );
      return;
    }

    final VerifiedUpdateArtifact artifact;
    switch (state) {
      case UpdateUiVerified(artifact: final a):
        artifact = a;
      case UpdateUiPermissionRequired(artifact: final a):
        artifact = a;
      case UpdateUiError(artifact: final a?):
        artifact = a;
      default:
        return;
    }

    final epoch = ++_operationEpoch;
    state = UpdateUiInstalling(artifact: artifact);

    final result =
        await ref.read(appUpdateInstallerProvider).installVerifiedUpdate(
              artifact,
            );
    if (_isStale(epoch)) return;

    switch (result) {
      case Success<UpdateInstallOutcome>(:final value):
        switch (value) {
          case UpdateInstallLaunched(:final requiresAppExit):
            state = UpdateUiInstallLaunched(
              artifact: artifact,
              requiresAppExit: requiresAppExit,
            );
          case UpdateInstallPermissionRequired(:final reason):
            state = UpdateUiPermissionRequired(
              artifact: artifact,
              reason: reason,
            );
          case UpdateInstallCancelled(:final reason):
            state = UpdateUiVerified(
              artifact: artifact,
              notice: reason,
            );
        }
      case FailureResult<UpdateInstallOutcome>(:final failure):
        state = UpdateUiError(
          failure: failure,
          artifact: artifact,
          canRetry: failure.code != 'unsupported_platform' &&
              failure.code != 'unsupported_abi',
        );
    }
  }

  Future<void> openPermissionSettings() async {
    final current = state;
    if (current is! UpdateUiPermissionRequired) return;

    final res =
        await ref.read(appUpdateInstallerProvider).openInstallPermissionSettings();
    if (_disposed) return;

    if (res is FailureResult<bool>) {
      state = UpdateUiPermissionRequired(
        artifact: current.artifact,
        reason: current.reason,
        settingsNotice: res.failure.message,
      );
    }
  }

  Future<void> retry() async {
    final current = state;
    if (current is! UpdateUiError || !current.canRetry) return;
    if (current.artifact != null) {
      await installUpdate();
      return;
    }
    if (current.release != null &&
        current.platformAsset != null &&
        current.checksumAsset != null &&
        current.currentVersion != null) {
      await downloadUpdate();
      return;
    }
    await checkForUpdates();
  }
}
