import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/loading_placeholder.dart';
import '../../../../shared/widgets/media_card.dart';
import '../providers/discovery_providers.dart';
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

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: Column(
          children: [
            AppBar(title: const Text('Search')),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search movies, TV shows, or anime...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: state.query.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _controller.clear();
                            notifier.updateQuery('');
                          },
                          icon: const Icon(Icons.clear),
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onChanged: notifier.updateQuery,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All Providers'),
                    selected: state.filter == SearchProviderFilter.all,
                    onSelected: (_) =>
                        notifier.setFilter(SearchProviderFilter.all),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('TMDB'),
                    selected: state.filter == SearchProviderFilter.tmdb,
                    onSelected: (_) =>
                        notifier.setFilter(SearchProviderFilter.tmdb),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('AniList'),
                    selected: state.filter == SearchProviderFilter.anilist,
                    onSelected: (_) =>
                        notifier.setFilter(SearchProviderFilter.anilist),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _buildBody(context, state),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, DiscoverySearchState state) {
    if (state.isLoading) {
      return const PosterGridSkeleton();
    }
    if (state.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(state.error!.message, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    if (!state.hasSearched) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Type a title to search across TMDB and AniList.'),
        ),
      );
    }
    if (state.items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No matching results found.'),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        childAspectRatio: 0.62,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: state.items.length,
      itemBuilder: (context, index) {
        final item = state.items[index];
        return MediaCard(
          item: item,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MediaDetailsPage(initialItem: item),
            ),
          ),
        );
      },
    );
  }
}
