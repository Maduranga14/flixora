import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../shared/widgets/media_poster.dart';
import '../../../library/domain/library_models.dart';
import '../../domain/media_item.dart';
import '../pages/media_details_page.dart';

/// Shared Flixora details-page color tokens.
abstract final class DetailsColors {
  static const Color background = Color(0xFF090B10);
  static const Color surface = Color(0xFF11151D);
  static const Color secondarySurface = Color(0xFF191F29);
  static const Color border = Color(0xFF232A38);
  static const Color primaryText = Color(0xFFF5F5F7);
  static const Color secondaryText = Color(0xFF9299A5);
  static const Color accent = Color(0xFF7C5CFF);
}

final watchlistStreamProvider = StreamProvider<List<WatchlistItem>>((ref) {
  return ref.watch(libraryRepositoryProvider).watchWatchlist();
});

final favouritesStreamProvider = StreamProvider<List<FavouriteItem>>((ref) {
  return ref.watch(libraryRepositoryProvider).watchFavourites();
});

/// Cinematic hero section shared across Movie, TV, and Anime details pages.
class DetailsHeroSection extends StatelessWidget {
  const DetailsHeroSection({
    super.key,
    required this.item,
    required this.metaItems,
    required this.primaryActions,
    this.subtitle,
  });

  final MediaItem item;
  final List<String> metaItems;
  final List<Widget> primaryActions;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    final backdropHeight = isDesktop ? 470.0 : 300.0;
    final posterWidth = isDesktop ? 204.0 : 120.0;

    return Stack(
      children: [
        // Backdrop artwork with multi-stop cinema vignette into #090B10.
        SizedBox(
          height: backdropHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.backdropUrl != null && item.backdropUrl!.isNotEmpty)
                Image.network(
                  item.backdropUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const _HeroBackdropFallback(),
                )
              else
                const _HeroBackdropFallback(),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.45, 1.0],
                    colors: [
                      Color(0x55090B10),
                      Color(0xA6090B10),
                      DetailsColors.background,
                    ],
                  ),
                ),
              ),
              if (isDesktop)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: [0.0, 0.58, 1.0],
                      colors: [
                        Color(0xE0090B10),
                        Color(0x4D090B10),
                        Color(0x00090B10),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1220),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                isDesktop ? 44 : 18,
                isDesktop ? 20 : 12,
                isDesktop ? 44 : 18,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HeroBackButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  SizedBox(height: isDesktop ? 132 : 76),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        width: posterWidth,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0xCC000000),
                              blurRadius: 36,
                              offset: Offset(0, 18),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: MediaPoster(
                          imageUrl: item.posterUrl,
                          provider: item.provider,
                        ),
                      ),
                      SizedBox(width: isDesktop ? 32 : 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style:
                                  (isDesktop
                                          ? theme.textTheme.displaySmall
                                          : theme.textTheme.headlineSmall)
                                      ?.copyWith(
                                        color: DetailsColors.primaryText,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.6,
                                        height: 1.12,
                                      ),
                            ),
                            if (subtitle != null && subtitle!.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(
                                subtitle!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: DetailsColors.secondaryText,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 14,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (item.rating != null)
                                  DetailsScoreRing(
                                    rating: item.rating!,
                                    voteCount: item.voteCount,
                                  ),
                                if (item.certification != null)
                                  _CertificationTag(label: item.certification!),
                                if (metaItems.isNotEmpty)
                                  Text(
                                    metaItems.join('   •   '),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: DetailsColors.secondaryText,
                                      fontWeight: FontWeight.w500,
                                      fontSize: 13,
                                    ),
                                  ),
                              ],
                            ),
                            if (item.genres.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: item.genres
                                    .take(5)
                                    .map((g) => _GenrePill(label: g))
                                    .toList(),
                              ),
                            ],
                            if (isDesktop && primaryActions.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              Wrap(
                                spacing: 12,
                                runSpacing: 10,
                                children: primaryActions,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!isDesktop && primaryActions.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Wrap(spacing: 10, runSpacing: 10, children: primaryActions),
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

/// Circular score indicator for TMDB/AniList ratings.
class DetailsScoreRing extends StatelessWidget {
  const DetailsScoreRing({super.key, required this.rating, this.voteCount});

  final double rating;
  final int? voteCount;

  @override
  Widget build(BuildContext context) {
    final normalized = (rating / 10.0).clamp(0.0, 1.0);
    final scoreColor = rating >= 7.0
        ? const Color(0xFF4ADE80)
        : (rating >= 5.0 ? const Color(0xFFFBBF24) : const Color(0xFFF87171));

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 36,
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(
                value: normalized,
                strokeWidth: 3,
                color: scoreColor,
                backgroundColor: DetailsColors.secondarySurface,
              ),
              Text(
                rating.toStringAsFixed(1),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        if (voteCount != null) ...[
          const SizedBox(width: 8),
          Text(
            '$voteCount votes',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: DetailsColors.secondaryText),
          ),
        ],
      ],
    );
  }
}

/// Expandable overview block for long movie/series/anime descriptions.
class DetailsExpandableOverview extends StatefulWidget {
  const DetailsExpandableOverview({
    super.key,
    required this.text,
    this.title = 'Overview',
  });

  final String text;
  final String title;

  @override
  State<DetailsExpandableOverview> createState() =>
      _DetailsExpandableOverviewState();
}

class _DetailsExpandableOverviewState extends State<DetailsExpandableOverview> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLong = widget.text.length > 260;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailsSectionTitle(title: widget.title),
        const SizedBox(height: 12),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: Text(
            widget.text,
            maxLines: (!isLong || _expanded) ? null : 4,
            overflow: (!isLong || _expanded)
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: DetailsColors.secondaryText,
              height: 1.65,
            ),
          ),
        ),
        if (isLong) ...[
          const SizedBox(height: 6),
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Text(
                _expanded ? 'Show less' : 'Read more',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: const Color(0xFFB5A3FF),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Structured sidebar / card for production, status, and release metadata.
class DetailsInfoSidebar extends StatelessWidget {
  const DetailsInfoSidebar({super.key, required this.facts, this.statusText});

  final List<({String label, String value})> facts;
  final String? statusText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'INFORMATION',
            style: theme.textTheme.labelSmall?.copyWith(
              color: DetailsColors.secondaryText,
              letterSpacing: 1.0,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (statusText != null && statusText!.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _statusColor(statusText!),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusText!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: DetailsColors.primaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          for (final fact in facts) ...[
            const SizedBox(height: 14),
            const Divider(color: DetailsColors.border, height: 1),
            const SizedBox(height: 14),
            Text(
              fact.label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: DetailsColors.secondaryText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              fact.value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: DetailsColors.primaryText,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Color _statusColor(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('releasing') ||
        s.contains('returning') ||
        s.contains('airing')) {
      return const Color(0xFF4ADE80);
    }
    if (s.contains('released') ||
        s.contains('finished') ||
        s.contains('ended')) {
      return const Color(0xFF60A5FA);
    }
    return const Color(0xFFFBBF24);
  }
}

/// Consistent section heading for details pages.
class DetailsSectionTitle extends StatelessWidget {
  const DetailsSectionTitle({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 18,
          decoration: BoxDecoration(
            color: DetailsColors.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: DetailsColors.primaryText,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.1,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Primary CTA button with subtle Flixora violet glow.
class DetailsPrimaryButton extends StatelessWidget {
  const DetailsPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = Icons.play_arrow_rounded,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: DetailsColors.accent.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: DetailsColors.accent,
          foregroundColor: DetailsColors.primaryText,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        icon: Icon(icon, size: 22),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Drift-backed Watchlist toggle button shared across all 3 details pages.
class DetailsWatchlistButton extends ConsumerWidget {
  const DetailsWatchlistButton({super.key, required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final watchlistAsync = ref.watch(watchlistStreamProvider);
    final entries = watchlistAsync.value ?? const <WatchlistItem>[];
    final isSaved = entries.any((e) => e.id == item.compositeId);

    return OutlinedButton.icon(
      onPressed: () async {
        final repo = ref.read(libraryRepositoryProvider);
        if (isSaved) {
          await repo.removeWatchlistItem(item.compositeId);
        } else {
          await repo.upsertWatchlistItem(
            WatchlistItem(
              id: item.compositeId,
              provider: item.provider,
              externalId: item.externalId,
              mediaType: item.mediaType,
              title: item.title,
              posterUrl: item.posterUrl,
              status: WatchlistStatus.planned,
              updatedAt: DateTime.now(),
            ),
          );
        }
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: DetailsColors.primaryText,
        backgroundColor: isSaved
            ? DetailsColors.accent.withValues(alpha: 0.16)
            : DetailsColors.surface,
        side: BorderSide(
          color: isSaved ? DetailsColors.accent : DetailsColors.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(
        isSaved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
        size: 19,
        color: isSaved ? const Color(0xFFB5A3FF) : DetailsColors.primaryText,
      ),
      label: Text(isSaved ? 'In Watchlist' : 'Watchlist'),
    );
  }
}

/// Drift-backed Favourite toggle button shared across all 3 details pages.
class DetailsFavouriteButton extends ConsumerWidget {
  const DetailsFavouriteButton({super.key, required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favouritesAsync = ref.watch(favouritesStreamProvider);
    final entries = favouritesAsync.value ?? const <FavouriteItem>[];
    final isFav = entries.any(
      (e) =>
          e.id == item.compositeId ||
          (e.provider == item.provider &&
              e.mediaType == item.mediaType &&
              e.externalId == item.externalId),
    );

    return OutlinedButton.icon(
      onPressed: () async {
        final repo = ref.read(libraryRepositoryProvider);
        if (isFav) {
          await repo.removeFavouriteItem(item.compositeId);
        } else {
          final now = DateTime.now();
          await repo.upsertFavouriteItem(
            FavouriteItem(
              id: item.compositeId,
              provider: item.provider,
              externalId: item.externalId,
              mediaType: item.mediaType,
              title: item.title,
              posterUrl: item.posterUrl,
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: DetailsColors.primaryText,
        backgroundColor: isFav
            ? const Color(0xFFEF4444).withValues(alpha: 0.14)
            : DetailsColors.surface,
        side: BorderSide(
          color: isFav ? const Color(0xFFEF4444) : DetailsColors.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(
        isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 19,
        color: isFav ? const Color(0xFFF87171) : DetailsColors.primaryText,
      ),
      label: Text(isFav ? 'Favourited' : 'Favourite'),
    );
  }
}

/// Horizontal scrollable cast rail with hover highlight.
class DetailsCastSection extends StatelessWidget {
  const DetailsCastSection({super.key, required this.cast});

  final List<CastMember> cast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailsSectionTitle(title: 'Top Cast'),
        const SizedBox(height: 14),
        SizedBox(
          height: 172,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cast.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final person = cast[index];
              return SizedBox(
                width: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 112,
                      height: 118,
                      decoration: BoxDecoration(
                        color: DetailsColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: DetailsColors.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: person.profileUrl != null
                          ? Image.network(
                              person.profileUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.person_outline_rounded,
                                color: DetailsColors.secondaryText,
                                size: 32,
                              ),
                            )
                          : const Icon(
                              Icons.person_outline_rounded,
                              color: DetailsColors.secondaryText,
                              size: 32,
                            ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      person.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: DetailsColors.primaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (person.character != null)
                      Text(
                        person.character!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: DetailsColors.secondaryText,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Interactive poster rail for Recommendations / Similar titles.
class DetailsMediaRail extends StatelessWidget {
  const DetailsMediaRail({super.key, required this.title, required this.items});

  final String title;
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailsSectionTitle(title: title),
        const SizedBox(height: 14),
        SizedBox(
          height: 242,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) =>
                _InteractivePosterTile(item: items[index]),
          ),
        ),
      ],
    );
  }
}

class _InteractivePosterTile extends StatefulWidget {
  const _InteractivePosterTile({required this.item});

  final MediaItem item;

  @override
  State<_InteractivePosterTile> createState() => _InteractivePosterTileState();
}

class _InteractivePosterTileState extends State<_InteractivePosterTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final related = widget.item;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MediaDetailsPage(initialItem: related),
            ),
          );
        },
        child: SizedBox(
          width: 130,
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
                  child: Stack(
                    children: [
                      MediaPoster(
                        imageUrl: related.posterUrl,
                        provider: related.provider,
                      ),
                      if (related.rating != null)
                        Positioned(
                          top: 6,
                          right: 6,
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
                              '★ ${related.rating!.toStringAsFixed(1)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: DetailsColors.primaryText,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                related.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: DetailsColors.primaryText,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (related.releaseYear != null)
                Text(
                  '${related.releaseYear}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: DetailsColors.secondaryText,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroBackButton extends StatelessWidget {
  const _HeroBackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: DetailsColors.surface.withValues(alpha: 0.82),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        hoverColor: DetailsColors.secondarySurface,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.arrow_back_rounded,
                size: 18,
                color: DetailsColors.primaryText,
              ),
              SizedBox(width: 6),
              Text(
                'Back',
                style: TextStyle(
                  color: DetailsColors.primaryText,
                  fontSize: 13,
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

class _CertificationTag extends StatelessWidget {
  const _CertificationTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: DetailsColors.secondaryText),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: DetailsColors.primaryText,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    );
  }
}

class _GenrePill extends StatelessWidget {
  const _GenrePill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: DetailsColors.secondarySurface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: DetailsColors.primaryText,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _HeroBackdropFallback extends StatelessWidget {
  const _HeroBackdropFallback();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.3),
          radius: 1.1,
          colors: [
            DetailsColors.accent.withValues(alpha: 0.16),
            DetailsColors.background,
          ],
        ),
      ),
    );
  }
}
