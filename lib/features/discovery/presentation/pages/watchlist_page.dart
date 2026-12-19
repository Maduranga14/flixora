import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../domain/media_item.dart';
import '../widgets/media_details_chrome.dart';
import 'media_details_page.dart';

/// Offline-first Watchlist page backed by Drift [watchlistStreamProvider].
class WatchlistPage extends ConsumerWidget {
  const WatchlistPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final watchlistAsync = ref.watch(watchlistStreamProvider);
    final theme = Theme.of(context);
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            backgroundColor: DetailsColors.background,
            title: const Text('Watchlist'),
          ),
          watchlistAsync.when(
            loading: () => const SliverFillRemaining(
              child: Center(
                child: CircularProgressIndicator(color: DetailsColors.accent),
              ),
            ),
            error: (err, _) => SliverFillRemaining(
              child: Center(
                child: Text(
                  'Unable to load watchlist: $err',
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
                          const Icon(
                            Icons.bookmark_border_rounded,
                            size: 48,
                            color: DetailsColors.secondaryText,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Your Watchlist is empty',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: DetailsColors.primaryText,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Save movies, TV shows, or anime from their details page.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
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
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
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
                                    tooltip: 'Remove from Watchlist',
                                    style: IconButton.styleFrom(
                                      backgroundColor: const Color(0xCC090B10),
                                      foregroundColor:
                                          DetailsColors.primaryText,
                                      minimumSize: const Size(30, 30),
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: () => ref
                                        .read(libraryRepositoryProvider)
                                        .removeWatchlistItem(entry.id),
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
