import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';

/// User Management section for [AdminDashboardPage].
///
/// Reuses [adminUsersProvider] (`admin_list_users`) and
/// [adminMutationControllerProvider] (`admin_set_user_role`).
class AdminUsersSection extends ConsumerStatefulWidget {
  const AdminUsersSection({super.key});

  @override
  ConsumerState<AdminUsersSection> createState() => _AdminUsersSectionState();
}

class _AdminUsersSectionState extends ConsumerState<AdminUsersSection> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  String _debouncedQuery = '';
  String? _pendingUserId;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      final trimmed = raw.trim();
      if (trimmed != _debouncedQuery) {
        setState(() => _debouncedQuery = trimmed);
      }
    });
    setState(() {});
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    if (_debouncedQuery.isNotEmpty) {
      setState(() => _debouncedQuery = '');
    } else {
      setState(() {});
    }
  }

  Future<void> _confirmAndSetRole(AdminUserSummary user) async {
    final targetRole = user.isAdmin ? 'user' : 'admin';
    final label = user.displayName ?? user.email ?? user.userId;
    final actionVerb = user.isAdmin ? 'Demote to User' : 'Promote to Admin';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: DetailsColors.surface,
          title: const Text(
            'Confirm Role Change',
            style: TextStyle(color: DetailsColors.primaryText),
          ),
          content: Text(
            'Change role for $label from "${user.role}" to "$targetRole"?',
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
              child: Text(actionVerb),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() => _pendingUserId = user.userId);
    final ok = await ref
        .read(adminMutationControllerProvider.notifier)
        .setUserRole(targetUserId: user.userId, role: targetRole);

    if (!mounted) return;
    setState(() => _pendingUserId = null);

    final mutationState = ref.read(adminMutationControllerProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            mutationState.successMessage ?? 'User role updated.',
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
    final usersAsync = ref.watch(adminUsersProvider(_debouncedQuery));
    final statsAsync = ref.watch(adminDashboardStatsProvider);
    final mutationState = ref.watch(adminMutationControllerProvider);
    final currentAccount = ref.watch(currentAuthAccountProvider);

    final totalCount = statsAsync.value?.totalUsers ?? usersAsync.value?.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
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
                      'User Management',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (totalCount != null)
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
                          '$totalCount total',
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
                  'Search registered accounts and manage administrator roles.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ],
            ),
            IconButton(
              tooltip: 'Refresh users',
              onPressed: () {
                ref.invalidate(adminUsersProvider(_debouncedQuery));
                ref.invalidate(adminDashboardStatsProvider);
              },
              icon: const Icon(
                Icons.refresh_rounded,
                color: DetailsColors.secondaryText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _searchController,
          onChanged: _onSearchChanged,
          style: const TextStyle(color: DetailsColors.primaryText),
          decoration: InputDecoration(
            hintText: 'Search by email or display name...',
            hintStyle: const TextStyle(color: DetailsColors.secondaryText),
            prefixIcon: const Icon(
              Icons.search_rounded,
              color: DetailsColors.secondaryText,
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: _clearSearch,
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
        usersAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading users...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load users.';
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
                        ref.invalidate(adminUsersProvider(_debouncedQuery)),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (users) {
            if (users.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: Text(
                  _debouncedQuery.isEmpty
                      ? 'No registered users found.'
                      : 'No users match "$_debouncedQuery".',
                  style: const TextStyle(color: DetailsColors.secondaryText),
                ),
              );
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                return Column(
                  children: users.map((user) {
                    final isSelf = user.userId == currentAccount.id;
                    final isSavingThis =
                        mutationState.isLoading && _pendingUserId == user.userId;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _UserRowCard(
                        user: user,
                        isSelf: isSelf,
                        isWide: isWide,
                        isBusy: mutationState.isLoading,
                        isSavingThis: isSavingThis,
                        onToggleRole: () => _confirmAndSetRole(user),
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

class _UserRowCard extends StatelessWidget {
  const _UserRowCard({
    required this.user,
    required this.isSelf,
    required this.isWide,
    required this.isBusy,
    required this.isSavingThis,
    required this.onToggleRole,
  });

  final AdminUserSummary user;
  final bool isSelf;
  final bool isWide;
  final bool isBusy;
  final bool isSavingThis;
  final VoidCallback onToggleRole;

  String _formatDate(DateTime dt) {
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    return '${l.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = user.displayName ?? user.email ?? user.userId;

    final roleBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: user.isAdmin
            ? DetailsColors.accent.withValues(alpha: 0.18)
            : DetailsColors.secondarySurface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: user.isAdmin
              ? DetailsColors.accent.withValues(alpha: 0.5)
              : DetailsColors.border,
        ),
      ),
      child: Text(
        user.role,
        style: theme.textTheme.labelSmall?.copyWith(
          color: user.isAdmin ? DetailsColors.accent : DetailsColors.secondaryText,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    final actionButton = OutlinedButton.icon(
      onPressed: isBusy ? null : onToggleRole,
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
              user.isAdmin
                  ? Icons.person_outline_rounded
                  : Icons.admin_panel_settings_outlined,
              size: 16,
            ),
      label: Text(user.isAdmin ? 'Demote to User' : 'Promote to Admin'),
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
              name,
              style: theme.textTheme.titleSmall?.copyWith(
                color: DetailsColors.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            roleBadge,
            if (isSelf)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: DetailsColors.secondarySurface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'You',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ),
          ],
        ),
        if (user.email != null) ...[
          const SizedBox(height: 3),
          Text(
            user.email!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: DetailsColors.secondaryText,
            ),
          ),
        ],
        if (user.createdAt != null || user.lastSignInAt != null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (user.createdAt != null)
                Text(
                  'Joined: ${_formatDate(user.createdAt!)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
              if (user.lastSignInAt != null)
                Text(
                  'Last sign-in: ${_formatDate(user.lastSignInAt!)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
            ],
          ),
        ],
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
                actionButton,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                infoColumn,
                const SizedBox(height: 12),
                actionButton,
              ],
            ),
    );
  }
}
