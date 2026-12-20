import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../embed_demo/domain/embed_provider.dart';
import '../../../embed_demo/domain/embed_url_builder.dart';
import '../../../embed_demo/presentation/pages/embed_playback_page.dart';
import '../../../embed_demo/presentation/providers/embed_demo_providers.dart';
import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import 'media_details_chrome.dart';

/// Dedicated cinematic layout for Movie details.
class MovieDetailsView extends ConsumerWidget {
  const MovieDetailsView({
    super.key,
    required this.item,
    required this.isLoadingDetails,
    this.detailsError,
  });

  final MediaItem item;
  final bool isLoadingDetails;
  final String? detailsError;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final useTwoColumns = width >= 980;

    final metaItems = <String>[
      if (item.releaseYear != null) '${item.releaseYear}',
      if (item.runtimeMinutes != null) '${item.runtimeMinutes} min',
    ];

    final facts = <({String label, String value})>[
      if (item.releaseDate != null)
        (label: 'Release Date', value: item.releaseDate!),
      if (item.runtimeMinutes != null)
        (label: 'Runtime', value: '${item.runtimeMinutes} minutes'),
      if (item.productionCompanies.isNotEmpty)
        (label: 'Production', value: item.productionCompanies.join(', ')),
      (
        label: 'Metadata Source',
        value:
            '${item.provider == MetadataProviderId.tmdb ? 'TMDB' : 'AniList'} #${item.externalId}',
      ),
    ];

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailsExpandableOverview(
          text: (item.overview != null && item.overview!.isNotEmpty)
              ? item.overview!
              : 'No overview available.',
        ),
        if (item.cast.isNotEmpty) ...[
          const SizedBox(height: 36),
          DetailsCastSection(cast: item.cast),
        ],
      ],
    );

    final sidebar = DetailsInfoSidebar(statusText: item.status, facts: facts);

    return ListView(
      padding: const EdgeInsets.only(bottom: 56),
      children: [
        DetailsHeroSection(
          item: item,
          subtitle: item.originalTitle,
          metaItems: metaItems,
          primaryActions: [
            DetailsPrimaryButton(
              label: 'Watch Now',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlaybackPage(item: item),
                  ),
                );
              },
            ),
            if (item.provider == MetadataProviderId.tmdb)
              _MovieEmbedActionButton(item: item),
            DetailsWatchlistButton(item: item),
            DetailsFavouriteButton(item: item),
          ],
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1220),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 44 : 18,
                vertical: 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isLoadingDetails)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: LinearProgressIndicator(
                        color: DetailsColors.accent,
                        backgroundColor: DetailsColors.surface,
                      ),
                    ),
                  if (detailsError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        'Showing cached summary ($detailsError)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: DetailsColors.secondaryText,
                        ),
                      ),
                    ),
                  if (useTwoColumns)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 7, child: mainColumn),
                        const SizedBox(width: 32),
                        Expanded(flex: 3, child: sidebar),
                      ],
                    )
                  else ...[
                    mainColumn,
                    const SizedBox(height: 28),
                    sidebar,
                  ],
                  if (item.recommendations.isNotEmpty) ...[
                    const SizedBox(height: 40),
                    DetailsMediaRail(
                      title: 'Recommended Movies',
                      items: item.recommendations,
                    ),
                  ],
                  if (item.similar.isNotEmpty) ...[
                    const SizedBox(height: 36),
                    DetailsMediaRail(
                      title: 'Similar Movies',
                      items: item.similar,
                    ),
                  ],
                  if (item.provider == MetadataProviderId.tmdb) ...[
                    const SizedBox(height: 36),
                    Text(
                      'This product uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: DetailsColors.secondaryText.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MovieEmbedActionButton extends ConsumerWidget {
  const _MovieEmbedActionButton({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(embedProvidersProvider);
    final activeMovieProviders = providers
        .where(
          (p) =>
              p.enabled &&
              p.supportedContentTypes.contains(EmbedContentType.movie),
        )
        .toList();

    if (activeMovieProviders.isEmpty) return const SizedBox.shrink();

    return OutlinedButton.icon(
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => EmbedPlaybackPage(
              initialProvider: activeMovieProviders.first,
              request: EmbedUrlRequest(
                tmdbId: item.externalId,
                contentType: EmbedContentType.movie,
              ),
              availableProviders: providers,
              title: item.title,
            ),
          ),
        );
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: DetailsColors.primaryText,
        backgroundColor: DetailsColors.surface,
        side: const BorderSide(color: DetailsColors.border),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: const Icon(Icons.open_in_browser_rounded, size: 19),
      label: const Text('Embed Player'),
    );
  }
}
