import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/result.dart';
import '../../../../shared/widgets/loading_placeholder.dart';
import '../../../../shared/widgets/media_card.dart';
import '../../../../shared/widgets/section_header.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import 'media_details_page.dart';

class DiscoveryPage extends ConsumerWidget {
  const DiscoveryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final feedAsync = ref.watch(discoveryFeedProvider);

    return RefreshIndicator(
      onRefresh: () => ref.refresh(discoveryFeedProvider.future),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar(
                floating: true,
                title: const Text('Discover'),
                actions: [
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () => ref.invalidate(discoveryFeedProvider),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              if (!config.hasTmdbKey)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Material(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondaryContainer,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'TMDB_API_KEY is not configured. AniList anime discovery works without a key; pass --dart-define=TMDB_API_KEY=... for movies and TV.',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondaryContainer,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ...feedAsync.when(
                loading: () => const [
                  SliverToBoxAdapter(
                    child: SectionHeader(title: 'Trending'),
                  ),
                  SliverToBoxAdapter(child: HorizontalSectionSkeleton()),
                  SliverToBoxAdapter(
                    child: SectionHeader(title: 'Popular Movies'),
                  ),
                  SliverToBoxAdapter(child: HorizontalSectionSkeleton()),
                  SliverToBoxAdapter(
                    child: SectionHeader(title: 'Popular TV Shows'),
                  ),
                  SliverToBoxAdapter(child: HorizontalSectionSkeleton()),
                  SliverToBoxAdapter(
                    child: SectionHeader(title: 'Popular Anime'),
                  ),
                  SliverToBoxAdapter(child: HorizontalSectionSkeleton()),
                ],
                error: (err, _) => [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.cloud_off, size: 48),
                            const SizedBox(height: 12),
                            Text('Failed to load discovery feed: $err'),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () =>
                                  ref.invalidate(discoveryFeedProvider),
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                data: (feed) => [
                  _DiscoverySectionSliver(
                    title: 'Trending',
                    result: feed.trending,
                    onRetry: () => ref.invalidate(discoveryFeedProvider),
                  ),
                  _DiscoverySectionSliver(
                    title: 'Popular Movies',
                    result: feed.popularMovies,
                    onRetry: () => ref.invalidate(discoveryFeedProvider),
                  ),
                  _DiscoverySectionSliver(
                    title: 'Popular TV Shows',
                    result: feed.popularTv,
                    onRetry: () => ref.invalidate(discoveryFeedProvider),
                  ),
                  _DiscoverySectionSliver(
                    title: 'Popular Anime',
                    result: feed.popularAnime,
                    onRetry: () => ref.invalidate(discoveryFeedProvider),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiscoverySectionSliver extends StatelessWidget {
  const _DiscoverySectionSliver({
    required this.title,
    required this.result,
    required this.onRetry,
  });

  final String title;
  final Result<PagedMediaResult> result;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: title,
            fromCache: result.valueOrNull?.fromCache ?? false,
          ),
          result.fold(
            onSuccess: (page) {
              if (page.items.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text('No items available.'),
                );
              }
              final width = MediaQuery.sizeOf(context).width;
              final cardWidth = width >= 900 ? 165.0 : 140.0;
              final listHeight = width >= 900 ? 280.0 : 250.0;

              return SizedBox(
                height: listHeight,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: page.items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final item = page.items[index];
                    return SizedBox(
                      width: cardWidth,
                      child: MediaCard(
                        item: item,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MediaDetailsPage(initialItem: item),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
            onFailure: (failure) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded),
                      const SizedBox(width: 12),
                      Expanded(child: Text(failure.message)),
                      TextButton(
                        onPressed: onRetry,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
