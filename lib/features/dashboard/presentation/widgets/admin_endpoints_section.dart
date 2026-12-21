import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';

/// Authorized Playback Endpoint Management section for [AdminDashboardPage].
///
/// Manages `public.authorized_playback_endpoints` via
/// [adminPlaybackEndpointsProvider], [adminProviderConfigsProvider], and
/// [adminMutationControllerProvider]. Does not expose secret management or
/// postponed health-probing actions.
class AdminEndpointsSection extends ConsumerStatefulWidget {
  const AdminEndpointsSection({super.key});

  @override
  ConsumerState<AdminEndpointsSection> createState() =>
      _AdminEndpointsSectionState();
}

class _AdminEndpointsSectionState extends ConsumerState<AdminEndpointsSection> {
  String? _pendingEndpointId;

  Future<void> _openCreateDialog(
    List<AdminPlaybackEndpoint> existing,
    List<AdminProviderConfig> providers,
  ) async {
    if (providers.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Create an embed provider first before adding playback endpoints.',
          ),
        ),
      );
      return;
    }

    final existingIds = existing.map((e) => e.id.toLowerCase()).toSet();
    final result = await showDialog<AdminPlaybackEndpoint>(
      context: context,
      builder: (_) => _EndpointFormDialog(
        providers: providers,
        existingIds: existingIds,
      ),
    );
    if (result == null || !mounted) return;
    await _saveEndpoint(result, successFallback: 'Playback endpoint created.');
  }

  Future<void> _openEditDialog(
    AdminPlaybackEndpoint endpoint,
    List<AdminProviderConfig> providers,
  ) async {
    final result = await showDialog<AdminPlaybackEndpoint>(
      context: context,
      builder: (_) => _EndpointFormDialog(
        providers: providers,
        initial: endpoint,
      ),
    );
    if (result == null || !mounted) return;
    await _saveEndpoint(result, successFallback: 'Playback endpoint updated.');
  }

  Future<void> _toggleEnabled(AdminPlaybackEndpoint endpoint) async {
    final nextEnabled = !endpoint.enabled;
    if (!nextEnabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: DetailsColors.surface,
          title: const Text(
            'Disable Endpoint?',
            style: TextStyle(color: DetailsColors.primaryText),
          ),
          content: Text(
            'Disabling "${endpoint.id}" (${endpoint.providerId} · ${endpoint.contentType}) will prevent clients from using this playback endpoint.',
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

    final updated = AdminPlaybackEndpoint(
      id: endpoint.id,
      providerId: endpoint.providerId,
      contentType: endpoint.contentType,
      apiBaseUrl: endpoint.apiBaseUrl,
      embedUrlTemplate: endpoint.embedUrlTemplate,
      feedEndpoints: endpoint.feedEndpoints,
      licensePolicy: endpoint.licensePolicy,
      enabled: nextEnabled,
    );
    await _saveEndpoint(
      updated,
      successFallback: nextEnabled
          ? 'Playback endpoint enabled.'
          : 'Playback endpoint disabled.',
    );
  }

  Future<void> _saveEndpoint(
    AdminPlaybackEndpoint endpoint, {
    required String successFallback,
  }) async {
    setState(() => _pendingEndpointId = endpoint.id);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .upsertPlaybackEndpoint(endpoint);
    if (!mounted) return;
    setState(() => _pendingEndpointId = null);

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
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final endpointsAsync = ref.watch(adminPlaybackEndpointsProvider(null));
    final providersAsync = ref.watch(adminProviderConfigsProvider);
    final mutationState = ref.watch(adminMutationControllerProvider);

    final providers = providersAsync.value ?? const <AdminProviderConfig>[];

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
                  'Authorized Playback Endpoints',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Manage HTTPS-only playback and embed URL templates associated with configured providers.',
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
                  tooltip: 'Refresh endpoints',
                  onPressed: () {
                    ref.invalidate(adminPlaybackEndpointsProvider(null));
                    ref.invalidate(adminProviderConfigsProvider);
                  },
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: DetailsColors.secondaryText,
                  ),
                ),
                FilledButton.icon(
                  onPressed:
                      endpointsAsync.isLoading || mutationState.isLoading
                          ? null
                          : () => _openCreateDialog(
                              endpointsAsync.value ??
                                  const <AdminPlaybackEndpoint>[],
                              providers,
                            ),
                  style: FilledButton.styleFrom(
                    backgroundColor: DetailsColors.accent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Endpoint'),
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
        endpointsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading endpoints...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load authorized playback endpoints.';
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
                        ref.invalidate(adminPlaybackEndpointsProvider(null)),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (endpoints) {
            if (endpoints.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No authorized playback endpoints configured yet.',
                      style: TextStyle(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Add an HTTPS endpoint associated with an embed provider.',
                      style: TextStyle(color: DetailsColors.secondaryText),
                    ),
                  ],
                ),
              );
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 760;
                return Column(
                  children: endpoints.map((endpoint) {
                    final isSavingThis =
                        mutationState.isLoading &&
                        _pendingEndpointId == endpoint.id;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _EndpointRowCard(
                        endpoint: endpoint,
                        isWide: isWide,
                        isBusy: mutationState.isLoading,
                        isSavingThis: isSavingThis,
                        onEdit: () => _openEditDialog(endpoint, providers),
                        onToggleEnabled: () => _toggleEnabled(endpoint),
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

class _EndpointRowCard extends StatelessWidget {
  const _EndpointRowCard({
    required this.endpoint,
    required this.isWide,
    required this.isBusy,
    required this.isSavingThis,
    required this.onEdit,
    required this.onToggleEnabled,
  });

  final AdminPlaybackEndpoint endpoint;
  final bool isWide;
  final bool isBusy;
  final bool isSavingThis;
  final VoidCallback onEdit;
  final VoidCallback onToggleEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = endpoint.enabled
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
        endpoint.enabled ? 'Enabled' : 'Disabled',
        style: theme.textTheme.labelSmall?.copyWith(
          color: statusColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    final typeChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: DetailsColors.secondarySurface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Text(
        endpoint.contentType,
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
              endpoint.id,
              style: theme.textTheme.titleSmall?.copyWith(
                color: DetailsColors.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'Provider: ${endpoint.providerId}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: DetailsColors.secondaryText,
              ),
            ),
            typeChip,
            statusChip,
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'API Base: ${endpoint.apiBaseUrl}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: DetailsColors.secondaryText,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Embed Template: ${endpoint.embedUrlTemplate}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: DetailsColors.secondaryText,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'License Policy: ${endpoint.licensePolicy}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: DetailsColors.secondaryText,
          ),
        ),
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
                  endpoint.enabled
                      ? Icons.pause_circle_outline_rounded
                      : Icons.play_circle_outline_rounded,
                  size: 16,
                ),
          label: Text(endpoint.enabled ? 'Disable' : 'Enable'),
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

class _EndpointFormDialog extends StatefulWidget {
  const _EndpointFormDialog({
    required this.providers,
    this.initial,
    this.existingIds = const <String>{},
  });

  final List<AdminProviderConfig> providers;
  final AdminPlaybackEndpoint? initial;
  final Set<String> existingIds;

  @override
  State<_EndpointFormDialog> createState() => _EndpointFormDialogState();
}

class _EndpointFormDialogState extends State<_EndpointFormDialog> {
  static final RegExp _idRegex = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');
  static const List<String> _contentTypes = <String>['movie', 'tv', 'anime'];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _idController;
  late final TextEditingController _apiBaseController;
  late final TextEditingController _embedTemplateController;
  late final TextEditingController _licenseController;
  late String _selectedProviderId;
  late String _selectedContentType;
  late bool _enabled;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _idController = TextEditingController(text: initial?.id ?? '');
    _apiBaseController = TextEditingController(
      text: initial?.apiBaseUrl ?? '',
    );
    _embedTemplateController = TextEditingController(
      text: initial?.embedUrlTemplate ?? '',
    );
    _licenseController = TextEditingController(
      text: initial?.licensePolicy ?? 'explicit',
    );
    _selectedProviderId =
        initial?.providerId ??
        (widget.providers.isNotEmpty ? widget.providers.first.id : '');
    _selectedContentType = initial?.contentType ?? 'movie';
    _enabled = initial?.enabled ?? true;
  }

  @override
  void dispose() {
    _idController.dispose();
    _apiBaseController.dispose();
    _embedTemplateController.dispose();
    _licenseController.dispose();
    super.dispose();
  }

  String? _validateSafeHttpsUrl(String? raw, {required String label}) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '$label is required.';
    if (trimmed.contains(RegExp(r'\s')) || trimmed.contains('\\')) {
      return '$label contains invalid whitespace or backslash.';
    }
    if (!trimmed.toLowerCase().startsWith('https://')) {
      return '$label must use https://.';
    }
    final rest = trimmed.substring(8);
    final slashIdx = rest.indexOf('/');
    final queryIdx = rest.indexOf('?');
    final hashIdx = rest.indexOf('#');
    var endIdx = rest.length;
    for (final idx in <int>[slashIdx, queryIdx, hashIdx]) {
      if (idx != -1 && idx < endIdx) endIdx = idx;
    }
    final authority = rest.substring(0, endIdx);
    if (authority.isEmpty ||
        authority.contains('@') ||
        authority.contains('{') ||
        authority.contains('}') ||
        authority.contains('%')) {
      return '$label has an invalid or unsafe host.';
    }
    final lowerHost = authority.split(':').first.toLowerCase();
    if (lowerHost == 'localhost' ||
        lowerHost == '127.0.0.1' ||
        lowerHost.startsWith('10.') ||
        lowerHost.startsWith('192.168.') ||
        lowerHost.startsWith('169.254.') ||
        lowerHost.endsWith('.local') ||
        lowerHost.endsWith('.internal')) {
      return '$label cannot target internal or private hosts.';
    }
    return null;
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final initial = widget.initial;
    final result = AdminPlaybackEndpoint(
      id: _idController.text.trim(),
      providerId: _selectedProviderId.trim(),
      contentType: _selectedContentType,
      apiBaseUrl: _apiBaseController.text.trim(),
      embedUrlTemplate: _embedTemplateController.text.trim(),
      feedEndpoints: initial?.feedEndpoints ?? const <String, dynamic>{},
      licensePolicy: _licenseController.text.trim(),
      enabled: _enabled,
    );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final providerIds = widget.providers.map((p) => p.id).toList();
    if (_selectedProviderId.isNotEmpty &&
        !providerIds.contains(_selectedProviderId)) {
      providerIds.add(_selectedProviderId);
    }

    return AlertDialog(
      backgroundColor: DetailsColors.surface,
      title: Text(
        _isEditing ? 'Edit Endpoint' : 'Add Endpoint',
        style: const TextStyle(color: DetailsColors.primaryText),
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _idController,
                  enabled: !_isEditing,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Endpoint ID',
                    hintText: 'e.g. vidsrc_movie_v1',
                  ),
                  validator: (value) {
                    final v = value?.trim() ?? '';
                    if (v.isEmpty) return 'Endpoint ID is required.';
                    if (!_idRegex.hasMatch(v)) {
                      return 'Use 1–64 lowercase letters, digits, "_" or "-".';
                    }
                    if (!_isEditing &&
                        widget.existingIds.contains(v.toLowerCase())) {
                      return 'An endpoint with this ID already exists.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue:
                      _selectedProviderId.isEmpty ? null : _selectedProviderId,
                  dropdownColor: DetailsColors.surface,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(labelText: 'Provider'),
                  items: providerIds
                      .map(
                        (id) => DropdownMenuItem<String>(
                          value: id,
                          child: Text(id),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedProviderId = v);
                  },
                  validator: (v) =>
                      (v == null || v.isEmpty) ? 'Provider is required.' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _selectedContentType,
                  dropdownColor: DetailsColors.surface,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(labelText: 'Content Type'),
                  items: _contentTypes
                      .map(
                        (t) => DropdownMenuItem<String>(
                          value: t,
                          child: Text(t),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedContentType = v);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _apiBaseController,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'API Base URL',
                    hintText: 'https://provider.example/api',
                  ),
                  validator: (v) =>
                      _validateSafeHttpsUrl(v, label: 'API Base URL'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _embedTemplateController,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Embed URL Template',
                    hintText: 'https://provider.example/embed/{tmdb_id}',
                  ),
                  validator: (v) =>
                      _validateSafeHttpsUrl(v, label: 'Embed URL Template'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _licenseController,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'License Policy',
                    hintText: 'explicit',
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'License policy is required.'
                      : null,
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Enabled',
                    style: TextStyle(color: DetailsColors.primaryText),
                  ),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: DetailsColors.accent),
          onPressed: _submit,
          child: Text(_isEditing ? 'Save Changes' : 'Create Endpoint'),
        ),
      ],
    );
  }
}
