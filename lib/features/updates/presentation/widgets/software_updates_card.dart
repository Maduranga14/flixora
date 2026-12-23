import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/platform/platform_info.dart';
import '../../domain/app_release_info.dart';
import '../providers/update_providers.dart';

/// User-triggered Software Updates card displayed inside [AboutPage].
class SoftwareUpdatesCard extends ConsumerWidget {
  const SoftwareUpdatesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final platform = ref.watch(platformInfoProvider).platform;
    final versionAsync = ref.watch(installedAppVersionProvider);
    final updateState = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);

    final installedVersionText = versionAsync.when(
      data: (v) => v.tag,
      loading: () => 'Reading version...',
      error: (_, _) => 'Unavailable',
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Software Updates',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text('Installed version: $installedVersionText'),
            if (platform == AppPlatform.windows) ...[
              const SizedBox(height: 8),
              Text(
                'Automated updates use the Windows Setup installer. If you are '
                'using the portable ZIP build, download the latest ZIP from '
                'GitHub Releases and replace your files manually.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (platform == AppPlatform.unsupported)
              Text(
                'In-app software updates are not supported on this platform.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              _UpdateStateBody(
                state: updateState,
                controller: controller,
              ),
          ],
        ),
      ),
    );
  }
}

class _UpdateStateBody extends StatelessWidget {
  const _UpdateStateBody({
    required this.state,
    required this.controller,
  });

  final UpdateUiState state;
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    switch (state) {
      case UpdateUiIdle(:final notice):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notice != null) ...[
              Text(notice, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              key: const Key('check_for_updates_button'),
              onPressed: controller.checkForUpdates,
              icon: const Icon(Icons.system_update_alt_rounded, size: 18),
              label: const Text('Check for Updates'),
            ),
          ],
        );

      case UpdateUiChecking():
        return const Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Text('Checking for updates...'),
          ],
        );

      case UpdateUiUpToDate(:final currentVersion, :final latestRelease):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    latestRelease != null
                        ? 'You are up to date (${currentVersion.tag}).'
                        : 'No newer published stable release found (${currentVersion.tag}).',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('check_for_updates_button'),
              onPressed: controller.checkForUpdates,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Check Again'),
            ),
          ],
        );

      case UpdateUiAvailable(
          :final release,
          :final platformAsset,
          :final notice,
        ):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Update available: ${release.tagName}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Package: ${platformAsset.name} (${_formatBytes(platformAsset.sizeBytes)})',
              style: theme.textTheme.bodySmall,
            ),
            if (notice != null) ...[
              const SizedBox(height: 6),
              Text(
                notice,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.secondary,
                ),
              ),
            ],
            _ReleaseNotesBox(release: release),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('download_update_button'),
                  onPressed: controller.downloadUpdate,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Download Update'),
                ),
                OutlinedButton(
                  key: const Key('check_for_updates_button'),
                  onPressed: controller.checkForUpdates,
                  child: const Text('Check Again'),
                ),
              ],
            ),
          ],
        );

      case UpdateUiDownloading(:final release, :final progress):
        final fraction = progress.fraction;
        final percent =
            fraction != null ? ' (${(fraction * 100).round()}%)' : '';
        final sizeLabel = progress.totalBytes != null
            ? '${_formatBytes(progress.receivedBytes)} / ${_formatBytes(progress.totalBytes!)}'
            : _formatBytes(progress.receivedBytes);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Downloading ${release.tagName}$percent — $sizeLabel'),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: fraction),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('cancel_download_button'),
              onPressed: controller.cancelDownload,
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text('Cancel'),
            ),
          ],
        );

      case UpdateUiVerifying(:final release):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Verifying SHA-256 checksum for ${release.tagName}...'),
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
        );

      case UpdateUiVerified(:final artifact, :final notice):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Verified ${artifact.release.tagName} (${artifact.asset.name}).',
                  ),
                ),
              ],
            ),
            if (notice != null) ...[
              const SizedBox(height: 6),
              Text(notice, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('install_update_button'),
              onPressed: controller.installUpdate,
              icon: const Icon(Icons.install_desktop_rounded, size: 18),
              label: const Text('Install Update'),
            ),
          ],
        );

      case UpdateUiPermissionRequired(
          :final reason,
          :final settingsNotice,
        ):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.security_rounded,
                  size: 18,
                  color: theme.colorScheme.tertiary,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(reason)),
              ],
            ),
            if (settingsNotice != null) ...[
              const SizedBox(height: 6),
              Text(
                settingsNotice,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('open_permission_settings_button'),
                  onPressed: controller.openPermissionSettings,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('Open Settings'),
                ),
                OutlinedButton.icon(
                  key: const Key('retry_install_button'),
                  onPressed: controller.installUpdate,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry Install'),
                ),
              ],
            ),
          ],
        );

      case UpdateUiInstalling(:final artifact):
        return Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Launching installer for ${artifact.release.tagName}...',
              ),
            ),
          ],
        );

      case UpdateUiInstallLaunched(:final artifact, :final requiresAppExit):
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                requiresAppExit
                    ? 'Installer for ${artifact.release.tagName} started. Flixora will close to complete the update.'
                    : 'Package installer opened for ${artifact.release.tagName}. Confirm installation in the Android system dialog.',
              ),
            ),
          ],
        );

      case UpdateUiError(:final failure, :final canRetry):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    failure.message,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
            ),
            if (canRetry) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('retry_update_button'),
                onPressed: controller.retry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ],
        );
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _ReleaseNotesBox extends StatelessWidget {
  const _ReleaseNotesBox({required this.release});

  final AppReleaseInfo release;

  @override
  Widget build(BuildContext context) {
    final notes = release.releaseNotes.trim();
    if (notes.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxHeight: 160),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          child: Text(
            notes,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ),
    );
  }
}
