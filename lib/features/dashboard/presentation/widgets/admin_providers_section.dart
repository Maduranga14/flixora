import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../../playback/presentation/providers/playback_providers.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';
import 'dynamic_provider_form_dialog.dart';

/// Embed Provider Management section for [AdminDashboardPage].
///
/// Manages `public.provider_configs` via [adminProviderConfigsProvider] and
/// [adminMutationControllerProvider]. Does not expose secrets, endpoints,
/// permanent deletion, or postponed health-probing actions.
class AdminProvidersSection extends ConsumerStatefulWidget {
  const AdminProvidersSection({super.key});

  @override
  ConsumerState<AdminProvidersSection> createState() =>
      _AdminProvidersSectionState();
}

class _AdminProvidersSectionState extends ConsumerState<AdminProvidersSection> {
  String? _pendingProviderId;

  Future<void> _openCreateDialog(List<AdminProviderConfig> existing) async {
    final existingIds = existing.map((p) => p.id.toLowerCase()).toSet();
    final result = await showDialog<ProviderFormResult>(
      context: context,
      builder: (_) => DynamicProviderFormDialog(existingIds: existingIds),
    );
    if (result == null || !mounted) return;
    await _saveProviderAndEndpoints(
      result,
      successFallback: 'Provider created.',
    );
  }

  Future<void> _openEditDialog(AdminProviderConfig provider) async {
    final allEndpoints =
        ref.read(adminPlaybackEndpointsProvider(null)).value ??
            const <AdminPlaybackEndpoint>[];
    final matching = allEndpoints
        .where((e) => e.providerId == provider.id)
        .toList(growable: false);
    final result = await showDialog<ProviderFormResult>(
      context: context,
      builder: (_) => DynamicProviderFormDialog(
        initial: provider,
        initialEndpoints: matching,
      ),
    );
    if (result == null || !mounted) return;
    await _saveProviderAndEndpoints(
      result,
      successFallback: 'Provider updated.',
    );
  }

  Future<void> _saveProviderAndEndpoints(
    ProviderFormResult result, {
    required String successFallback,
  }) async {
    final integrationType =
        result.config.publicSettings['integration_type']?.toString();
    final isDynamic = integrationType == 'dynamic_http_json' ||
        integrationType == 'dynamic_embed_template';

    if (!isDynamic && result.endpoints.isEmpty) {
      await _saveProvider(result.config, successFallback: successFallback);
      return;
    }

    setState(() => _pendingProviderId = result.config.id);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .upsertProviderBundle(
          config: result.config,
          endpoints: result.endpoints,
          disableObsoleteEndpoints: isDynamic,
        );
    if (!mounted) return;
    setState(() => _pendingProviderId = null);

    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      ref
          .read(streamingProviderRegistryProvider)
          .setEnabled(result.config.id, result.config.enabled);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(mutationState.successMessage ?? successFallback),
        ),
      );
    } else if (mutationState.error != null) {
      messenger?.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade800,
          content: Text(mutationState.error!.message),
        ),
      );
    }
  }

  Future<void> _toggleEnabled(AdminProviderConfig provider) async {
    final nextEnabled = !provider.enabled;
    if (!nextEnabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: DetailsColors.surface,
          title: const Text(
            'Disable Provider?',
            style: TextStyle(color: DetailsColors.primaryText),
          ),
          content: Text(
            'Disabling "${provider.name}" (${provider.id}) will prevent it from being selected for playback.',
            style: const TextStyle(color: DetailsColors.secondaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: DetailsColors.accent,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Disable'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final updated = AdminProviderConfig(
      id: provider.id,
      name: provider.name,
      description: provider.description,
      enabled: nextEnabled,
      supportedTypes: provider.supportedTypes,
      supportedFormats: provider.supportedFormats,
      publicSettings: provider.publicSettings,
      priority: provider.priority,
      lastHealthStatus: provider.lastHealthStatus,
      lastHealthCheckedAt: provider.lastHealthCheckedAt,
      lastError: provider.lastError,
    );
    final ok = await _saveProvider(
      updated,
      successFallback: nextEnabled ? 'Provider enabled.' : 'Provider disabled.',
    );
    if (ok && mounted) {
      ref
          .read(streamingProviderRegistryProvider)
          .setEnabled(provider.id, nextEnabled);
    }
  }

  Future<bool> _saveProvider(
    AdminProviderConfig config, {
    required String successFallback,
  }) async {
    setState(() => _pendingProviderId = config.id);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .upsertProviderConfig(config);
    if (!mounted) return ok;
    setState(() => _pendingProviderId = null);

    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(mutationState.successMessage ?? successFallback),
        ),
      );
    } else if (mutationState.error != null) {
      messenger?.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade800,
          content: Text(mutationState.error!.message),
        ),
      );
    }
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final providersAsync = ref.watch(adminProviderConfigsProvider);
    ref.watch(adminPlaybackEndpointsProvider(null));
    final mutationState = ref.watch(adminMutationControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Embed Providers',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Manage provider availability and selection priority (lower priority numbers are preferred first).',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                IconButton(
                  tooltip: 'Refresh providers',
                  onPressed: () => ref.invalidate(adminProviderConfigsProvider),
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: DetailsColors.secondaryText,
                  ),
                ),
                FilledButton.icon(
                  onPressed: providersAsync.isLoading || mutationState.isLoading
                      ? null
                      : () => _openCreateDialog(
                          providersAsync.value ?? const <AdminProviderConfig>[],
                        ),
                  style: FilledButton.styleFrom(
                    backgroundColor: DetailsColors.accent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Provider'),
                ),
              ],
            ),
          ],
        ),
        if (mutationState.error != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.shade900.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Colors.red.shade400.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Colors.redAccent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    mutationState.error!.message,
                    style: const TextStyle(color: DetailsColors.primaryText),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        providersAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading providers...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load embed providers.';
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: DetailsColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: DetailsColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: DetailsColors.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: const TextStyle(
                            color: DetailsColors.primaryText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () =>
                        ref.invalidate(adminProviderConfigsProvider),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (providers) {
            if (providers.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'No embed providers configured yet.',
                      style: TextStyle(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Add an authorized provider configuration to manage availability and priority.',
                      style: TextStyle(color: DetailsColors.secondaryText),
                    ),
                  ],
                ),
              );
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 740;
                return Column(
                  children: providers.map((provider) {
                    final isSavingThis =
                        mutationState.isLoading &&
                        _pendingProviderId == provider.id;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ProviderRowCard(
                        provider: provider,
                        isWide: isWide,
                        isBusy: mutationState.isLoading,
                        isSavingThis: isSavingThis,
                        onEdit: () => _openEditDialog(provider),
                        onToggleEnabled: () => _toggleEnabled(provider),
                      ),
                    );
                  }).toList(),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _ProviderRowCard extends StatelessWidget {
  const _ProviderRowCard({
    required this.provider,
    required this.isWide,
    required this.isBusy,
    required this.isSavingThis,
    required this.onEdit,
    required this.onToggleEnabled,
  });

  final AdminProviderConfig provider;
  final bool isWide;
  final bool isBusy;
  final bool isSavingThis;
  final VoidCallback onEdit;
  final VoidCallback onToggleEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = provider.enabled
        ? const Color(0xFF4ADE80)
        : DetailsColors.secondaryText;

    final statusChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: statusColor.withValues(alpha: 0.4)),
      ),
      child: Text(
        provider.enabled ? 'Enabled' : 'Disabled',
        style: theme.textTheme.labelSmall?.copyWith(
          color: statusColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    final priorityChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: DetailsColors.secondarySurface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Text(
        'Priority: ${provider.priority}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: DetailsColors.secondaryText,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              provider.name,
              style: theme.textTheme.titleSmall?.copyWith(
                color: DetailsColors.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '(${provider.id})',
              style: theme.textTheme.bodySmall?.copyWith(
                color: DetailsColors.secondaryText,
              ),
            ),
            statusChip,
            priorityChip,
            if (provider.publicSettings['integration_type'] != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: DetailsColors.secondarySurface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: Text(
                  provider.publicSettings['integration_type'].toString(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        if (provider.description.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            provider.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: DetailsColors.secondaryText,
            ),
          ),
        ],
        if (provider.supportedTypes.isNotEmpty ||
            provider.supportedFormats.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              if (provider.supportedTypes.isNotEmpty)
                Text(
                  'Types: ${provider.supportedTypes.join(', ')}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              if (provider.supportedFormats.isNotEmpty)
                Text(
                  'Formats: ${provider.supportedFormats.join(', ')}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
            ],
          ),
        ],
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: isBusy ? null : onEdit,
          style: OutlinedButton.styleFrom(
            foregroundColor: DetailsColors.primaryText,
            side: const BorderSide(color: DetailsColors.border),
          ),
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('Edit'),
        ),
        OutlinedButton.icon(
          onPressed: isBusy ? null : onToggleEnabled,
          style: OutlinedButton.styleFrom(
            foregroundColor: DetailsColors.primaryText,
            side: const BorderSide(color: DetailsColors.border),
          ),
          icon: isSavingThis
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  provider.enabled
                      ? Icons.pause_circle_outline_rounded
                      : Icons.play_circle_outline_rounded,
                  size: 16,
                ),
          label: Text(provider.enabled ? 'Disable' : 'Enable'),
        ),
      ],
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: DetailsColors.border),
      ),
      child: isWide
          ? Row(
              children: [
                Expanded(child: infoColumn),
                const SizedBox(width: 16),
                actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                infoColumn,
                const SizedBox(height: 12),
                actions,
              ],
            ),
    );
  }
}
