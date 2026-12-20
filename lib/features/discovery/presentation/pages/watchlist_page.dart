import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../../library/domain/library_models.dart';
import '../../../library/domain/playback_progress_policy.dart';
import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import '../widgets/home_content_rail.dart';
import '../widgets/media_details_chrome.dart';
import 'media_details_page.dart';

enum LibraryTab { watchlist, favourites, history }

/// Offline-first Library page backed by Drift [watchlistStreamProvider],
/// [favouritesStreamProvider], [watchHistoryStreamProvider], and
/// [watchHistoryEventsStreamProvider].
class WatchlistPage extends ConsumerStatefulWidget {
  const WatchlistPage({super.key, this.initialTab = LibraryTab.watchlist});

  final LibraryTab initialTab;

  @override
  ConsumerState<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends ConsumerState<WatchlistPage> {
  late LibraryTab _activeTab;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
  }

  @override
  Widget build(BuildContext context) {
    final isWatchlist = _activeTab == LibraryTab.watchlist;
    final isHistory = _activeTab == LibraryTab.history;
    final watchlistAsync = ref.watch(watchlistStreamProvider);
    final favouritesAsync = ref.watch(favouritesStreamProvider);
    final theme = Theme.of(context);
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;

    final entriesAsync = isWatchlist
        ? watchlistAsync.whenData(
            (items) => items
                .map(
                  (e) => _LibraryCardItem(
                    id: e.id,
                    externalId: e.externalId,
                    provider: e.provider,
                    mediaType: e.mediaType,
                    title: e.title,
                    posterUrl: e.posterUrl,
                  ),
                )
                .toList(),
          )
        : favouritesAsync.whenData(
            (items) => items
                .map(
                  (e) => _LibraryCardItem(
                    id: e.id,
                    externalId: e.externalId,
                    provider: e.provider,
                    mediaType: e.mediaType,
                    title: e.title,
                    posterUrl: e.posterUrl,
                  ),
                )
                .toList(),
          );

    final pageTitle = switch (_activeTab) {
      LibraryTab.watchlist => 'Watchlist',
      LibraryTab.favourites => 'Favourites',
      LibraryTab.history => 'Watch History',
    };

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            backgroundColor: DetailsColors.background,
            title: Text(pageTitle),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: SegmentedButton<LibraryTab>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    backgroundColor: DetailsColors.surface,
                    selectedBackgroundColor: DetailsColors.accent.withValues(
                      alpha: 0.24,
                    ),
                    selectedForegroundColor: DetailsColors.primaryText,
                    foregroundColor: DetailsColors.secondaryText,
                    side: const BorderSide(color: DetailsColors.border),
                  ),
                  segments: const [
                    ButtonSegment<LibraryTab>(
                      value: LibraryTab.watchlist,
                      icon: Icon(Icons.bookmark_rounded, size: 16),
                      label: Text('Watchlist'),
                    ),
                    ButtonSegment<LibraryTab>(
                      value: LibraryTab.favourites,
                      icon: Icon(Icons.favorite_rounded, size: 16),
                      label: Text('Favourites'),
                    ),
                    ButtonSegment<LibraryTab>(
                      value: LibraryTab.history,
                      icon: Icon(Icons.history_rounded, size: 16),
                      label: Text('History'),
                    ),
                  ],
                  selected: <LibraryTab>{_activeTab},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      setState(() => _activeTab = selection.first);
                    }
                  },
                ),
              ),
            ],
          ),
          if (isHistory)
            _WatchHistorySliverBody(isDesktop: isDesktop)
          else
            entriesAsync.when(
              loading: () => const SliverFillRemaining(
                child: Center(
                  child: CircularProgressIndicator(color: DetailsColors.accent),
                ),
              ),
              error: (err, _) => SliverFillRemaining(
                child: Center(
                  child: Text(
                    'Unable to load ${isWatchlist ? 'watchlist' : 'favourites'}: $err',
                    style: const TextStyle(color: DetailsColors.secondaryText),
                  ),
                ),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isWatchlist
                                  ? Icons.bookmark_border_rounded
                                  : Icons.favorite_border_rounded,
                              size: 48,
                              color: DetailsColors.secondaryText,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              isWatchlist
                                  ? 'Your Watchlist is empty'
                                  : 'No Favourites yet',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: DetailsColors.primaryText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isWatchlist
                                  ? 'Save movies, TV shows, or anime from their details page.'
                                  : 'Mark movies, TV shows, or anime as favourites from their details page.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: DetailsColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return SliverPadding(
                  padding: EdgeInsets.all(isDesktop ? 32 : 16),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 175,
                          mainAxisSpacing: 16,
                          crossAxisSpacing: 16,
                          childAspectRatio: 0.58,
                        ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final entry = items[index];
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => MediaDetailsPage(
                                initialItem: MediaItem(
                                  externalId: entry.externalId,
                                  provider: entry.provider,
                                  mediaType: entry.mediaType,
                                  title: entry.title,
                                  posterUrl: entry.posterUrl,
                                ),
                              ),
                            ),
                          );
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Stack(
                                children: [
                                  Container(
                                    width: double.infinity,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: DetailsColors.border,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: MediaPoster(
                                      imageUrl: entry.posterUrl,
                                      provider: entry.provider,
                                    ),
                                  ),
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: IconButton.filled(
                                      tooltip: isWatchlist
                                          ? 'Remove from Watchlist'
                                          : 'Remove from Favourites',
                                      style: IconButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xCC090B10,
                                        ),
                                        foregroundColor:
                                            DetailsColors.primaryText,
                                        minimumSize: const Size(30, 30),
                                        padding: EdgeInsets.zero,
                                      ),
                                      onPressed: () {
                                        final repo = ref.read(
                                          libraryRepositoryProvider,
                                        );
                                        if (isWatchlist) {
                                          repo.removeWatchlistItem(entry.id);
                                        } else {
                                          repo.removeFavouriteItem(entry.id);
                                        }
                                      },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: DetailsColors.primaryText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              entry.mediaType.name.toUpperCase(),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.secondaryText,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      );
                    }, childCount: items.length),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _WatchHistorySliverBody extends ConsumerWidget {
  const _WatchHistorySliverBody({required this.isDesktop});

  final bool isDesktop;

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }

  String _episodeOrTypeLabel(
    MediaType mediaType,
    int? seasonNumber,
    int? episodeNumber,
  ) {
    if (seasonNumber != null && episodeNumber != null) {
      return 'S$seasonNumber E$episodeNumber';
    }
    return mediaType.name.toUpperCase();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progressAsync = ref.watch(watchHistoryStreamProvider);
    final eventsAsync = ref.watch(watchHistoryEventsStreamProvider);
    final theme = Theme.of(context);

    if (progressAsync.isLoading && eventsAsync.isLoading) {
      return const SliverFillRemaining(
        child: Center(
          child: CircularProgressIndicator(color: DetailsColors.accent),
        ),
      );
    }

    if (progressAsync.hasError && eventsAsync.hasError) {
      return SliverFillRemaining(
        child: Center(
          child: Text(
            'Unable to load watch history: ${progressAsync.error}',
            style: const TextStyle(color: DetailsColors.secondaryText),
          ),
        ),
      );
    }

    final progressItems = (progressAsync.value ?? const <WatchHistoryItem>[])
        .where((i) => i.deletedAt == null)
        .toList();
    final eventItems = eventsAsync.value ?? const <WatchHistoryEvent>[];

    if (progressItems.isEmpty && eventItems.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.history_rounded,
                  size: 48,
                  color: DetailsColors.secondaryText,
                ),
                const SizedBox(height: 12),
                Text(
                  'No Watch History yet',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: DetailsColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Your playback progress and completed viewing sessions will appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: DetailsColors.secondaryText),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: EdgeInsets.all(isDesktop ? 32 : 16),
      sliver: SliverList(
        delegate: SliverChildListDelegate([
          if (progressItems.isNotEmpty) ...[
            const DetailsSectionTitle(title: 'Playback Progress'),
            const SizedBox(height: 12),
            ...progressItems.map((entry) {
              final hasDuration = entry.durationSeconds > 0;
              final completed =
                  entry.completed ||
                  isPlaybackCompleted(
                    positionSeconds: entry.positionSeconds,
                    durationSeconds: entry.durationSeconds,
                  );
              final progress = completed
                  ? 1.0
                  : (hasDuration
                        ? (entry.positionSeconds / entry.durationSeconds).clamp(
                            0.0,
                            1.0,
                          )
                        : 0.0);
              final percentLabel = completed
                  ? 'Completed'
                  : (hasDuration ? '${(progress * 100).round()}%' : null);
              final durationLabel = hasDuration
                  ? '${ContinueWatchingRail.formatDurationCompact(entry.positionSeconds)} / '
                        '${ContinueWatchingRail.formatDurationCompact(entry.durationSeconds)}'
                  : '${ContinueWatchingRail.formatDurationCompact(entry.positionSeconds)} watched';
              final mediaItem = MediaItem(
                externalId: entry.externalId,
                provider: entry.provider,
                mediaType: entry.mediaType,
                title: entry.title,
              );

              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MediaDetailsPage(initialItem: mediaItem),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: DetailsColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: DetailsColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: DetailsColors.primaryText,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (!completed && entry.positionSeconds > 0)
                              TextButton.icon(
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => PlaybackPage(
                                        item: mediaItem,
                                        seasonNumber: entry.seasonNumber,
                                        episodeNumber: entry.episodeNumber,
                                        startPosition: Duration(
                                          seconds: entry.positionSeconds,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                                label: const Text('Resume'),
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFFB5A3FF),
                                ),
                              ),
                            IconButton(
                              tooltip: 'Remove from Watch History',
                              onPressed: () => ref
                                  .read(libraryRepositoryProvider)
                                  .removeWatchHistoryItem(entry.id),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
                                color: DetailsColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              _episodeOrTypeLabel(
                                entry.mediaType,
                                entry.seasonNumber,
                                entry.episodeNumber,
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.secondaryText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (percentLabel != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: completed
                                      ? const Color(
                                          0xFF4ADE80,
                                        ).withValues(alpha: 0.14)
                                      : DetailsColors.accent.withValues(
                                          alpha: 0.18,
                                        ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  percentLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: completed
                                        ? const Color(0xFF4ADE80)
                                        : const Color(0xFFB5A3FF),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            Text(
                              durationLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.secondaryText,
                              ),
                            ),
                            Text(
                              '• Updated ${_formatDate(entry.updatedAt)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 4,
                            color: completed
                                ? const Color(0xFF4ADE80)
                                : DetailsColors.accent,
                            backgroundColor: DetailsColors.secondarySurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 24),
          ],
          if (eventItems.isNotEmpty) ...[
            const DetailsSectionTitle(title: 'Viewing Sessions'),
            const SizedBox(height: 12),
            ...eventItems.map((evt) {
              final mediaItem = MediaItem(
                externalId: evt.externalId,
                provider: evt.provider,
                mediaType: evt.mediaType,
                title: evt.title,
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MediaDetailsPage(initialItem: mediaItem),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: DetailsColors.secondarySurface.withValues(
                        alpha: 0.6,
                      ),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: DetailsColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.play_lesson_outlined,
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
                                  _episodeOrTypeLabel(
                                    evt.mediaType,
                                    evt.seasonNumber,
                                    evt.episodeNumber,
                                  ),
                                  'Watched ${_formatDate(evt.watchedAt)}',
                                  if (evt.durationWatchedSeconds > 0)
                                    '${ContinueWatchingRail.formatDurationCompact(evt.durationWatchedSeconds)} session',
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
            }),
          ],
        ]),
      ),
    );
  }
}

class _LibraryCardItem {
  const _LibraryCardItem({
    required this.id,
    required this.externalId,
    required this.provider,
    required this.mediaType,
    required this.title,
    required this.posterUrl,
  });

  final String id;
  final String externalId;
  final MetadataProviderId provider;
  final MediaType mediaType;
  final String title;
  final String? posterUrl;
}
