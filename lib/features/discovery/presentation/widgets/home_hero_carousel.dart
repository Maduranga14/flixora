import 'package:flutter/material.dart';

import '../../../playback/presentation/pages/playback_page.dart';
import '../../domain/media_item.dart';
import '../pages/media_details_page.dart';
import 'media_details_chrome.dart';

/// Cinematic featured-content hero carousel on the Home discovery screen.
class HomeHeroCarousel extends StatefulWidget {
  const HomeHeroCarousel({super.key, required this.items});

  final List<MediaItem> items;

  @override
  State<HomeHeroCarousel> createState() => _HomeHeroCarouselState();
}

class _HomeHeroCarouselState extends State<HomeHeroCarousel> {
  int _activeIndex = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final safeIndex = _activeIndex.clamp(0, widget.items.length - 1);
    final item = widget.items[safeIndex];
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final heroHeight = isDesktop ? 500.0 : 340.0;

    final metaParts = <String>[
      switch (item.mediaType) {
        MediaType.movie => 'MOVIE',
        MediaType.tv => 'TV SERIES',
        MediaType.anime => 'ANIME',
      },
      if (item.releaseYear != null) '${item.releaseYear}',
      if (item.rating != null) '★ ${item.rating!.toStringAsFixed(1)}',
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isDesktop ? 36 : 16,
        isDesktop ? 16 : 10,
        isDesktop ? 36 : 16,
        8,
      ),
      child: Container(
        height: heroHeight,
        decoration: BoxDecoration(
          color: DetailsColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: DetailsColors.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 36,
              offset: Offset(0, 16),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              child: SizedBox.expand(
                key: ValueKey<String>(item.compositeId),
                child: (item.backdropUrl ?? item.posterUrl) != null
                    ? Image.network(
                        item.backdropUrl ?? item.posterUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _HeroEmptyBackdrop(),
                      )
                    : const _HeroEmptyBackdrop(),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.45, 1.0],
                  colors: [
                    Color(0x26090B10),
                    Color(0x8C090B10),
                    Color(0xF2090B10),
                  ],
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  stops: [0.0, 0.55, 1.0],
                  colors: [
                    Color(0xD9090B10),
                    Color(0x59090B10),
                    Color(0x00090B10),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(isDesktop ? 36 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: DetailsColors.accent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: DetailsColors.accent.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          metaParts.join('  •  '),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: const Color(0xFFC5B6FF),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      if (item.genres.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            item.genres.take(3).join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: DetailsColors.secondaryText,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (isDesktop
                                  ? theme.textTheme.displaySmall
                                  : theme.textTheme.headlineSmall)
                              ?.copyWith(
                                color: DetailsColors.primaryText,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                                height: 1.12,
                              ),
                    ),
                  ),
                  if (item.overview != null && item.overview!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 580),
                      child: Text(
                        item.overview!,
                        maxLines: isDesktop ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: DetailsColors.secondaryText,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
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
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        MediaDetailsPage(initialItem: item),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: DetailsColors.primaryText,
                                backgroundColor: DetailsColors.surface
                                    .withValues(alpha: 0.78),
                                side: const BorderSide(
                                  color: DetailsColors.border,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 15,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.info_outline_rounded,
                                size: 19,
                              ),
                              label: const Text('More Info'),
                            ),
                          ],
                        ),
                      ),
                      if (widget.items.length > 1)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isDesktop) ...[
                              _CarouselArrowButton(
                                icon: Icons.chevron_left_rounded,
                                onPressed: () {
                                  setState(() {
                                    _activeIndex =
                                        (safeIndex - 1 + widget.items.length) %
                                        widget.items.length;
                                  });
                                },
                              ),
                              const SizedBox(width: 6),
                            ],
                            for (var i = 0; i < widget.items.length; i++)
                              GestureDetector(
                                onTap: () => setState(() => _activeIndex = i),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  width: i == safeIndex ? 22 : 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: i == safeIndex
                                        ? DetailsColors.accent
                                        : Colors.white24,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            if (isDesktop) ...[
                              const SizedBox(width: 6),
                              _CarouselArrowButton(
                                icon: Icons.chevron_right_rounded,
                                onPressed: () {
                                  setState(() {
                                    _activeIndex =
                                        (safeIndex + 1) % widget.items.length;
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CarouselArrowButton extends StatelessWidget {
  const _CarouselArrowButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: DetailsColors.surface.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        hoverColor: DetailsColors.secondarySurface,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 20, color: DetailsColors.primaryText),
        ),
      ),
    );
  }
}

class _HeroEmptyBackdrop extends StatelessWidget {
  const _HeroEmptyBackdrop();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0.3, -0.2),
          radius: 1.0,
          colors: [
            DetailsColors.accent.withValues(alpha: 0.2),
            DetailsColors.surface,
          ],
        ),
      ),
    );
  }
}
