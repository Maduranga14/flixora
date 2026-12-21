import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';

/// Global Application Settings section for [AdminDashboardPage].
///
/// Manages `public.app_settings` via [adminAppSettingsProvider] and
/// [adminMutationControllerProvider].
class AdminSettingsSection extends ConsumerStatefulWidget {
  const AdminSettingsSection({super.key});

  @override
  ConsumerState<AdminSettingsSection> createState() =>
      _AdminSettingsSectionState();
}

class _AdminSettingsSectionState extends ConsumerState<AdminSettingsSection> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _pendingKey;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openCreateDialog(List<AppSettingEntry> existing) async {
    final existingKeys = existing.map((s) => s.key.toLowerCase()).toSet();
    final result = await showDialog<AppSettingEntry>(
      context: context,
      builder: (_) => _SettingFormDialog(existingKeys: existingKeys),
    );
    if (result == null || !mounted) return;
    await _saveSetting(result, successFallback: 'Application setting saved.');
  }

  Future<void> _openEditDialog(AppSettingEntry setting) async {
    final result = await showDialog<AppSettingEntry>(
      context: context,
      builder: (_) => _SettingFormDialog(initial: setting),
    );
    if (result == null || !mounted) return;
    await _saveSetting(result, successFallback: 'Application setting saved.');
  }

  Future<void> _saveSetting(
    AppSettingEntry setting, {
    required String successFallback,
  }) async {
    setState(() => _pendingKey = setting.key);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .upsertAppSetting(setting);
    if (!mounted) return;
    setState(() => _pendingKey = null);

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

  Future<void> _confirmAndDelete(AppSettingEntry setting) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: DetailsColors.surface,
        title: const Text(
          'Delete Setting?',
          style: TextStyle(color: DetailsColors.primaryText),
        ),
        content: Text(
          'Permanently delete setting "${setting.key}"?',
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

    setState(() => _pendingKey = setting.key);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .deleteAppSetting(setting.key);
    if (!mounted) return;
    setState(() => _pendingKey = null);

    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            mutationState.successMessage ?? 'Application setting deleted.',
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsAsync = ref.watch(adminAppSettingsProvider);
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
                  'App Settings',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Manage global JSON configuration entries. Never store secrets in app_settings.',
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
                  tooltip: 'Refresh settings',
                  onPressed: () => ref.invalidate(adminAppSettingsProvider),
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: DetailsColors.secondaryText,
                  ),
                ),
                FilledButton.icon(
                  onPressed:
                      settingsAsync.isLoading || mutationState.isLoading
                          ? null
                          : () => _openCreateDialog(
                              settingsAsync.value ?? const <AppSettingEntry>[],
                            ),
                  style: FilledButton.styleFrom(
                    backgroundColor: DetailsColors.accent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Setting'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _searchController,
          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          style: const TextStyle(color: DetailsColors.primaryText),
          decoration: InputDecoration(
            hintText: 'Search settings by key...',
            hintStyle: const TextStyle(color: DetailsColors.secondaryText),
            prefixIcon: const Icon(
              Icons.search_rounded,
              color: DetailsColors.secondaryText,
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(
                      Icons.clear_rounded,
                      color: DetailsColors.secondaryText,
                    ),
                  )
                : null,
            filled: true,
            fillColor: DetailsColors.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: DetailsColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: DetailsColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: DetailsColors.accent),
            ),
          ),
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
        settingsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading application settings...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load application settings.';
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
                    onPressed: () => ref.invalidate(adminAppSettingsProvider),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (settings) {
            final filtered = _query.isEmpty
                ? settings
                : settings
                      .where((s) => s.key.toLowerCase().contains(_query))
                      .toList();

            if (filtered.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: Text(
                  _query.isEmpty
                      ? 'No application settings configured yet.'
                      : 'No settings match "$_query".',
                  style: const TextStyle(color: DetailsColors.secondaryText),
                ),
              );
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 740;
                return Column(
                  children: filtered.map((setting) {
                    final isSavingThis =
                        mutationState.isLoading && _pendingKey == setting.key;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SettingRowCard(
                        setting: setting,
                        isWide: isWide,
                        isBusy: mutationState.isLoading,
                        isSavingThis: isSavingThis,
                        onEdit: () => _openEditDialog(setting),
                        onDelete: () => _confirmAndDelete(setting),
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

class _SettingRowCard extends StatelessWidget {
  const _SettingRowCard({
    required this.setting,
    required this.isWide,
    required this.isBusy,
    required this.isSavingThis,
    required this.onEdit,
    required this.onDelete,
  });

  final AppSettingEntry setting;
  final bool isWide;
  final bool isBusy;
  final bool isSavingThis;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(secret|token|password|api_key|private_key|credential)',
    caseSensitive: false,
  );

  dynamic _redactValue(dynamic value, {String? keyName}) {
    if (keyName != null && _sensitiveKeyPattern.hasMatch(keyName)) {
      return '***';
    }
    if (value is Map) {
      return value.map(
        (k, v) => MapEntry(
          k.toString(),
          _redactValue(v, keyName: k.toString()),
        ),
      );
    }
    if (value is List) {
      return value.map((item) => _redactValue(item)).toList();
    }
    return value;
  }

  String _formatDate(DateTime dt) {
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    return '${l.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibilityColor = setting.isPublic
        ? const Color(0xFF4ADE80)
        : DetailsColors.secondaryText;

    final redactedMap = _redactValue(
      setting.value,
      keyName: setting.key,
    );
    final previewJson = jsonEncode(redactedMap);

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              setting.key,
              style: theme.textTheme.titleSmall?.copyWith(
                color: DetailsColors.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: visibilityColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: visibilityColor.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                setting.isPublic ? 'Public' : 'Admin-only',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: visibilityColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (setting.updatedAt != null)
              Text(
                'Updated: ${_formatDate(setting.updatedAt!)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: DetailsColors.secondaryText,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          previewJson,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: DetailsColors.secondaryText,
            fontFamily: 'monospace',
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
          onPressed: isBusy ? null : onDelete,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.5)),
          ),
          icon: isSavingThis
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline_rounded, size: 16),
          label: const Text('Delete'),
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

class _SettingFormDialog extends StatefulWidget {
  const _SettingFormDialog({
    this.initial,
    this.existingKeys = const <String>{},
  });

  final AppSettingEntry? initial;
  final Set<String> existingKeys;

  @override
  State<_SettingFormDialog> createState() => _SettingFormDialogState();
}

class _SettingFormDialogState extends State<_SettingFormDialog> {
  static final RegExp _keyRegex = RegExp(r'^[a-z0-9][a-z0-9_.-]{0,63}$');

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _keyController;
  late final TextEditingController _valueController;
  late bool _isPublic;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _keyController = TextEditingController(text: initial?.key ?? '');
    _valueController = TextEditingController(
      text: initial != null
          ? const JsonEncoder.withIndent('  ').convert(initial.value)
          : '{\n  \n}',
    );
    _isPublic = initial?.isPublic ?? false;
  }

  @override
  void dispose() {
    _keyController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _parseJsonObject(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final parsedMap = _parseJsonObject(_valueController.text.trim())!;
    final result = AppSettingEntry(
      key: _keyController.text.trim(),
      value: parsedMap,
      isPublic: _isPublic,
    );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: DetailsColors.surface,
      title: Text(
        _isEditing ? 'Edit Setting' : 'Add Setting',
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
                  controller: _keyController,
                  enabled: !_isEditing,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Setting Key',
                    hintText: 'e.g. maintenance_mode',
                  ),
                  validator: (value) {
                    final v = value?.trim() ?? '';
                    if (v.isEmpty) return 'Setting key is required.';
                    if (!_keyRegex.hasMatch(v)) {
                      return 'Use 1–64 lowercase letters, digits, "_", ".", or "-".';
                    }
                    if (!_isEditing &&
                        widget.existingKeys.contains(v.toLowerCase())) {
                      return 'A setting with this key already exists.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _valueController,
                  maxLines: 6,
                  style: const TextStyle(
                    color: DetailsColors.primaryText,
                    fontFamily: 'monospace',
                    fontSize: 13,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Value (JSON Object)',
                    hintText: '{"enabled": false}',
                  ),
                  validator: (value) {
                    final raw = value?.trim() ?? '';
                    if (raw.isEmpty) return 'JSON value is required.';
                    if (_parseJsonObject(raw) == null) {
                      return 'Value must be a valid JSON object (e.g. {"enabled": true}).';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Public Setting',
                    style: TextStyle(color: DetailsColors.primaryText),
                  ),
                  subtitle: const Text(
                    'Public settings are readable by all users and guests. Never store secrets here.',
                    style: TextStyle(
                      color: DetailsColors.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                  value: _isPublic,
                  onChanged: (v) => setState(() => _isPublic = v),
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
          child: Text(_isEditing ? 'Save Changes' : 'Create Setting'),
        ),
      ],
    );
  }
}
