import 'package:flutter/material.dart';

import '../../features/discovery/domain/media_item.dart';

/// Reusable poster widget with safe fallback placeholder and provider badge.
class MediaPoster extends StatelessWidget {
  const MediaPoster({
    super.key,
    required this.imageUrl,
    required this.provider,
    this.borderRadius = 10,
    this.aspectRatio = 2 / 3,
    this.showProviderBadge = true,
  });

  final String? imageUrl;
  final MetadataProviderId provider;
  final double borderRadius;
  final double aspectRatio;
  final bool showProviderBadge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = imageUrl;

    return AspectRatio(
      aspectRatio: aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              color: theme.colorScheme.surfaceContainerHighest,
              child: url == null || url.isEmpty
                  ? _PlaceholderIcon(color: theme.colorScheme.onSurfaceVariant)
                  : Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _PlaceholderIcon(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: progress.expectedTotalBytes != null
                                ? progress.cumulativeBytesLoaded /
                                    progress.expectedTotalBytes!
                                : null,
                          ),
                        );
                      },
                    ),
            ),
            if (showProviderBadge)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    provider == MetadataProviderId.tmdb ? 'TMDB' : 'AniList',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 10,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaceholderIcon extends StatelessWidget {
  const _PlaceholderIcon({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Icon(
        Icons.movie_outlined,
        size: 36,
        color: color.withValues(alpha: 0.5),
      ),
    );
  }
}
