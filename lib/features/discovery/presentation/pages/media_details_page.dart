import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/media_item.dart';
import '../providers/discovery_providers.dart';
import '../widgets/anime_details_view.dart';
import '../widgets/media_details_chrome.dart';
import '../widgets/movie_details_view.dart';
import '../widgets/tv_details_view.dart';

/// Details page for Movies, TV Series, and Anime.
class MediaDetailsPage extends ConsumerStatefulWidget {
  const MediaDetailsPage({super.key, required this.initialItem});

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
    final detailsError = (detailsAsync.value?.isFailure ?? false)
        ? detailsAsync.value!.failureOrNull!.message
        : null;

    final seasons = item.seasons;
    final activeSeason =
        _selectedSeasonNumber ??
        (seasons.isNotEmpty
            ? seasons
                  .firstWhere(
                    (s) => s.seasonNumber > 0,
                    orElse: () => seasons.first,
                  )
                  .seasonNumber
            : null);

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: SafeArea(
        top: true,
        bottom: false,
        child: switch (item.mediaType) {
          MediaType.movie => MovieDetailsView(
            item: item,
            isLoadingDetails: detailsAsync.isLoading,
            detailsError: detailsError,
          ),
          MediaType.tv => TvDetailsView(
            item: item,
            isLoadingDetails: detailsAsync.isLoading,
            detailsError: detailsError,
            selectedSeason: activeSeason,
            onSelectSeason: (s) => setState(() => _selectedSeasonNumber = s),
          ),
          MediaType.anime => AnimeDetailsView(
            item: item,
            isLoadingDetails: detailsAsync.isLoading,
            detailsError: detailsError,
          ),
        },
      ),
    );
  }
}
