import 'package:flutter/material.dart';

import '../../../../core/errors/result.dart';
import '../../../../shared/widgets/loading_placeholder.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../../library/domain/library_models.dart';
import '../../../library/domain/playback_progress_policy.dart';
import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import '../pages/media_details_page.dart';
import '../pages/watchlist_page.dart';
import 'media_details_chrome.dart';

/// Horizontal discovery rail with hover-animated poster cards and View All.
class HomeContentRail extends StatelessWidget {
  const HomeContentRail({
    super.key,
    required this.title,
    required this.result,
    required this.onRetry,
    this.onViewAll,
  });

  final String title;
  final Result<PagedMediaResult> result;
  final VoidCallback onRetry;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;
    final horizontalPad = isDesktop ? 32.0 : 16.0;
    final cardWidth = isDesktop ? 164.0 : 136.0;
    final railHeight = isDesktop ? 298.0 : 258.0;

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad),
            child: DetailsSectionTitle(
              title: title,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (result.valueOrNull?.fromCache ?? false)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        'Cached',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: DetailsColors.secondaryText),
                      ),
                    ),
                  if (onViewAll != null)
                    TextButton(
                      onPressed: onViewAll,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFB5A3FF),
                      ),
                      child: const Text('View All'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          result.fold(
            onSuccess: (page) {
              if (page.items.isEmpty) {
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalPad,
                    vertical: 12,
                  ),
                  child: const Text(
                    'No titles available.',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                );
              }
              return SizedBox(
                height: railHeight,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                  itemCount: page.items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, index) => _HomePosterTile(
                    item: page.items[index],
                    width: cardWidth,
                  ),
                ),
              );
            },
            onFailure: (failure) => Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPad,
                vertical: 8,
              ),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      color: DetailsColors.secondaryText,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        failure.message,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: DetailsColors.secondaryText),
                      ),
                    ),
                    TextButton(onPressed: onRetry, child: const Text('Retry')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Loading skeleton section matching [HomeContentRail] proportions.
class HomeRailSkeleton extends StatelessWidget {
  const HomeRailSkeleton({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: isDesktop ? 32 : 16),
            child: DetailsSectionTitle(title: title),
          ),
          const SizedBox(height: 14),
          const HorizontalSectionSkeleton(),
        ],
      ),
    );
  }
}

/// Real Continue Watching rail backed by Drift [WatchHistoryItem]s.
class ContinueWatchingRail extends StatelessWidget {
  const ContinueWatchingRail({
    super.key,
    required this.items,
    this.onViewHistory,
  });

  final List<WatchHistoryItem> items;
  final VoidCallback? onViewHistory;

  static String formatDurationCompact(int totalSeconds) {
    if (totalSeconds <= 0) return '0m';
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    if (hours > 0) {
      return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
    }
    if (minutes > 0) return '${minutes}m';
    return '${totalSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final active = items.where(shouldShowInContinueWatching).toList();
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;
    final horizontalPad = isDesktop ? 32.0 : 16.0;
    final theme = Theme.of(context);

    void openHistory() {
      if (onViewHistory != null) {
        onViewHistory!();
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const WatchlistPage(initialTab: LibraryTab.history),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad),
            child: DetailsSectionTitle(
              title: 'Continue Watching',
              trailing: TextButton(
                onPressed: openHistory,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB5A3FF),
                ),
                child: const Text('View History'),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (active.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPad),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: const Text(
                  'No unfinished titles right now. Start watching a movie, series, or anime to resume here.',
                  style: TextStyle(
                    color: DetailsColors.secondaryText,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                itemCount: active.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final entry = active[index];
                  final hasDuration = entry.durationSeconds > 0;
                  final progress = hasDuration
                      ? (entry.positionSeconds / entry.durationSeconds).clamp(
                          0.0,
                          1.0,
                        )
                      : 0.0;
                  final percentLabel = hasDuration
                      ? '${(progress * 100).round()}%'
                      : null;
                  final durationLabel = hasDuration
                      ? '${formatDurationCompact(entry.positionSeconds)} / '
                          '${formatDurationCompact(entry.durationSeconds)} • '
                          '${formatDurationCompact((entry.durationSeconds - entry.positionSeconds).clamp(0, entry.durationSeconds))} left'
                      : '${formatDurationCompact(entry.positionSeconds)} watched';
                  final episodeLabel =
                      (entry.seasonNumber != null &&
                          entry.episodeNumber != null)
                      ? 'S${entry.seasonNumber} E${entry.episodeNumber}'
                      : entry.mediaType.name.toUpperCase();
                  final mediaItem = MediaItem(
                    externalId: entry.externalId,
                    provider: entry.provider,
                    mediaType: entry.mediaType,
                    title: entry.title,
                  );

                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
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
                    child: Container(
                      width: 280,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: DetailsColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: DetailsColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                              IconButton(
                                tooltip: 'Details',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          MediaDetailsPage(initialItem: mediaItem),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.info_outline_rounded,
                                  color: DetailsColors.secondaryText,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.play_circle_filled_rounded,
                                color: DetailsColors.accent,
                                size: 22,
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Text(
                                episodeLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: DetailsColors.secondaryText,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (percentLabel != null) ...[
                                const Text(
                                  ' • ',
                                  style: TextStyle(
                                    color: DetailsColors.secondaryText,
                                    fontSize: 11,
                                  ),
                                ),
                                Text(
                                  percentLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: const Color(0xFFB5A3FF),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            durationLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: DetailsColors.secondaryText,
                              fontSize: 11,
                            ),
                          ),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 4,
                              color: DetailsColors.accent,
                              backgroundColor: DetailsColors.secondarySurface,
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

/// Real Watchlist highlights rail backed by Drift [WatchlistItem]s.
class WatchlistHighlightsRail extends StatelessWidget {
  const WatchlistHighlightsRail({super.key, required this.items});

  final List<WatchlistItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;
    final horizontalPad = isDesktop ? 36.0 : 16.0;
    final cardWidth = isDesktop ? 164.0 : 136.0;
    final railHeight = isDesktop ? 298.0 : 258.0;

    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad),
            child: const DetailsSectionTitle(title: 'Your Watchlist'),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: railHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: horizontalPad),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = items[index];
                return _HomePosterTile(
                  item: MediaItem(
                    externalId: entry.externalId,
                    provider: entry.provider,
                    mediaType: entry.mediaType,
                    title: entry.title,
                    posterUrl: entry.posterUrl,
                  ),
                  width: cardWidth,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HomePosterTile extends StatefulWidget {
  const _HomePosterTile({required this.item, required this.width});

  final MediaItem item;
  final double width;

  @override
  State<_HomePosterTile> createState() => _HomePosterTileState();
}

class _HomePosterTileState extends State<_HomePosterTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MediaDetailsPage(initialItem: item),
            ),
          );
        },
        child: SizedBox(
          width: widget.width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedScale(
                scale: _hovered ? 1.03 : 1.0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _hovered
                          ? DetailsColors.accent
                          : DetailsColors.border,
                      width: _hovered ? 1.5 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      MediaPoster(
                        imageUrl: item.posterUrl,
                        provider: item.provider,
                      ),
                      if (_hovered)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.45, 1.0],
                                colors: [Color(0x00090B10), Color(0xE6090B10)],
                              ),
                            ),
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  'View Details',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: const Color(0xFFC5B6FF),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (item.rating != null)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xCC090B10),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '★ ${item.rating!.toStringAsFixed(1)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.primaryText,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  if (item.releaseYear != null) '${item.releaseYear}',
                  item.mediaType.name.toUpperCase(),
                ].join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: DetailsColors.secondaryText,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
