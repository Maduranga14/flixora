import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/media_poster.dart';
import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';

/// Details page for Movies, TV Shows, and Anime.
///
/// Intentionally omits any Play button; playable-source discovery belongs to Phase 3.
class MediaDetailsPage extends ConsumerStatefulWidget {
  const MediaDetailsPage({
    super.key,
    required this.initialItem,
  });

  final MediaItem initialItem;

  @override
  ConsumerState<MediaDetailsPage> createState() => _MediaDetailsPageState();
}

class _MediaDetailsPageState extends ConsumerState<MediaDetailsPage> {
  int? _selectedSeasonNumber;

  @override
  Widget build(BuildContext context) {
    final key = (
      provider: widget.initialItem.provider,
      mediaType: widget.initialItem.mediaType,
      externalId: widget.initialItem.externalId,
    );
    final detailsAsync = ref.watch(mediaDetailsProvider(key));
    final item = detailsAsync.value?.valueOrNull ?? widget.initialItem;

    final seasons = item.seasons;
    final activeSeason = _selectedSeasonNumber ??
        (seasons.isNotEmpty
            ? seasons
                .firstWhere(
                  (s) => s.seasonNumber > 0,
                  orElse: () => seasons.first,
                )
                .seasonNumber
            : null);

    return Scaffold(
      appBar: AppBar(
        title: Text(item.title, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              _HeaderBanner(item: item),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (detailsAsync.isLoading)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (detailsAsync.value?.isFailure ?? false)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          'Showing summary metadata (${detailsAsync.value!.failureOrNull!.message})',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (item.genres.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: item.genres
                            .map((g) => Chip(label: Text(g)))
                            .toList(),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Text(
                      'Overview',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (item.overview != null && item.overview!.isNotEmpty)
                          ? item.overview!
                          : 'No overview available.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (item.mediaType == MediaType.tv &&
                        seasons.isNotEmpty &&
                        activeSeason != null) ...[
                      const SizedBox(height: 24),
                      _TvSeasonsSection(
                        tvId: item.externalId,
                        seasons: seasons,
                        selectedSeason: activeSeason,
                        onSelectSeason: (seasonNum) =>
                            setState(() => _selectedSeasonNumber = seasonNum),
                      ),
                    ],
                    if (item.relations.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _AnimeRelationsSection(relations: item.relations),
                    ],
                    if (item.provider == MetadataProviderId.tmdb) ...[
                      const SizedBox(height: 24),
                      Text(
                        'This product uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderBanner extends StatelessWidget {
  const _HeaderBanner({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metaChips = <String>[
      item.provider == MetadataProviderId.tmdb ? 'TMDB' : 'AniList',
      item.mediaType.name.toUpperCase(),
      if (item.format != null) item.format!,
      if (item.status != null) item.status!,
      if (item.seasonLabel != null)
        item.seasonLabel!
      else if (item.releaseDate != null)
        item.releaseDate!
      else if (item.releaseYear != null)
        '${item.releaseYear}',
      if (item.rating != null) '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.runtimeMinutes != null) '${item.runtimeMinutes} min',
      if (item.episodeCount != null) '${item.episodeCount} episodes',
      if (item.seasonCount != null) '${item.seasonCount} seasons',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.backdropUrl != null && item.backdropUrl!.isNotEmpty)
          SizedBox(
            height: 220,
            width: double.infinity,
            child: Image.network(
              item.backdropUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                color: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 120,
                child: MediaPoster(
                  imageUrl: item.posterUrl,
                  provider: item.provider,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: metaChips
                          .map(
                            (m) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(m, style: theme.textTheme.labelSmall),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TvSeasonsSection extends ConsumerWidget {
  const _TvSeasonsSection({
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Seasons & Episodes',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const Spacer(),
            DropdownButton<int>(
              value: selectedSeason,
              items: seasons
                  .map(
                    (s) => DropdownMenuItem<int>(
                      value: s.seasonNumber,
                      child: Text(s.name),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) onSelectSeason(v);
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        episodesAsync.when(
          loading: () => const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          ),
          error: (e, _) => Text('Failed to load episodes: $e'),
          data: (res) => res.fold(
            onFailure: (f) => Text(f.message),
            onSuccess: (episodes) {
              if (episodes.isEmpty) {
                return const Text('No episode details available.');
              }
              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: episodes.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final ep = episodes[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text('${ep.episodeNumber}')),
                    title: Text(ep.name),
                    subtitle: (ep.overview != null && ep.overview!.isNotEmpty)
                        ? Text(
                            ep.overview!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    trailing: ep.runtimeMinutes != null
                        ? Text('${ep.runtimeMinutes}m')
                        : null,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AnimeRelationsSection extends StatelessWidget {
  const _AnimeRelationsSection({required this.relations});

  final List<MediaRelation> relations;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Related Anime',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: relations.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final rel = relations[index];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(rel.title),
              subtitle: Text(
                [rel.relationType, if (rel.format != null) rel.format!]
                    .join(' • '),
              ),
              trailing: const Icon(Icons.chevron_right),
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
            );
          },
        ),
      ],
    );
  }
}
