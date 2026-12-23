import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/platform/platform_info.dart';
import 'package:flixora/features/auth/data/guest_only_auth_repository.dart';
import 'package:flixora/features/auth/presentation/pages/account_page.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/discovery/presentation/pages/about_page.dart';
import 'package:flixora/features/updates/data/github_release_client.dart';
import 'package:flixora/features/updates/data/update_download_service.dart';
import 'package:flixora/features/updates/domain/app_release_info.dart';
import 'package:flixora/features/updates/domain/app_update_installer.dart';
import 'package:flixora/features/updates/domain/app_version_reader.dart';
import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flixora/features/updates/domain/update_state.dart';
import 'package:flixora/features/updates/presentation/providers/update_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _WidgetVersionReader implements AppVersionReader {
  _WidgetVersionReader(this.version);
  final SemanticVersion version;

  @override
  Future<SemanticVersion> readInstalledVersion() async => version;
}

class _WidgetReleaseClient extends GitHubReleaseClient {
  _WidgetReleaseClient({required super.logger}) : super(dio: Dio());

  int calls = 0;
  Future<Result<UpdateCheckResult>> Function()? onCheck;

  @override
  Future<Result<UpdateCheckResult>> checkForUpdate({
    required SemanticVersion currentVersion,
    required AppPlatform platform,
    CancelToken? cancelToken,
  }) async {
    calls++;
    return onCheck!();
  }
}

class _WidgetDownloadService extends UpdateDownloadService {
  _WidgetDownloadService({required super.logger}) : super(dio: Dio());

  Future<Result<VerifiedUpdateArtifact>> Function({
    void Function(UpdateDownloadProgress progress)? onProgress,
    VoidCallback? onVerifying,
    CancelToken? cancelToken,
  })? onDownload;

  @override
  Future<Result<VerifiedUpdateArtifact>> downloadAndVerify({
    required AppReleaseInfo release,
    required ReleaseAssetInfo asset,
    required ReleaseAssetInfo checksumAsset,
    void Function(UpdateDownloadProgress progress)? onProgress,
    VoidCallback? onVerifying,
    CancelToken? cancelToken,
  }) {
    return onDownload!(
      onProgress: onProgress,
      onVerifying: onVerifying,
      cancelToken: cancelToken,
    );
  }
}

class _WidgetInstaller implements AppUpdateInstaller {
  int settingsCalls = 0;
  int installCalls = 0;
  Future<Result<UpdateInstallOutcome>> Function()? onInstall;

  @override
  Future<bool> canInstallUpdates() async => true;

  @override
  Future<Result<bool>> openInstallPermissionSettings() async {
    settingsCalls++;
    return const Success(true);
  }

  @override
  Future<Result<UpdateInstallOutcome>> installVerifiedUpdate(
    VerifiedUpdateArtifact artifact,
  ) async {
    installCalls++;
    return onInstall!();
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
    sizeBytes: 2 * 1024 * 1024,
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
    releaseNotes: '- Faster playback\n- Bug fixes',
    isDraft: false,
    isPrerelease: false,
    assets: <ReleaseAssetInfo>[setupAsset, checksumAsset],
  );
  final verifiedArtifact = VerifiedUpdateArtifact(
    release: release060,
    asset: setupAsset,
    filePath: '/tmp/flixora_updates/flixora-v0.6.0-windows-x64-setup.exe',
    sha256Hex: 'a' * 64,
    sizeBytes: 2 * 1024 * 1024,
  );

  Widget buildAboutHarness({
    AppPlatform platform = AppPlatform.windows,
    required _WidgetVersionReader versionReader,
    required _WidgetReleaseClient releaseClient,
    required _WidgetDownloadService downloadService,
    required _WidgetInstaller installer,
  }) {
    return ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.fromEnvironment()),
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
      child: const MaterialApp(
        home: Scaffold(body: AboutPage()),
      ),
    );
  }

  testWidgets('renders installed version, Windows portable ZIP note, and does not auto-check', (tester) async {
    final releaseClient = _WidgetReleaseClient(logger: logger);
    await tester.pumpWidget(
      buildAboutHarness(
        platform: AppPlatform.windows,
        versionReader: _WidgetVersionReader(v051),
        releaseClient: releaseClient,
        downloadService: _WidgetDownloadService(logger: logger),
        installer: _WidgetInstaller(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Software Updates'), findsOneWidget);
    expect(find.text('Installed version: v0.5.1'), findsOneWidget);
    expect(find.textContaining('portable ZIP'), findsOneWidget);
    expect(find.byKey(const Key('check_for_updates_button')), findsOneWidget);
    expect(releaseClient.calls, 0);
  });

  testWidgets('renders unsupported platform message without check or install actions', (tester) async {
    await tester.pumpWidget(
      buildAboutHarness(
        platform: AppPlatform.unsupported,
        versionReader: _WidgetVersionReader(v051),
        releaseClient: _WidgetReleaseClient(logger: logger),
        downloadService: _WidgetDownloadService(logger: logger),
        installer: _WidgetInstaller(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('In-app software updates are not supported on this platform.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('check_for_updates_button')), findsNothing);
    expect(find.byKey(const Key('install_update_button')), findsNothing);
  });

  testWidgets('walks through available, downloading, verifying, verified, and install launched states', (tester) async {
    final releaseClient = _WidgetReleaseClient(logger: logger)
      ..onCheck = () async => Success(
            UpdateAvailable(
              currentVersion: v051,
              release: release060,
              platformAsset: setupAsset,
              checksumAsset: checksumAsset,
            ),
          );
    final downloadCompleter = Completer<Result<VerifiedUpdateArtifact>>();
    final downloadService = _WidgetDownloadService(logger: logger)
      ..onDownload = ({onProgress, onVerifying, cancelToken}) {
        onProgress?.call(
          const UpdateDownloadProgress(
            receivedBytes: 1024 * 1024,
            totalBytes: 2 * 1024 * 1024,
          ),
        );
        return downloadCompleter.future;
      };
    final installer = _WidgetInstaller()
      ..onInstall =
          () async => const Success(UpdateInstallLaunched(requiresAppExit: true));

    await tester.pumpWidget(
      buildAboutHarness(
        platform: AppPlatform.windows,
        versionReader: _WidgetVersionReader(v051),
        releaseClient: releaseClient,
        downloadService: downloadService,
        installer: installer,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('check_for_updates_button')));
    await tester.pumpAndSettle();

    expect(find.text('Update available: v0.6.0'), findsOneWidget);
    expect(find.textContaining('Faster playback'), findsOneWidget);
    expect(find.byKey(const Key('download_update_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('download_update_button')));
    await tester.pump();

    expect(find.textContaining('Downloading v0.6.0 (50%)'), findsOneWidget);
    expect(find.byKey(const Key('cancel_download_button')), findsOneWidget);

    downloadCompleter.complete(Success(verifiedArtifact));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('install_update_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('install_update_button')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Flixora will close to complete the update.'),
      findsOneWidget,
    );
  });

  testWidgets('Android permission required shows Open Settings and Retry Install, and error shows Retry', (tester) async {
    final releaseClient = _WidgetReleaseClient(logger: logger)
      ..onCheck = () async => const FailureResult(
            NetworkFailure(message: 'Network request timed out.'),
          );
    final downloadService = _WidgetDownloadService(logger: logger)
      ..onDownload = ({onProgress, onVerifying, cancelToken}) async =>
          Success(verifiedArtifact);
    final installer = _WidgetInstaller()
      ..onInstall = () async => const Success(
            UpdateInstallPermissionRequired(
              reason: 'Allow Flixora to install unknown apps.',
            ),
          );

    await tester.pumpWidget(
      buildAboutHarness(
        platform: AppPlatform.android,
        versionReader: _WidgetVersionReader(v051),
        releaseClient: releaseClient,
        downloadService: downloadService,
        installer: installer,
      ),
    );
    await tester.pumpAndSettle();

    // Error + Retry
    await tester.tap(find.byKey(const Key('check_for_updates_button')));
    await tester.pumpAndSettle();
    expect(find.text('Network request timed out.'), findsOneWidget);
    expect(find.byKey(const Key('retry_update_button')), findsOneWidget);

    // Retry succeeds -> available -> download -> install -> permission required
    releaseClient.onCheck = () async => Success(
          UpdateAvailable(
            currentVersion: v051,
            release: release060,
            platformAsset: setupAsset,
            checksumAsset: checksumAsset,
          ),
        );
    await tester.tap(find.byKey(const Key('retry_update_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('download_update_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('install_update_button')));
    await tester.pumpAndSettle();

    expect(find.text('Allow Flixora to install unknown apps.'), findsOneWidget);
    expect(find.byKey(const Key('open_permission_settings_button')), findsOneWidget);
    expect(find.byKey(const Key('retry_install_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('open_permission_settings_button')));
    await tester.pumpAndSettle();
    expect(installer.settingsCalls, 1);
    expect(installer.installCalls, 1);
  });

  testWidgets('navigates from AccountPage to About route with Scaffold, back button, and SoftwareUpdatesCard', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final releaseClient = _WidgetReleaseClient(logger: logger);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(AppConfig.fromEnvironment()),
          appDatabaseProvider.overrideWithValue(db),
          authRepositoryProvider.overrideWithValue(
            const GuestOnlyAuthRepository(),
          ),
          platformInfoProvider.overrideWithValue(
            const PlatformInfo(
              platform: AppPlatform.android,
              formFactor: DeviceFormFactor.phone,
              supportsFullscreenToggle: true,
              supportsHardwareAcceleration: true,
            ),
          ),
          appVersionReaderProvider.overrideWithValue(_WidgetVersionReader(v051)),
          gitHubReleaseClientProvider.overrideWithValue(releaseClient),
          updateDownloadServiceProvider.overrideWithValue(
            _WidgetDownloadService(logger: logger),
          ),
          appUpdateInstallerProvider.overrideWithValue(_WidgetInstaller()),
        ],
        child: const MaterialApp(home: AccountPage()),
      ),
    );
    await tester.pumpAndSettle();

    final aboutButton = find.widgetWithText(TextButton, 'About Flixora');
    await tester.ensureVisible(aboutButton);
    await tester.tap(aboutButton);
    await tester.pumpAndSettle();

    // About route renders inside a real Scaffold with SoftwareUpdatesCard and no auto-check.
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('Software Updates'), findsOneWidget);
    expect(find.text('Installed version: v0.5.1'), findsOneWidget);
    expect(releaseClient.calls, 0);

    // Back button returns cleanly to AccountPage.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(AccountPage), findsOneWidget);
    expect(find.byType(AboutPage), findsNothing);
  });
}
