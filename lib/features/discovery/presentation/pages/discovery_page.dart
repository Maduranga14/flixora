import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/result.dart';
import '../../../library/domain/library_models.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import '../widgets/home_content_rail.dart';
import '../widgets/home_hero_carousel.dart';
import '../widgets/media_details_chrome.dart';

enum DiscoveryCategory { all, movies, tv, anime }

class DiscoveryPage extends ConsumerWidget {
  const DiscoveryPage({
    super.key,
    this.category = DiscoveryCategory.all,
    this.onOpenSearch,
    this.onSelectCategory,
  });

  final DiscoveryCategory category;
  final VoidCallback? onOpenSearch;
  final ValueChanged<DiscoveryCategory>? onSelectCategory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final feedAsync = ref.watch(discoveryFeedProvider);
    final historyAsync = category == DiscoveryCategory.all
        ? ref.watch(watchHistoryStreamProvider)
        : null;
    final watchlistAsync = category == DiscoveryCategory.all
        ? ref.watch(watchlistStreamProvider)
        : null;
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final useTopNav = width >= 600;
    final theme = Theme.of(context);

    final pageTitle = switch (category) {
      DiscoveryCategory.all => 'Discover',
      DiscoveryCategory.movies => 'Movies',
      DiscoveryCategory.tv => 'TV Shows',
      DiscoveryCategory.anime => 'Anime',
    };

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: RefreshIndicator(
        color: DetailsColors.accent,
        onRefresh: () => ref.refresh(discoveryFeedProvider.future),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1680),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (!useTopNav)
                  SliverAppBar(
                    floating: true,
                    backgroundColor: DetailsColors.background.withValues(
                      alpha: 0.94,
                    ),
                    surfaceTintColor: Colors.transparent,
                    titleSpacing: 16,
                    title: Text(
                      pageTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    actions: [
                      if (onOpenSearch != null)
                        IconButton(
                          tooltip: 'Search',
                          onPressed: onOpenSearch,
                          icon: const Icon(
                            Icons.search_rounded,
                            color: DetailsColors.secondaryText,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: () => ref.invalidate(discoveryFeedProvider),
                        icon: const Icon(
                          Icons.refresh_rounded,
                          color: DetailsColors.secondaryText,
                        ),
                      ),
                    ],
                  ),
                if (!config.hasTmdbKey && category != DiscoveryCategory.anime)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        isDesktop ? 32 : 16,
                        8,
                        isDesktop ? 32 : 16,
                        4,
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: DetailsColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: DetailsColors.border),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              color: Color(0xFFB5A3FF),
                              size: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'TMDB_API_KEY is not configured. AniList anime discovery works without a key; pass --dart-define=TMDB_API_KEY=... for movies and TV.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: DetailsColors.secondaryText,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ...feedAsync.when(
                  loading: () => const [
                    SliverToBoxAdapter(
                      child: HomeRailSkeleton(title: 'Trending'),
                    ),
                    SliverToBoxAdapter(
                      child: HomeRailSkeleton(title: 'Popular Movies'),
                    ),
                    SliverToBoxAdapter(
                      child: HomeRailSkeleton(title: 'Popular TV Shows'),
                    ),
                    SliverToBoxAdapter(
                      child: HomeRailSkeleton(title: 'Popular Anime'),
                    ),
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
                              const Icon(
                                Icons.cloud_off_rounded,
                                size: 48,
                                color: DetailsColors.secondaryText,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Failed to load discovery feed: $err',
                                style: const TextStyle(
                                  color: DetailsColors.secondaryText,
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: () =>
                                    ref.invalidate(discoveryFeedProvider),
                                style: FilledButton.styleFrom(
                                  backgroundColor: DetailsColors.accent,
                                  foregroundColor: DetailsColors.primaryText,
                                ),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  data: (feed) {
                    final heroItems = _selectHeroItems(feed, category);
                    final historyItems =
                        historyAsync?.value ?? const <WatchHistoryItem>[];
                    final watchlistItems =
                        watchlistAsync?.value ?? const <WatchlistItem>[];

                    return [
                      if (heroItems.isNotEmpty)
                        SliverToBoxAdapter(
                          child: HomeHeroCarousel(items: heroItems),
                        ),
                      if (category == DiscoveryCategory.all &&
                          historyItems.isNotEmpty)
                        SliverToBoxAdapter(
                          child: ContinueWatchingRail(items: historyItems),
                        ),
                      ..._buildRailsForCategory(
                        ref: ref,
                        feed: feed,
                        category: category,
                      ),
                      if (category == DiscoveryCategory.all &&
                          watchlistItems.isNotEmpty)
                        SliverToBoxAdapter(
                          child: WatchlistHighlightsRail(items: watchlistItems),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 36)),
                    ];
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<MediaItem> _selectHeroItems(
    DiscoveryFeedState feed,
    DiscoveryCategory cat,
  ) {
    final pool = switch (cat) {
      DiscoveryCategory.all => feed.trending.valueOrNull?.items ?? const [],
      DiscoveryCategory.movies =>
        feed.popularMovies.valueOrNull?.items ?? const [],
      DiscoveryCategory.tv => feed.popularTv.valueOrNull?.items ?? const [],
      DiscoveryCategory.anime =>
        feed.trendingAnime.valueOrNull?.items ??
            feed.popularAnime.valueOrNull?.items ??
            const [],
    };
    final withBackdrop = pool
        .where((i) => i.backdropUrl != null && i.backdropUrl!.isNotEmpty)
        .take(5)
        .toList();
    if (withBackdrop.isNotEmpty) return withBackdrop;
    return pool.take(5).toList();
  }

  List<Widget> _buildRailsForCategory({
    required WidgetRef ref,
    required DiscoveryFeedState feed,
    required DiscoveryCategory category,
  }) {
    void retry() => ref.invalidate(discoveryFeedProvider);

    switch (category) {
      case DiscoveryCategory.all:
        return [
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Trending Now',
              result: feed.trending,
              onRetry: retry,
            ),
          ),
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular Movies',
              result: feed.popularMovies,
              onRetry: retry,
              onViewAll: onSelectCategory == null
                  ? null
                  : () => onSelectCategory!(DiscoveryCategory.movies),
            ),
          ),
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular TV Shows',
              result: feed.popularTv,
              onRetry: retry,
              onViewAll: onSelectCategory == null
                  ? null
                  : () => onSelectCategory!(DiscoveryCategory.tv),
            ),
          ),
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Trending Anime',
              result: feed.trendingAnime,
              onRetry: retry,
              onViewAll: onSelectCategory == null
                  ? null
                  : () => onSelectCategory!(DiscoveryCategory.anime),
            ),
          ),
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular Anime',
              result: feed.popularAnime,
              onRetry: retry,
              onViewAll: onSelectCategory == null
                  ? null
                  : () => onSelectCategory!(DiscoveryCategory.anime),
            ),
          ),
        ];
      case DiscoveryCategory.movies:
        final trendingMovies = _filterResult(feed.trending, MediaType.movie);
        return [
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular Movies',
              result: feed.popularMovies,
              onRetry: retry,
            ),
          ),
          if (trendingMovies != null)
            SliverToBoxAdapter(
              child: HomeContentRail(
                title: 'Trending Movies',
                result: trendingMovies,
                onRetry: retry,
              ),
            ),
        ];
      case DiscoveryCategory.tv:
        final trendingTv = _filterResult(feed.trending, MediaType.tv);
        return [
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular TV Shows',
              result: feed.popularTv,
              onRetry: retry,
            ),
          ),
          if (trendingTv != null)
            SliverToBoxAdapter(
              child: HomeContentRail(
                title: 'Trending TV Shows',
                result: trendingTv,
                onRetry: retry,
              ),
            ),
        ];
      case DiscoveryCategory.anime:
        return [
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Trending Anime',
              result: feed.trendingAnime,
              onRetry: retry,
            ),
          ),
          SliverToBoxAdapter(
            child: HomeContentRail(
              title: 'Popular Anime',
              result: feed.popularAnime,
              onRetry: retry,
            ),
          ),
        ];
    }
  }

  Result<PagedMediaResult>? _filterResult(
    Result<PagedMediaResult> source,
    MediaType type,
  ) {
    final page = source.valueOrNull;
    if (page == null) return null;
    final filtered = page.items.where((i) => i.mediaType == type).toList();
    if (filtered.isEmpty) return null;
    return Success<PagedMediaResult>(
      PagedMediaResult(
        items: filtered,
        page: page.page,
        hasNextPage: page.hasNextPage,
        fromCache: page.fromCache,
      ),
    );
  }
}
