import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';

/// Read-only Audit Logs Viewer for [AdminDashboardPage].
///
/// Queries `public.audit_logs` via [adminAuditLogsPageProvider] using
/// `limit`/`offset` pagination. Never modifies or deletes audit records and
/// recursively redacts sensitive metadata keys before rendering.
class AdminAuditLogsSection extends ConsumerStatefulWidget {
  const AdminAuditLogsSection({super.key, this.pageSize = 25});

  final int pageSize;

  @override
  ConsumerState<AdminAuditLogsSection> createState() =>
      _AdminAuditLogsSectionState();
}

class _AdminAuditLogsSectionState extends ConsumerState<AdminAuditLogsSection> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedAction = 'all';
  String _selectedTable = 'all';
  int _page = 0;

  static const List<String> _knownActions = <String>[
    'all',
    'INSERT',
    'UPDATE',
    'DELETE',
    'UPSERT_SECRET',
    'DELETE_SECRET',
    'TEST_PROVIDER',
  ];

  static const List<String> _knownTables = <String>[
    'all',
    'provider_configs',
    'authorized_playback_endpoints',
    'provider_secrets',
    'user_roles',
    'app_settings',
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasActiveFilters =>
      _searchQuery.isNotEmpty ||
      _selectedAction != 'all' ||
      _selectedTable != 'all';

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedAction = 'all';
      _selectedTable = 'all';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pageArgs = (limit: widget.pageSize, offset: _page * widget.pageSize);
    final logsAsync = ref.watch(adminAuditLogsPageProvider(pageArgs));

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
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Audit Logs',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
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
                        'Read-only',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: DetailsColors.secondaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Immutable server-side record of administrative actions.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ],
            ),
            IconButton(
              tooltip: 'Refresh audit logs',
              onPressed: () =>
                  ref.invalidate(adminAuditLogsPageProvider(pageArgs)),
              icon: const Icon(
                Icons.refresh_rounded,
                color: DetailsColors.secondaryText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final searchField = TextField(
              controller: _searchController,
              onChanged: (v) =>
                  setState(() => _searchQuery = v.trim().toLowerCase()),
              style: const TextStyle(color: DetailsColors.primaryText),
              decoration: InputDecoration(
                hintText: 'Search action, table, target, or actor...',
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
                          setState(() => _searchQuery = '');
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
            );

            final actionDropdown = DropdownButtonFormField<String>(
              initialValue: _selectedAction,
              isExpanded: true,
              dropdownColor: DetailsColors.surface,
              style: const TextStyle(color: DetailsColors.primaryText),
              decoration: InputDecoration(
                labelText: 'Action',
                filled: true,
                fillColor: DetailsColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: DetailsColors.border),
                ),
              ),
              items: _knownActions
                  .map(
                    (a) => DropdownMenuItem<String>(
                      value: a,
                      child: Text(
                        a == 'all' ? 'All Actions' : a,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedAction = v);
              },
            );

            final tableDropdown = DropdownButtonFormField<String>(
              initialValue: _selectedTable,
              isExpanded: true,
              dropdownColor: DetailsColors.surface,
              style: const TextStyle(color: DetailsColors.primaryText),
              decoration: InputDecoration(
                labelText: 'Target Table',
                filled: true,
                fillColor: DetailsColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: DetailsColors.border),
                ),
              ),
              items: _knownTables
                  .map(
                    (t) => DropdownMenuItem<String>(
                      value: t,
                      child: Text(
                        t == 'all' ? 'All Tables' : t,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedTable = v);
              },
            );

            if (isWide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(flex: 3, child: searchField),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: actionDropdown),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: tableDropdown),
                    ],
                  ),
                  if (_hasActiveFilters) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                      label: const Text('Clear Filters'),
                    ),
                  ],
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                searchField,
                const SizedBox(height: 10),
                actionDropdown,
                const SizedBox(height: 10),
                tableDropdown,
                if (_hasActiveFilters) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: _clearFilters,
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: const Text('Clear Filters'),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        logsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading audit logs...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load audit logs.';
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
                        ref.invalidate(adminAuditLogsPageProvider(pageArgs)),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (logs) {
            final filtered = logs.where((entry) {
              if (_selectedAction != 'all' && entry.action != _selectedAction) {
                return false;
              }
              if (_selectedTable != 'all' &&
                  entry.targetTable != _selectedTable) {
                return false;
              }
              if (_searchQuery.isNotEmpty) {
                final haystack = <String>[
                  entry.action,
                  entry.targetTable,
                  entry.targetId,
                  entry.actorId ?? '',
                ].join(' ').toLowerCase();
                if (!haystack.contains(_searchQuery)) return false;
              }
              return true;
            }).toList();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (filtered.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: DetailsColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: DetailsColors.border),
                    ),
                    child: Text(
                      _hasActiveFilters
                          ? 'No audit logs match the current filters on this page.'
                          : 'No audit log entries found.',
                      style: const TextStyle(
                        color: DetailsColors.secondaryText,
                      ),
                    ),
                  )
                else
                  ...filtered.map(
                    (entry) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _AuditLogCard(entry: entry),
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Page ${_page + 1} (${logs.length} loaded)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: DetailsColors.secondaryText,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _page > 0
                              ? () => setState(() => _page--)
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                          label: const Text('Previous'),
                        ),
                        OutlinedButton.icon(
                          onPressed: logs.length >= widget.pageSize
                              ? () => setState(() => _page++)
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded, size: 18),
                          label: const Text('Next'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _AuditLogCard extends StatefulWidget {
  const _AuditLogCard({required this.entry});

  final AuditLogEntry entry;

  @override
  State<_AuditLogCard> createState() => _AuditLogCardState();
}

class _AuditLogCardState extends State<_AuditLogCard> {
  bool _expanded = false;

  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(secret|token|password|api_key|private_key|credential|authorization|cookie)',
    caseSensitive: false,
  );

  dynamic _redactMetadata(dynamic value, {String? keyName}) {
    if (keyName != null && _sensitiveKeyPattern.hasMatch(keyName)) {
      return '***';
    }
    if (value is Map) {
      return value.map(
        (k, v) => MapEntry(
          k.toString(),
          _redactMetadata(v, keyName: k.toString()),
        ),
      );
    }
    if (value is List) {
      return value.map((item) => _redactMetadata(item)).toList();
    }
    return value;
  }

  String _formatTimestamp(DateTime dt) {
    final l = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final hasMetadata = entry.metadata.isNotEmpty;
    final redactedMeta = hasMetadata
        ? const JsonEncoder.withIndent('  ').convert(
            _redactMetadata(entry.metadata),
          )
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: DetailsColors.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: DetailsColors.accent.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  entry.action,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${entry.targetTable} · ${entry.targetId}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                'Actor: ${entry.actorId ?? 'System / Service'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: DetailsColors.secondaryText,
                ),
              ),
              if (entry.createdAt != null)
                Text(
                  _formatTimestamp(entry.createdAt!),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
            ],
          ),
          if (hasMetadata) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
              ),
              label: Text(_expanded ? 'Hide Metadata' : 'Show Metadata'),
            ),
            if (_expanded && redactedMeta != null) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: DetailsColors.secondarySurface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: SelectableText(
                  redactedMeta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
