import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/loading_placeholder.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import '../widgets/media_details_chrome.dart';
import 'media_details_page.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(discoverySearchControllerProvider).query,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(discoverySearchControllerProvider);
    final notifier = ref.read(discoverySearchControllerProvider.notifier);
    final isDesktop = MediaQuery.sizeOf(context).width >= 860;
    final horizontalPad = isDesktop ? 36.0 : 16.0;
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  isDesktop ? 28 : 16,
                  horizontalPad,
                  14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Search',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        style: const TextStyle(
                          color: DetailsColors.primaryText,
                          fontSize: 15,
                        ),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: DetailsColors.surface,
                          hintText: 'Search movies, TV shows, or anime...',
                          hintStyle: const TextStyle(
                            color: DetailsColors.secondaryText,
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            color: DetailsColors.secondaryText,
                          ),
                          suffixIcon: state.query.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    _controller.clear();
                                    notifier.updateQuery('');
                                  },
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: DetailsColors.secondaryText,
                                  ),
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: DetailsColors.border,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: DetailsColors.accent,
                              width: 1.5,
                            ),
                          ),
                        ),
                        onChanged: notifier.updateQuery,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _FilterPill(
                                label: 'All Providers',
                                selected:
                                    state.filter == SearchProviderFilter.all,
                                onTap: () => notifier.setFilter(
                                  SearchProviderFilter.all,
                                ),
                              ),
                              _FilterPill(
                                label: 'TMDB',
                                selected:
                                    state.filter == SearchProviderFilter.tmdb,
                                onTap: () => notifier.setFilter(
                                  SearchProviderFilter.tmdb,
                                ),
                              ),
                              _FilterPill(
                                label: 'AniList',
                                selected:
                                    state.filter ==
                                    SearchProviderFilter.anilist,
                                onTap: () => notifier.setFilter(
                                  SearchProviderFilter.anilist,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (state.hasSearched &&
                            !state.isLoading &&
                            state.items.isNotEmpty)
                          Text(
                            '${state.items.length} results',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: DetailsColors.secondaryText,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: DetailsColors.border),
              Expanded(
                child: _buildBody(
                  context,
                  state,
                  notifier,
                  horizontalPad: horizontalPad,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    DiscoverySearchState state,
    DiscoverySearchController notifier, {
    required double horizontalPad,
  }) {
    final theme = Theme.of(context);

    if (state.isLoading) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 20),
        child: const PosterGridSkeleton(),
      );
    }

    if (state.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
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
                  Icons.cloud_off_rounded,
                  size: 40,
                  color: DetailsColors.secondaryText,
                ),
                const SizedBox(height: 12),
                Text(
                  state.error!.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: DetailsColors.secondaryText),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => notifier.updateQuery(state.query),
                  style: FilledButton.styleFrom(
                    backgroundColor: DetailsColors.accent,
                    foregroundColor: DetailsColors.primaryText,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!state.hasSearched) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: DetailsColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: DetailsColors.border),
                ),
                child: const Icon(
                  Icons.search_rounded,
                  size: 28,
                  color: DetailsColors.accent,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Discover Across Providers',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Type a title to search across TMDB and AniList.',
                textAlign: TextAlign.center,
                style: TextStyle(color: DetailsColors.secondaryText),
              ),
            ],
          ),
        ),
      );
    }

    if (state.items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.search_off_rounded,
                size: 44,
                color: DetailsColors.secondaryText,
              ),
              const SizedBox(height: 12),
              Text(
                'No matching results found',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Try another title or switch provider filters.',
                style: TextStyle(color: DetailsColors.secondaryText),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  _controller.clear();
                  notifier.updateQuery('');
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: DetailsColors.primaryText,
                  side: const BorderSide(color: DetailsColors.border),
                ),
                child: const Text('Clear Search'),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: EdgeInsets.fromLTRB(horizontalPad, 20, horizontalPad, 36),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 175,
        childAspectRatio: 0.58,
        crossAxisSpacing: 16,
        mainAxisSpacing: 18,
      ),
      itemCount: state.items.length,
      itemBuilder: (context, index) => _SearchResultTile(
        item: state.items[index],
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MediaDetailsPage(initialItem: state.items[index]),
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? DetailsColors.accent : DetailsColors.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        hoverColor: selected
            ? DetailsColors.accent
            : DetailsColors.secondarySurface,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? DetailsColors.accent : DetailsColors.border,
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: DetailsColors.primaryText,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultTile extends StatefulWidget {
  const _SearchResultTile({required this.item, required this.onTap});

  final MediaItem item;
  final VoidCallback onTap;

  @override
  State<_SearchResultTile> createState() => _SearchResultTileState();
}

class _SearchResultTileState extends State<_SearchResultTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final providerLabel = item.provider == MetadataProviderId.tmdb
        ? 'TMDB'
        : 'AniList';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedScale(
                scale: _hovered ? 1.03 : 1.0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: double.infinity,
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
                    fit: StackFit.expand,
                    children: [
                      MediaPoster(
                        imageUrl: item.posterUrl,
                        provider: item.provider,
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
                providerLabel,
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
    );
  }
}
