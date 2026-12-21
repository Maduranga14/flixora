import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/admin_dashboard_models.dart';
import '../providers/admin_dashboard_providers.dart';
import '../widgets/admin_audit_logs_section.dart';
import '../widgets/admin_endpoints_section.dart';
import '../widgets/admin_providers_section.dart';
import '../widgets/admin_secrets_section.dart';
import '../widgets/admin_settings_section.dart';
import '../widgets/admin_users_section.dart';

enum AdminSection {
  overview('Overview', Icons.dashboard_outlined),
  users('Users', Icons.people_outline_rounded),
  providers('Providers', Icons.extension_outlined),
  endpoints('Endpoints', Icons.link_rounded),
  secrets('Secrets', Icons.vpn_key_outlined),
  settings('Settings', Icons.tune_rounded),
  auditLogs('Audit Logs', Icons.history_rounded);

  const AdminSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Dedicated Flixora Admin Dashboard with client-side route guarding,
/// responsive navigation shell, and live Overview statistics.
///
/// Server-side RLS, RPCs, and Edge Functions remain the authoritative security
/// boundary. Returning to [UserDashboardPage] preserves the active session.
class AdminDashboardPage extends ConsumerStatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  ConsumerState<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends ConsumerState<AdminDashboardPage> {
  AdminSection _selectedSection = AdminSection.overview;
  String? _lastVerifiedAccountId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshRoleForCurrentAccount();
    });
  }

  void _refreshRoleForCurrentAccount() {
    if (!mounted) return;
    final account = ref.read(currentAuthAccountProvider);
    if (account.isGuest) return;
    if (_lastVerifiedAccountId == account.id) return;
    _lastVerifiedAccountId = account.id;
    ref.read(authRepositoryProvider).refreshAccountRole();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(activeAccountIdProvider, (prev, next) {
      if (prev != next) {
        _lastVerifiedAccountId = null;
        _refreshRoleForCurrentAccount();
      }
    });

    final authAsync = ref.watch(authStateStreamProvider);
    final account = ref.watch(currentAuthAccountProvider);
    final isAdmin = ref.watch(isAdminProvider);

    void returnToUserDashboard() {
      Navigator.of(context).maybePop();
    }

    if (authAsync.isLoading && !isAdmin) {
      return Scaffold(
        backgroundColor: DetailsColors.background,
        appBar: _buildAppBar(
          accountLabel: account.displayLabel,
          onBack: returnToUserDashboard,
        ),
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: DetailsColors.accent),
              SizedBox(height: 12),
              Text(
                'Verifying administrator access...',
                style: TextStyle(color: DetailsColors.secondaryText),
              ),
            ],
          ),
        ),
      );
    }

    if (authAsync.hasError || !isAdmin) {
      return Scaffold(
        backgroundColor: DetailsColors.background,
        appBar: _buildAppBar(
          accountLabel: account.displayLabel,
          onBack: returnToUserDashboard,
        ),
        body: _PermissionDeniedView(onBack: returnToUserDashboard),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 900;

    return Scaffold(
      backgroundColor: DetailsColors.background,
      appBar: _buildAppBar(
        accountLabel: account.email ?? account.displayLabel,
        onBack: returnToUserDashboard,
      ),
      body: isDesktop
          ? Row(
              children: [
                NavigationRail(
                  backgroundColor: DetailsColors.surface,
                  selectedIndex: _selectedSection.index,
                  onDestinationSelected: (idx) {
                    setState(() => _selectedSection = AdminSection.values[idx]);
                  },
                  labelType: NavigationRailLabelType.all,
                  selectedIconTheme: const IconThemeData(
                    color: DetailsColors.accent,
                  ),
                  selectedLabelTextStyle: const TextStyle(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                  unselectedIconTheme: const IconThemeData(
                    color: DetailsColors.secondaryText,
                  ),
                  unselectedLabelTextStyle: const TextStyle(
                    color: DetailsColors.secondaryText,
                  ),
                  destinations: AdminSection.values
                      .map(
                        (s) => NavigationRailDestination(
                          icon: Icon(s.icon),
                          label: Text(s.label),
                        ),
                      )
                      .toList(),
                ),
                const VerticalDivider(width: 1, color: DetailsColors.border),
                Expanded(
                  child: _SectionHost(section: _selectedSection),
                ),
              ],
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  color: DetailsColors.surface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: AdminSection.values.map((section) {
                        final selected = section == _selectedSection;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            avatar: Icon(
                              section.icon,
                              size: 16,
                              color: selected
                                  ? Colors.white
                                  : DetailsColors.secondaryText,
                            ),
                            label: Text(section.label),
                            selected: selected,
                            selectedColor: DetailsColors.accent,
                            backgroundColor: DetailsColors.secondarySurface,
                            labelStyle: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : DetailsColors.primaryText,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                            onSelected: (_) {
                              setState(() => _selectedSection = section);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const Divider(height: 1, color: DetailsColors.border),
                Expanded(
                  child: _SectionHost(section: _selectedSection),
                ),
              ],
            ),
    );
  }

  PreferredSizeWidget _buildAppBar({
    required String accountLabel,
    required VoidCallback onBack,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    final isCompact = width < 600;
    return AppBar(
      backgroundColor: DetailsColors.surface,
      foregroundColor: DetailsColors.primaryText,
      elevation: 0,
      automaticallyImplyLeading: false,
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: DetailsColors.accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.admin_panel_settings_rounded,
              color: DetailsColors.accent,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          const Flexible(
            child: Text(
              'Flixora Admin',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
          ),
          if (!isCompact) ...[
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                accountLabel,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: DetailsColors.secondaryText,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ],
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: OutlinedButton.icon(
            onPressed: onBack,
            style: OutlinedButton.styleFrom(
              foregroundColor: DetailsColors.primaryText,
              side: const BorderSide(color: DetailsColors.border),
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: Text(isCompact ? 'Back' : 'Back to User Dashboard'),
          ),
        ),
      ],
    );
  }
}

class _PermissionDeniedView extends StatelessWidget {
  const _PermissionDeniedView({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: DetailsColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: DetailsColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline_rounded,
                size: 44,
                color: DetailsColors.accent,
              ),
              const SizedBox(height: 12),
              Text(
                'Access Denied',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Administrator privileges are required to view this page.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: DetailsColors.secondaryText,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onBack,
                style: FilledButton.styleFrom(
                  backgroundColor: DetailsColors.accent,
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('Back to User Dashboard'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHost extends ConsumerWidget {
  const _SectionHost({required this.section});

  final AdminSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (section == AdminSection.overview)
              const _OverviewSection()
            else if (section == AdminSection.users)
              const AdminUsersSection()
            else if (section == AdminSection.providers)
              const AdminProvidersSection()
            else if (section == AdminSection.endpoints)
              const AdminEndpointsSection()
            else if (section == AdminSection.secrets)
              const AdminSecretsSection()
            else if (section == AdminSection.settings)
              const AdminSettingsSection()
            else if (section == AdminSection.auditLogs)
              const AdminAuditLogsSection(),
          ],
        ),
      ),
    );
  }
}

class _OverviewSection extends ConsumerWidget {
  const _OverviewSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(adminDashboardStatsProvider);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Platform Overview',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Refresh statistics',
              onPressed: () => ref.invalidate(adminDashboardStatsProvider),
              icon: const Icon(
                Icons.refresh_rounded,
                color: DetailsColors.secondaryText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        statsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: DetailsColors.accent),
                  SizedBox(height: 12),
                  Text(
                    'Loading platform statistics...',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ],
              ),
            ),
          ),
          error: (error, _) {
            final message = error is AdminFailure
                ? error.message
                : 'Unable to load platform statistics.';
            return Container(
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
                        ref.invalidate(adminDashboardStatsProvider),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            );
          },
          data: (stats) {
            final isEmpty =
                stats.totalUsers == 0 &&
                stats.totalProviders == 0 &&
                stats.totalEndpoints == 0 &&
                stats.auditLogCount == 0;

            final cards = [
              _AdminMetricCard(
                icon: Icons.people_outline_rounded,
                label: 'Total Users',
                value: '${stats.totalUsers}',
              ),
              _AdminMetricCard(
                icon: Icons.shield_outlined,
                label: 'Administrators',
                value: '${stats.adminCount}',
              ),
              _AdminMetricCard(
                icon: Icons.extension_outlined,
                label: 'Embed Providers',
                value: '${stats.totalProviders}',
                subtitle: '${stats.enabledProviders} enabled',
              ),
              _AdminMetricCard(
                icon: Icons.link_rounded,
                label: 'Authorized Endpoints',
                value: '${stats.totalEndpoints}',
                subtitle: '${stats.enabledEndpoints} enabled',
              ),
              _AdminMetricCard(
                icon: Icons.history_rounded,
                label: 'Audit Log Events',
                value: '${stats.auditLogCount}',
              ),
              const _AdminMetricCard(
                icon: Icons.health_and_safety_outlined,
                label: 'Automated Health Probing',
                value: 'Postponed',
                subtitle: 'Manual status only for initial release',
              ),
            ];

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: DetailsColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: DetailsColors.border),
                    ),
                    child: const Text(
                      'No users, providers, endpoints, or audit events recorded yet.',
                      style: TextStyle(color: DetailsColors.secondaryText),
                    ),
                  ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 900
                        ? 3
                        : (constraints.maxWidth >= 560 ? 2 : 1);
                    const spacing = 12.0;
                    final tileWidth =
                        (constraints.maxWidth - (spacing * (columns - 1))) /
                        columns;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: cards
                          .map((c) => SizedBox(width: tileWidth, child: c))
                          .toList(),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _AdminMetricCard extends StatelessWidget {
  const _AdminMetricCard({
    required this.icon,
    required this.label,
    required this.value,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: DetailsColors.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: DetailsColors.accent, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: DetailsColors.secondaryText,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
