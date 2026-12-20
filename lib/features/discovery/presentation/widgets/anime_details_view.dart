import 'package:flutter/material.dart';

import '../../../../shared/widgets/media_poster.dart';
import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import '../pages/media_details_page.dart';
import 'media_details_chrome.dart';

/// Dedicated layout for Anime details (AniList metadata & relations).
class AnimeDetailsView extends StatelessWidget {
  const AnimeDetailsView({
    super.key,
    required this.item,
    required this.isLoadingDetails,
    this.detailsError,
  });

  final MediaItem item;
  final bool isLoadingDetails;
  final String? detailsError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final useTwoColumns = width >= 980;

    final metaItems = <String>[
      if (item.format != null && item.format!.isNotEmpty) item.format!,
      if (item.seasonLabel != null && item.seasonLabel!.isNotEmpty)
        item.seasonLabel!
      else if (item.releaseYear != null)
        '${item.releaseYear}',
      if (item.episodeCount != null) '${item.episodeCount} Episodes',
      if (item.runtimeMinutes != null) '${item.runtimeMinutes} min/ep',
    ];

    final facts = <({String label, String value})>[
      if (item.studios.isNotEmpty)
        (label: 'Studio', value: item.studios.join(', ')),
      if (item.format != null && item.format!.isNotEmpty)
        (label: 'Format', value: item.format!),
      if (item.seasonLabel != null && item.seasonLabel!.isNotEmpty)
        (label: 'Season', value: item.seasonLabel!),
      if (item.episodeCount != null)
        (label: 'Episodes', value: '${item.episodeCount}'),
      (label: 'Metadata Source', value: 'AniList #${item.externalId}'),
    ];

    final mainColumn = DetailsExpandableOverview(
      title: 'Synopsis',
      text: (item.overview != null && item.overview!.isNotEmpty)
          ? item.overview!
          : 'No synopsis available.',
    );

    final sidebar = DetailsInfoSidebar(
      statusText: item.status?.replaceAll('_', ' '),
      facts: facts,
    );

    return ListView(
      padding: const EdgeInsets.only(bottom: 56),
      children: [
        DetailsHeroSection(
          item: item,
          subtitle: item.originalTitle,
          metaItems: metaItems,
          primaryActions: [
            DetailsPrimaryButton(
              label: 'Find Authorized Sources',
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
                  if (item.cast.isNotEmpty) ...[
                    const SizedBox(height: 40),
                    DetailsCastSection(cast: item.cast),
                  ],
                  if (item.relations.isNotEmpty) ...[
                    const SizedBox(height: 40),
                    _AnimeRelationsRail(relations: item.relations),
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

class _AnimeRelationsRail extends StatelessWidget {
  const _AnimeRelationsRail({required this.relations});

  final List<MediaRelation> relations;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'Related Anime'),
        const SizedBox(height: 14),
        SizedBox(
          height: 256,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: relations.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) =>
                _AnimeRelationCard(relation: relations[index]),
          ),
        ),
      ],
    );
  }
}

class _AnimeRelationCard extends StatefulWidget {
  const _AnimeRelationCard({required this.relation});

  final MediaRelation relation;

  @override
  State<_AnimeRelationCard> createState() => _AnimeRelationCardState();
}

class _AnimeRelationCardState extends State<_AnimeRelationCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rel = widget.relation;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MediaDetailsPage(
                initialItem: MediaItem(
                  externalId: rel.externalId,
                  provider: rel.provider,
                  mediaType: rel.mediaType,
                  title: rel.title,
                  posterUrl: rel.posterUrl,
                  format: rel.format,
                ),
              ),
            ),
          );
        },
        child: SizedBox(
          width: 132,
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
                  child: MediaPoster(
                    imageUrl: rel.posterUrl,
                    provider: rel.provider,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                rel.relationType,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFB5A3FF),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                rel.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
