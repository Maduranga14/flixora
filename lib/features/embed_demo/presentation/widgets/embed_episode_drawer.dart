import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/domain/media_item.dart';
import '../../../discovery/presentation/providers/discovery_providers.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';

/// Side panel displaying seasons and episodes during TV playback so users can
/// switch episodes without navigating back to the details page.
class EmbedEpisodeSidePanel extends ConsumerStatefulWidget {
  const EmbedEpisodeSidePanel({
    super.key,
    required this.tvId,
    required this.activeSeason,
    required this.activeEpisode,
    required this.onSelectEpisode,
    required this.onClose,
  });

  final String tvId;
  final int activeSeason;
  final int activeEpisode;
  final void Function(EpisodeSummary episode) onSelectEpisode;
  final VoidCallback onClose;

  @override
  ConsumerState<EmbedEpisodeSidePanel> createState() =>
      _EmbedEpisodeSidePanelState();
}

class _EmbedEpisodeSidePanelState extends ConsumerState<EmbedEpisodeSidePanel> {
  late int _browsingSeason;

  @override
  void initState() {
    super.initState();
    _browsingSeason = widget.activeSeason;
  }

  @override
  void didUpdateWidget(covariant EmbedEpisodeSidePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSeason != widget.activeSeason) {
      _browsingSeason = widget.activeSeason;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detailsAsync = ref.watch(
      mediaDetailsProvider((
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.tv,
        externalId: widget.tvId,
      )),
    );
    final episodesAsync = ref.watch(
      tvSeasonEpisodesProvider((
        tvId: widget.tvId,
        seasonNumber: _browsingSeason,
      )),
    );
    final seasons = detailsAsync.value?.valueOrNull?.seasons ?? const [];

    return Container(
      width: 320,
      decoration: const BoxDecoration(
        color: DetailsColors.surface,
        border: Border(left: BorderSide(color: DetailsColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                const Icon(
                  Icons.playlist_play_rounded,
                  color: DetailsColors.accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Episodes',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: DetailsColors.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close Episodes',
                  onPressed: widget.onClose,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: DetailsColors.secondaryText,
                  ),
                ),
              ],
            ),
          ),
          if (seasons.isNotEmpty)
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: seasons.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final s = seasons[index];
                  final selected = s.seasonNumber == _browsingSeason;
                  return InkWell(
                    onTap: () =>
                        setState(() => _browsingSeason = s.seasonNumber),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected
                            ? DetailsColors.accent
                            : DetailsColors.secondarySurface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected
                              ? DetailsColors.accent
                              : DetailsColors.border,
                        ),
                      ),
                      child: Text(
                        s.name,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: DetailsColors.primaryText,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: DetailsColors.border),
          Expanded(
            child: episodesAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: DetailsColors.accent),
              ),
              error: (_, _) => const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Unable to load episodes.',
                    style: TextStyle(color: DetailsColors.secondaryText),
                  ),
                ),
              ),
              data: (result) {
                if (result.isFailure) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        result.failureOrNull!.message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: DetailsColors.secondaryText,
                        ),
                      ),
                    ),
                  );
                }
                final episodes = result.valueOrNull ?? const <EpisodeSummary>[];
                if (episodes.isEmpty) {
                  return const Center(
                    child: Text(
                      'No episodes available.',
                      style: TextStyle(color: DetailsColors.secondaryText),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: episodes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final ep = episodes[index];
                    final isCurrent =
                        ep.seasonNumber == widget.activeSeason &&
                        ep.episodeNumber == widget.activeEpisode;
                    return Material(
                      color: isCurrent
                          ? DetailsColors.accent.withValues(alpha: 0.18)
                          : DetailsColors.secondarySurface,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        onTap: () => widget.onSelectEpisode(ep),
                        borderRadius: BorderRadius.circular(10),
                        hoverColor: Colors.white.withValues(alpha: 0.06),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isCurrent
                                  ? DetailsColors.accent
                                  : DetailsColors.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? DetailsColors.accent
                                      : DetailsColors.background,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${ep.episodeNumber}',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: DetailsColors.primaryText,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ep.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: DetailsColors.primaryText,
                                            fontWeight: isCurrent
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                    ),
                                    if (ep.runtimeMinutes != null)
                                      Text(
                                        '${ep.runtimeMinutes} min',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color:
                                                  DetailsColors.secondaryText,
                                              fontSize: 11,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              if (isCurrent)
                                const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Color(0xFFC5B6FF),
                                  size: 20,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
