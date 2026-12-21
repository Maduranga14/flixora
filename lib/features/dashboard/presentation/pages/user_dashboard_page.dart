import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../../auth/presentation/pages/account_page.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../discovery/domain/media_item.dart';
import '../../../discovery/presentation/pages/media_details_page.dart';
import '../../../discovery/presentation/pages/watchlist_page.dart';
import '../../../discovery/presentation/providers/discovery_providers.dart';
import '../../../discovery/presentation/widgets/home_content_rail.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../../library/domain/library_models.dart';
import '../../../sync/domain/cloud_sync_port.dart';
import '../../domain/user_dashboard_models.dart';
import '../providers/user_dashboard_providers.dart';
import 'admin_dashboard_page.dart';

/// Dedicated full-page Standard User Dashboard aggregating profile, real
/// viewing statistics, Continue Watching, collections, history, and sync state.
///
/// Operates offline and in both Guest Mode and authenticated accounts.
class UserDashboardPage extends ConsumerWidget {
  const UserDashboardPage({super.key, this.onOpenAccount});

  final VoidCallback? onOpenAccount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(currentAuthAccountProvider);
    final stats = ref.watch(userDashboardStatsProvider);
    final watchlist =
        ref.watch(watchlistStreamProvider).value ?? const <WatchlistItem>[];
    final favourites =
        ref.watch(favouritesStreamProvider).value ?? const <FavouriteItem>[];
    final progressItems =
        ref.watch(watchHistoryStreamProvider).value ??
        const <WatchHistoryItem>[];
    final historyEvents =
        ref.watch(watchHistoryEventsStreamProvider).value ??
        const <WatchHistoryEvent>[];
    final pendingSyncCount = ref.watch(pendingSyncCountProvider).value ?? 0;
    final syncStatus =
        ref.watch(cloudSyncStatusProvider).value ?? const SyncStatusSnapshot();
    final prefs =
        ref.watch(accountPreferencesProvider).value ??
        const <String, dynamic>{};
    final isAdmin = ref.watch(isAdminProvider);

    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final horizontalPad = isDesktop ? 32.0 : 16.0;

    void openAdminDashboard() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const AdminDashboardPage()),
      );
    }

    void openAccountPage() {
      if (onOpenAccount != null) {
        onOpenAccount!();
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const AccountPage()),
      );
    }

    void openLibraryTab(LibraryTab tab) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => WatchlistPage(initialTab: tab)),
      );
    }

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  isDesktop ? 28 : 16,
                  horizontalPad,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: _WelcomeProfileCard(
                    displayName: account.displayLabel,
                    email: account.email,
                    isGuest: account.isGuest,
                    isAdmin: isAdmin,
                    onOpenAdminDashboard: isAdmin ? openAdminDashboard : null,
                    onAuthAction: account.isGuest
                        ? openAccountPage
                        : () => ref
                              .read(authControllerProvider.notifier)
                              .signOut(),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  24,
                  horizontalPad,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: _PersonalStatsSection(
                    stats: stats,
                    isDesktop: isDesktop,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ContinueWatchingRail(
                  items: progressItems,
                  onViewHistory: () => openLibraryTab(LibraryTab.history),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  26,
                  horizontalPad,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: _MyCollectionsSection(
                    watchlist: watchlist,
                    favourites: favourites,
                    onOpenWatchlist: () => openLibraryTab(LibraryTab.watchlist),
                    onOpenFavourites: () =>
                        openLibraryTab(LibraryTab.favourites),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  26,
                  horizontalPad,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: _RecentViewingHistorySection(
                    events: historyEvents,
                    onOpenFullHistory: () => openLibraryTab(LibraryTab.history),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  26,
                  horizontalPad,
                  40,
                ),
                sliver: SliverToBoxAdapter(
                  child: _AccountAndSyncSection(
                    isGuest: account.isGuest,
                    email: account.email,
                    syncEnabled: ref.watch(cloudSyncPortProvider).isEnabled,
                    syncStatus: syncStatus,
                    pendingCount: pendingSyncCount,
                    autoResumeEnabled:
                        (prefs['auto_resume_enabled'] as bool?) ?? true,
                    onSyncNow: () =>
                        ref.read(cloudSyncPortProvider).syncIfAvailable(),
                    onToggleAutoResume: (nextValue) async {
                      await ref
                          .read(libraryRepositoryProvider)
                          .upsertAccountPreferences(<String, dynamic>{
                            ...prefs,
                            'auto_resume_enabled': nextValue,
                          });
                      ref.invalidate(accountPreferencesProvider);
                    },
                    onOpenAccount: openAccountPage,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WelcomeProfileCard extends StatelessWidget {
  const _WelcomeProfileCard({
    required this.displayName,
    required this.email,
    required this.isGuest,
    required this.onAuthAction,
    this.isAdmin = false,
    this.onOpenAdminDashboard,
  });

  final String displayName;
  final String? email;
  final bool isGuest;
  final VoidCallback onAuthAction;
  final bool isAdmin;
  final VoidCallback? onOpenAdminDashboard;

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'F';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
    }
    return trimmed[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            DetailsColors.surface,
            DetailsColors.accent.withValues(alpha: 0.14),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 14,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: isGuest
                    ? DetailsColors.secondarySurface
                    : DetailsColors.accent.withValues(alpha: 0.28),
                child: Text(
                  _initials(displayName),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isGuest ? 'Welcome, Guest' : 'Welcome back, $displayName',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: DetailsColors.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isGuest
                              ? DetailsColors.secondarySurface
                              : const Color(0xFF4ADE80).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: isGuest
                                ? DetailsColors.border
                                : const Color(0xFF4ADE80).withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          isGuest ? 'Guest Mode (Local)' : 'Authenticated',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: isGuest
                                ? DetailsColors.secondaryText
                                : const Color(0xFF4ADE80),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (email != null && email!.isNotEmpty)
                        Text(
                          email!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: DetailsColors.secondaryText,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (isAdmin && onOpenAdminDashboard != null)
                FilledButton.icon(
                  onPressed: onOpenAdminDashboard,
                  style: FilledButton.styleFrom(
                    backgroundColor: DetailsColors.accent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 18,
                  ),
                  label: const Text('Open Admin Dashboard'),
                ),
              OutlinedButton.icon(
                onPressed: onAuthAction,
                style: OutlinedButton.styleFrom(
                  foregroundColor: DetailsColors.primaryText,
                  side: const BorderSide(color: DetailsColors.border),
                  backgroundColor: DetailsColors.surface,
                ),
                icon: Icon(
                  isGuest ? Icons.login_rounded : Icons.logout_rounded,
                  size: 18,
                ),
                label: Text(isGuest ? 'Sign In' : 'Sign Out'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PersonalStatsSection extends StatelessWidget {
  const _PersonalStatsSection({required this.stats, required this.isDesktop});

  final UserDashboardStats stats;
  final bool isDesktop;

  String _formatDate(DateTime dt) {
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    return '${l.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final cards = [
      _StatTile(
        icon: Icons.movie_outlined,
        label: 'Movies Watched',
        value: '${stats.moviesWatched}',
      ),
      _StatTile(
        icon: Icons.tv_rounded,
        label: 'Episodes Watched',
        value: '${stats.episodesWatched}',
      ),
      _StatTile(
        icon: Icons.schedule_rounded,
        label: 'Total Watch Time',
        value: ContinueWatchingRail.formatDurationCompact(
          stats.totalWatchSeconds,
        ),
      ),
      _StatTile(
        icon: Icons.bookmark_outline_rounded,
        label: 'Watchlist',
        value: '${stats.watchlistCount}',
      ),
      _StatTile(
        icon: Icons.favorite_border_rounded,
        label: 'Favourites',
        value: '${stats.favouritesCount}',
      ),
      _StatTile(
        icon: Icons.insights_rounded,
        label: 'Viewing Activity',
        value: '${stats.totalSessionsCount} sessions',
        subtitle: stats.lastActivityAt != null
            ? 'Last: ${_formatDate(stats.lastActivityAt!)}'
            : 'No sessions yet',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'Personal Statistics'),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 960
                ? 3
                : (constraints.maxWidth >= 560 ? 2 : 1);
            const spacing = 12.0;
            final tileWidth =
                (constraints.maxWidth - (spacing * (columns - 1))) / columns;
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
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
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
            child: Icon(icon, color: const Color(0xFFB5A3FF), size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w700,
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

class _MyCollectionsSection extends StatelessWidget {
  const _MyCollectionsSection({
    required this.watchlist,
    required this.favourites,
    required this.onOpenWatchlist,
    required this.onOpenFavourites,
  });

  final List<WatchlistItem> watchlist;
  final List<FavouriteItem> favourites;
  final VoidCallback onOpenWatchlist;
  final VoidCallback onOpenFavourites;

  @override
  Widget build(BuildContext context) {
    final activeWl = watchlist.where((e) => e.deletedAt == null).toList();
    final activeFav = favourites.where((e) => e.deletedAt == null).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'My Collections'),
        const SizedBox(height: 12),
        _CollectionRailCard(
          title: 'Watchlist (${activeWl.length})',
          emptyMessage: 'Your Watchlist is empty. Save titles to watch later.',
          actionLabel: 'Open Watchlist',
          onOpenAll: onOpenWatchlist,
          items: activeWl
              .take(10)
              .map(
                (w) => MediaItem(
                  externalId: w.externalId,
                  provider: w.provider,
                  mediaType: w.mediaType,
                  title: w.title,
                  posterUrl: w.posterUrl,
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 14),
        _CollectionRailCard(
          title: 'Favourites (${activeFav.length})',
          emptyMessage: 'No Favourites yet. Heart titles from their details page.',
          actionLabel: 'Open Favourites',
          onOpenAll: onOpenFavourites,
          items: activeFav
              .take(10)
              .map(
                (f) => MediaItem(
                  externalId: f.externalId,
                  provider: f.provider,
                  mediaType: f.mediaType,
                  title: f.title,
                  posterUrl: f.posterUrl,
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _CollectionRailCard extends StatelessWidget {
  const _CollectionRailCard({
    required this.title,
    required this.emptyMessage,
    required this.actionLabel,
    required this.onOpenAll,
    required this.items,
  });

  final String title;
  final String emptyMessage;
  final String actionLabel;
  final VoidCallback onOpenAll;
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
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
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: onOpenAll,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB5A3FF),
                ),
                child: Text(actionLabel),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Text(
              emptyMessage,
              style: const TextStyle(
                color: DetailsColors.secondaryText,
                fontSize: 13,
              ),
            )
          else
            SizedBox(
              height: 170,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return SizedBox(
                    width: 100,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MediaDetailsPage(initialItem: item),
                          ),
                        );
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: MediaPoster(
                                imageUrl: item.posterUrl,
                                provider: item.provider,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: DetailsColors.primaryText,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _RecentViewingHistorySection extends StatelessWidget {
  const _RecentViewingHistorySection({
    required this.events,
    required this.onOpenFullHistory,
  });

  final List<WatchHistoryEvent> events;
  final VoidCallback onOpenFullHistory;

  String _formatDate(DateTime dt) {
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '${l.year}-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final recent = events.take(5).toList();
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailsSectionTitle(
          title: 'Recent Viewing History',
          trailing: TextButton(
            onPressed: onOpenFullHistory,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB5A3FF),
            ),
            child: const Text('Full History'),
          ),
        ),
        const SizedBox(height: 12),
        if (recent.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: DetailsColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: DetailsColors.border),
            ),
            child: const Text(
              'No viewing sessions recorded yet.',
              style: TextStyle(
                color: DetailsColors.secondaryText,
                fontSize: 13,
              ),
            ),
          )
        else
          Column(
            children: recent.map((evt) {
              final ep =
                  (evt.seasonNumber != null && evt.episodeNumber != null)
                  ? 'S${evt.seasonNumber} E${evt.episodeNumber}'
                  : evt.mediaType.name.toUpperCase();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MediaDetailsPage(
                          initialItem: MediaItem(
                            externalId: evt.externalId,
                            provider: evt.provider,
                            mediaType: evt.mediaType,
                            title: evt.title,
                          ),
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: DetailsColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: DetailsColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          size: 18,
                          color: DetailsColors.secondaryText,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                evt.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: DetailsColors.primaryText,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  ep,
                                  _formatDate(evt.watchedAt),
                                  if (evt.durationWatchedSeconds > 0)
                                    ContinueWatchingRail.formatDurationCompact(
                                      evt.durationWatchedSeconds,
                                    ),
                                ].join(' • '),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: DetailsColors.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: DetailsColors.secondaryText,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
      ],
    );
  }
}

class _AccountAndSyncSection extends StatelessWidget {
  const _AccountAndSyncSection({
    required this.isGuest,
    required this.email,
    required this.syncEnabled,
    required this.syncStatus,
    required this.pendingCount,
    required this.autoResumeEnabled,
    required this.onSyncNow,
    required this.onToggleAutoResume,
    required this.onOpenAccount,
  });

  final bool isGuest;
  final String? email;
  final bool syncEnabled;
  final SyncStatusSnapshot syncStatus;
  final int pendingCount;
  final bool autoResumeEnabled;
  final VoidCallback onSyncNow;
  final ValueChanged<bool> onToggleAutoResume;
  final VoidCallback onOpenAccount;

  String _formatDateTime(DateTime dt) {
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '${l.year}-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final String statusLabel;
    if (isGuest) {
      statusLabel = 'Local only (Guest Mode)';
    } else if (!syncEnabled) {
      statusLabel = 'Cloud sync unavailable';
    } else if (syncStatus.isSyncing) {
      statusLabel = 'Synchronizing…';
    } else if (syncStatus.lastError != null) {
      statusLabel = 'Attention needed (${syncStatus.lastError})';
    } else if (pendingCount > 0) {
      statusLabel = 'Pending upload ($pendingCount)';
    } else {
      statusLabel = 'Up to date';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'Account & Synchronization'),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cloud Sync: $statusLabel',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: DetailsColors.primaryText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (!isGuest) 'Pending changes: $pendingCount',
                            if (syncStatus.lastSuccessfulSyncAt != null)
                              'Last synced: ${_formatDateTime(syncStatus.lastSuccessfulSyncAt!)}',
                            if (isGuest)
                              'Sign in on Account page to enable cloud backup.',
                          ].join(' • '),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: DetailsColors.secondaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isGuest && syncEnabled)
                    FilledButton.icon(
                      onPressed: syncStatus.isSyncing ? null : onSyncNow,
                      style: FilledButton.styleFrom(
                        backgroundColor: DetailsColors.accent,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('Sync Now'),
                    )
                  else
                    TextButton(
                      onPressed: onOpenAccount,
                      child: Text(isGuest ? 'Sign In' : 'Account'),
                    ),
                ],
              ),
              const Divider(height: 24, color: DetailsColors.border),
              Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Auto-resume playback',
                    style: TextStyle(
                      color: DetailsColors.primaryText,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: const Text(
                    'Resume movies and episodes from your last saved position',
                    style: TextStyle(
                      color: DetailsColors.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                  value: autoResumeEnabled,
                  activeThumbColor: DetailsColors.accent,
                  onChanged: onToggleAutoResume,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
