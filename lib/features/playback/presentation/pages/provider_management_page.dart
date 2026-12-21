import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../dashboard/presentation/pages/admin_dashboard_page.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/playable_source.dart';
import '../../domain/provider_health.dart';
import '../../domain/streaming_provider_adapter.dart';
import '../providers/playback_providers.dart';

class ProviderManagementPage extends ConsumerWidget {
  const ProviderManagementPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(providerHealthReportsProvider);
    final configs = ref.watch(
      streamingProviderRegistryProvider.select((r) => r.configs),
    );
    final isAdmin = ref.watch(isAdminProvider);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Column(
          children: [
            AppBar(
              title: const Text('Streaming Providers'),
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  tooltip: 'Refresh Providers',
                  onPressed: () => unawaited(ref.read(providerCatalogSyncProvider)()),
                  icon: const Icon(Icons.refresh_rounded),
                ),
                if (isAdmin)
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AdminDashboardPage(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.admin_panel_settings_outlined),
                    label: const Text('Manage Dynamic Providers'),
                  ),
                const SizedBox(width: 8),
              ],
            ),
            Expanded(
              child: configs.isEmpty
                  ? const Center(
                      child: Text('No streaming providers registered.'),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: configs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        return _ProviderCard(config: configs[index]);
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProviderCard extends ConsumerWidget {
  const _ProviderCard({required this.config});

  final StreamingProviderConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final report = ref.watch(
      providerHealthReportsProvider.select(
        (asyncMap) => asyncMap.value?[config.providerId],
      ),
    );
    final enabled = report?.enabled ?? config.enabled;
    final status = report?.status ?? ProviderHealthStatus.unknown;
    final lastError = report?.lastError;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        config.providerName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _HealthBadge(status: status),
                    ],
                  ),
                ),
                Switch(
                  value: enabled,
                  onChanged: (next) {
                    unawaited(
                      ref
                          .read(providerManagementControllerProvider)
                          .setProviderEnabled(config.providerId, next),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Supported Media Types',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: config.supportedMediaTypes
                  .map(
                    (t) => Chip(
                      label: Text(_mediaTypeLabel(t)),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            Text(
              'Supported Formats',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: config.supportedFormats
                  .map(
                    (f) => Chip(
                      label: Text(_formatLabel(f)),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(),
            ),
            if (lastError != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Last error: ${lastError.message}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _mediaTypeLabel(MediaType type) {
    return switch (type) {
      MediaType.movie => 'Movies',
      MediaType.tv => 'TV Series',
      MediaType.anime => 'Anime',
    };
  }

  String _formatLabel(SourceType format) {
    return switch (format) {
      SourceType.hls => 'HLS',
      SourceType.directHttp => 'Direct HTTP',
      SourceType.torrentDeferred => 'Torrent',
      SourceType.embeddedDeferred => 'Embedded',
    };
  }
}

class _HealthBadge extends StatelessWidget {
  const _HealthBadge({required this.status});

  final ProviderHealthStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      ProviderHealthStatus.healthy => ('Healthy', Colors.green.shade700),
      ProviderHealthStatus.degraded => ('Degraded', Colors.amber.shade800),
      ProviderHealthStatus.unavailable => ('Unavailable', Colors.red.shade700),
      ProviderHealthStatus.unknown => ('Unknown', Colors.blueGrey.shade600),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
