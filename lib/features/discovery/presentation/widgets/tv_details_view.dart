import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../embed_demo/domain/embed_provider.dart';
import '../../../embed_demo/domain/embed_url_builder.dart';
import '../../../embed_demo/presentation/pages/embed_playback_page.dart';
import '../../../embed_demo/presentation/providers/embed_demo_providers.dart';
import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import 'media_details_chrome.dart';

/// Dedicated series-focused layout with season overview and episode cards.
class TvDetailsView extends ConsumerWidget {
  const TvDetailsView({
    super.key,
    required this.item,
    required this.isLoadingDetails,
    this.detailsError,
    required this.selectedSeason,
    required this.onSelectSeason,
  });

  final MediaItem item;
  final bool isLoadingDetails;
  final String? detailsError;
  final int? selectedSeason;
  final ValueChanged<int> onSelectSeason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final useTwoColumns = width >= 980;

    final metaItems = <String>[
      if (item.releaseYear != null) '${item.releaseYear}',
      if (item.seasonCount != null)
        '${item.seasonCount} ${item.seasonCount == 1 ? 'Season' : 'Seasons'}',
      if (item.episodeCount != null) '${item.episodeCount} Episodes',
    ];

    final facts = <({String label, String value})>[
      if (item.releaseDate != null)
        (label: 'First Air Date', value: item.releaseDate!),
      if (item.lastAirDate != null)
        (label: 'Last Air Date', value: item.lastAirDate!),
      if (item.productionCompanies.isNotEmpty)
        (
          label: 'Networks / Studios',
          value: item.productionCompanies.join(', '),
        ),
      (label: 'Metadata Source', value: 'TMDB #${item.externalId}'),
    ];

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailsExpandableOverview(
          text: (item.overview != null && item.overview!.isNotEmpty)
              ? item.overview!
              : 'No overview available.',
        ),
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
              label: 'Watch Series',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlaybackPage(item: item),
                  ),
                );
              },
            ),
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
                  if (item.seasons.isNotEmpty && selectedSeason != null) ...[
                    const SizedBox(height: 40),
                    _SeasonEpisodesExplorer(
                      tvId: item.externalId,
                      seasons: item.seasons,
                      selectedSeason: selectedSeason!,
                      onSelectSeason: onSelectSeason,
                    ),
                  ],
                  if (item.cast.isNotEmpty) ...[
                    const SizedBox(height: 40),
                    DetailsCastSection(cast: item.cast),
                  ],
                  if (item.recommendations.isNotEmpty) ...[
                    const SizedBox(height: 40),
                    DetailsMediaRail(
                      title: 'Recommended Series',
                      items: item.recommendations,
                    ),
                  ],
                  if (item.similar.isNotEmpty) ...[
                    const SizedBox(height: 36),
                    DetailsMediaRail(
                      title: 'Similar Series',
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

class _SeasonEpisodesExplorer extends ConsumerWidget {
  const _SeasonEpisodesExplorer({
    required this.tvId,
    required this.seasons,
    required this.selectedSeason,
    required this.onSelectSeason,
  });

  final String tvId;
  final List<SeasonSummary> seasons;
  final int selectedSeason;
  final ValueChanged<int> onSelectSeason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final episodesAsync = ref.watch(
      tvSeasonEpisodesProvider((tvId: tvId, seasonNumber: selectedSeason)),
    );
    final embedProviders = ref.watch(embedProvidersProvider);
    final activeTvProviders = embedProviders
        .where(
          (p) =>
              p.enabled &&
              p.supportedContentTypes.contains(EmbedContentType.tv),
        )
        .toList();

    final currentSeason = seasons.firstWhere(
      (s) => s.seasonNumber == selectedSeason,
      orElse: () => seasons.first,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'Seasons & Episodes'),
        const SizedBox(height: 14),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: seasons.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final season = seasons[index];
              final isSelected = season.seasonNumber == selectedSeason;
              final countLabel = season.episodeCount != null
                  ? ' (${season.episodeCount})'
                  : '';
              return Material(
                color: isSelected
                    ? DetailsColors.accent
                    : DetailsColors.surface,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: () => onSelectSeason(season.seasonNumber),
                  borderRadius: BorderRadius.circular(10),
                  hoverColor: isSelected
                      ? DetailsColors.accent
                      : DetailsColors.secondarySurface,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected
                            ? DetailsColors.accent
                            : DetailsColors.border,
                      ),
                    ),
                    child: Text(
                      '${season.name}$countLabel',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (currentSeason.overview != null &&
            currentSeason.overview!.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            currentSeason.overview!,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: DetailsColors.secondaryText, height: 1.5),
          ),
        ],
        const SizedBox(height: 18),
        episodesAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: LinearProgressIndicator(
              color: DetailsColors.accent,
              backgroundColor: DetailsColors.surface,
            ),
          ),
          error: (_, _) => const Text(
            'Unable to load episodes.',
            style: TextStyle(color: DetailsColors.secondaryText),
          ),
          data: (result) {
            if (result.isFailure) {
              return Text(
                result.failureOrNull!.message,
                style: const TextStyle(color: DetailsColors.secondaryText),
              );
            }
            final episodes = result.valueOrNull ?? const <EpisodeSummary>[];
            if (episodes.isEmpty) {
              return const Text(
                'No episodes available for this season.',
                style: TextStyle(color: DetailsColors.secondaryText),
              );
            }
            return ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: episodes.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final ep = episodes[index];
                return _EpisodeCard(
                  episode: ep,
                  onPlayEmbed: activeTvProviders.isEmpty
                      ? null
                      : () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => EmbedPlaybackPage(
                                initialProvider: activeTvProviders.first,
                                request: EmbedUrlRequest(
                                  tmdbId: tvId,
                                  contentType: EmbedContentType.tv,
                                  season: ep.seasonNumber,
                                  episode: ep.episodeNumber,
                                ),
                                availableProviders: embedProviders,
                                title: ep.name.isNotEmpty
                                    ? ep.name
                                    : 'Episode ${ep.episodeNumber}',
                              ),
                            ),
                          );
                        },
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _EpisodeCard extends StatefulWidget {
  const _EpisodeCard({required this.episode, this.onPlayEmbed});

  final EpisodeSummary episode;
  final VoidCallback? onPlayEmbed;

  @override
  State<_EpisodeCard> createState() => _EpisodeCardState();
}

class _EpisodeCardState extends State<_EpisodeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 640;
    final episode = widget.episode;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _hovered
              ? DetailsColors.secondarySurface
              : DetailsColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _hovered
                ? DetailsColors.accent.withValues(alpha: 0.6)
                : DetailsColors.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: isWide ? 184 : 124,
              height: isWide ? 104 : 70,
              decoration: BoxDecoration(
                color: DetailsColors.background,
                borderRadius: BorderRadius.circular(9),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (episode.stillUrl != null)
                    Image.network(
                      episode.stillUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.movie_outlined,
                        color: DetailsColors.secondaryText,
                      ),
                    )
                  else
                    const Icon(
                      Icons.movie_outlined,
                      color: DetailsColors.secondaryText,
                    ),
                  if (widget.onPlayEmbed != null && _hovered)
                    Container(
                      color: Colors.black45,
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.play_circle_fill_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: DetailsColors.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'E${episode.episodeNumber}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: const Color(0xFFC5B6FF),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          episode.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: DetailsColors.primaryText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    [
                      if (episode.airDate != null &&
                          episode.airDate!.isNotEmpty)
                        episode.airDate!,
                      if (episode.runtimeMinutes != null)
                        '${episode.runtimeMinutes} min',
                      if (episode.rating != null)
                        '★ ${episode.rating!.toStringAsFixed(1)}',
                    ].join('  •  '),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: DetailsColors.secondaryText,
                    ),
                  ),
                  if (episode.overview != null &&
                      episode.overview!.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Text(
                      episode.overview!,
                      maxLines: isWide ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: DetailsColors.secondaryText,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.onPlayEmbed != null) ...[
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Play Episode in Embed',
                onPressed: widget.onPlayEmbed,
                style: IconButton.styleFrom(
                  backgroundColor: DetailsColors.accent,
                  foregroundColor: DetailsColors.primaryText,
                ),
                icon: const Icon(Icons.play_arrow_rounded),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
