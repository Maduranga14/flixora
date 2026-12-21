import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';

/// Provider Secret Management section for [AdminDashboardPage].
///
/// Writes and deletes provider credentials exclusively through the
/// `admin-provider-secret` Edge Function via [adminMutationControllerProvider].
/// Never reads `provider_secrets` directly, never caches or logs secret values,
/// and never displays saved secret values.
class AdminSecretsSection extends ConsumerStatefulWidget {
  const AdminSecretsSection({super.key});

  @override
  ConsumerState<AdminSecretsSection> createState() =>
      _AdminSecretsSectionState();
}

class _AdminSecretsSectionState extends ConsumerState<AdminSecretsSection> {
  final _formKey = GlobalKey<FormState>();
  final _keyController = TextEditingController(text: 'api_key');
  final _valueController = TextEditingController();

  String? _selectedProviderId;
  bool _obscureValue = true;

  @override
  void dispose() {
    _keyController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _saveSecret(String providerId) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final key = _keyController.text.trim();
    final value = _valueController.text.trim();

    // Clear secret input immediately after capturing it for submission so it
    // is not retained in widget state longer than necessary.
    _valueController.clear();
    setState(() => _obscureValue = true);

    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .upsertProviderSecret(
          providerId: providerId,
          credentials: <String, String>{key: value},
        );

    if (!mounted) return;
    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            mutationState.successMessage ?? 'Provider credentials updated.',
          ),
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

  Future<void> _confirmAndDeleteSecret(String providerId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: DetailsColors.surface,
        title: const Text(
          'Delete Provider Credentials?',
          style: TextStyle(color: DetailsColors.primaryText),
        ),
        content: Text(
          'This will remove all stored credentials for "$providerId". Playback or feeds relying on those credentials will stop working until new credentials are saved.',
          style: const TextStyle(color: DetailsColors.secondaryText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: DetailsColors.accent),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .deleteProviderSecret(providerId);

    if (!mounted) return;
    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            mutationState.successMessage ?? 'Provider credentials deleted.',
          ),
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

  _SecretAuditSummary _deriveAuditSummary(
    String providerId,
    List<AuditLogEntry> logs,
  ) {
    for (final entry in logs) {
      if (entry.targetTable == 'provider_secrets' &&
          entry.targetId == providerId) {
        if (entry.action == 'UPSERT_SECRET') {
          final rawKeys = entry.metadata['keys'];
          final keys = rawKeys is List
              ? rawKeys.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
              : const <String>[];
          return _SecretAuditSummary(
            status: _SecretConfigStatus.configured,
            keyNames: keys,
          );
        }
        if (entry.action == 'DELETE_SECRET') {
          return const _SecretAuditSummary(
            status: _SecretConfigStatus.notConfigured,
          );
        }
      }
    }
    return const _SecretAuditSummary(status: _SecretConfigStatus.unknown);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final providersAsync = ref.watch(adminProviderConfigsProvider);
    final auditAsync = ref.watch(adminAuditLogsProvider);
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
                  'Provider Secrets',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Write-only credential management via server-side Edge Function. Saved secret values are never readable by clients.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ],
            ),
            IconButton(
              tooltip: 'Refresh secret status',
              onPressed: () {
                ref.invalidate(adminProviderConfigsProvider);
                ref.invalidate(adminAuditLogsProvider);
              },
              icon: const Icon(
                Icons.refresh_rounded,
                color: DetailsColors.secondaryText,
              ),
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
                : 'Unable to load providers.';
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
                child: const Text(
                  'No embed providers configured yet. Add a provider first before storing credentials.',
                  style: TextStyle(color: DetailsColors.secondaryText),
                ),
              );
            }

            final validIds = providers.map((p) => p.id).toSet();
            final activeProviderId =
                (_selectedProviderId != null &&
                        validIds.contains(_selectedProviderId))
                    ? _selectedProviderId!
                    : providers.first.id;

            final auditSummary = _deriveAuditSummary(
              activeProviderId,
              auditAsync.value ?? const <AuditLogEntry>[],
            );

            return Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: DetailsColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: DetailsColors.border),
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: activeProviderId,
                      isExpanded: true,
                      dropdownColor: DetailsColors.surface,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'Select Provider',
                      ),
                      items: providers
                          .map(
                            (p) => DropdownMenuItem<String>(
                              value: p.id,
                              child: Text(
                                '${p.name} (${p.id})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: mutationState.isLoading
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => _selectedProviderId = value);
                              }
                            },
                    ),
                    const SizedBox(height: 14),
                    _SecretStatusBanner(summary: auditSummary),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: _keyController,
                      enabled: !mutationState.isLoading,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'Secret Key / Name',
                        hintText: 'e.g. api_key',
                      ),
                      validator: (v) {
                        final trimmed = v?.trim() ?? '';
                        if (trimmed.isEmpty) {
                          return 'Secret key name is required.';
                        }
                        if (trimmed.contains(RegExp(r'\s'))) {
                          return 'Secret key cannot contain whitespace.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _valueController,
                      enabled: !mutationState.isLoading,
                      obscureText: _obscureValue,
                      enableSuggestions: false,
                      autocorrect: false,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: InputDecoration(
                        labelText: 'Secret Value',
                        hintText: 'Enter credential value',
                        suffixIcon: IconButton(
                          tooltip:
                              _obscureValue ? 'Show secret' : 'Hide secret',
                          onPressed: () {
                            setState(() => _obscureValue = !_obscureValue);
                          },
                          icon: Icon(
                            _obscureValue
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: DetailsColors.secondaryText,
                          ),
                        ),
                      ),
                      validator: (v) {
                        if ((v?.trim() ?? '').isEmpty) {
                          return 'Secret value is required.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: mutationState.isLoading
                              ? null
                              : () => _saveSecret(activeProviderId),
                          style: FilledButton.styleFrom(
                            backgroundColor: DetailsColors.accent,
                            foregroundColor: Colors.white,
                          ),
                          icon: mutationState.isLoading
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save_outlined, size: 18),
                          label: const Text('Save Secret'),
                        ),
                        OutlinedButton.icon(
                          onPressed: mutationState.isLoading
                              ? null
                              : () =>
                                  _confirmAndDeleteSecret(activeProviderId),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: BorderSide(
                              color: Colors.redAccent.withValues(alpha: 0.5),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          label: const Text('Delete Credentials'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

enum _SecretConfigStatus { configured, notConfigured, unknown }

class _SecretAuditSummary {
  const _SecretAuditSummary({
    required this.status,
    this.keyNames = const <String>[],
  });

  final _SecretConfigStatus status;
  final List<String> keyNames;
}

class _SecretStatusBanner extends StatelessWidget {
  const _SecretStatusBanner({required this.summary});

  final _SecretAuditSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (label, color, icon) = switch (summary.status) {
      _SecretConfigStatus.configured => (
        'Configured (write-only)',
        const Color(0xFF4ADE80),
        Icons.verified_user_outlined,
      ),
      _SecretConfigStatus.notConfigured => (
        'Not configured',
        DetailsColors.secondaryText,
        Icons.no_encryption_gmailerrorred_outlined,
      ),
      _SecretConfigStatus.unknown => (
        'Status unknown (write-only)',
        DetailsColors.secondaryText,
        Icons.lock_outline_rounded,
      ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DetailsColors.secondarySurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (summary.keyNames.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Configured keys: ${summary.keyNames.join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: DetailsColors.secondaryText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
