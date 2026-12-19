import 'package:flutter/material.dart';

/// Shared Flixora cinematic desktop color tokens.
abstract final class CinematicColors {
  static const Color background = Color(0xFF090B10);
  static const Color surface = Color(0xFF11151D);
  static const Color secondarySurface = Color(0xFF191F29);
  static const Color border = Color(0xFF232A38);
  static const Color primaryText = Color(0xFFF5F5F7);
  static const Color secondaryText = Color(0xFF9299A5);
  static const Color accent = Color(0xFF7C5CFF);
}

enum _HeaderMenuAction { switchProvider, diagnostics }

/// Slim, unboxed top navigation bar for windowed desktop playback.
class CinematicTopBar extends StatelessWidget {
  const CinematicTopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.horizontalPadding,
    required this.onBack,
    required this.onSwitchProvider,
    required this.onOpenDiagnostics,
    required this.onReload,
    required this.onToggleFullscreen,
    this.onToggleEpisodes,
    this.episodesOpen = false,
  });

  final String title;
  final String subtitle;
  final double horizontalPadding;
  final VoidCallback onBack;
  final VoidCallback onSwitchProvider;
  final VoidCallback onOpenDiagnostics;
  final VoidCallback onReload;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onToggleEpisodes;
  final bool episodesOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 58,
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF090B10), Color(0xCC090B10), Color(0x00090B10)],
        ),
      ),
      child: Row(
        children: [
          _SubtleIconAction(
            tooltip: 'Back to details',
            icon: Icons.arrow_back_rounded,
            onPressed: onBack,
          ),
          Container(
            width: 1,
            height: 18,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            color: Colors.white12,
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: CinematicColors.primaryText,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                      letterSpacing: -0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Tooltip(
                    message: 'Switch provider',
                    child: InkWell(
                      onTap: onSwitchProvider,
                      borderRadius: BorderRadius.circular(6),
                      hoverColor: Colors.white.withValues(alpha: 0.06),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: CinematicColors.secondaryText,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 3),
                            const Icon(
                              Icons.expand_more_rounded,
                              size: 15,
                              color: CinematicColors.secondaryText,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (onToggleEpisodes != null) ...[
            _SubtleIconAction(
              tooltip: episodesOpen ? 'Hide Episodes' : 'Episodes',
              icon: Icons.playlist_play_rounded,
              onPressed: onToggleEpisodes!,
              accent: episodesOpen,
            ),
            const SizedBox(width: 4),
          ],
          _SubtleIconAction(
            tooltip: 'Reload',
            icon: Icons.refresh_rounded,
            onPressed: onReload,
          ),
          const SizedBox(width: 4),
          _SubtleIconAction(
            tooltip: 'Fullscreen (F / F11)',
            icon: Icons.fullscreen_rounded,
            onPressed: onToggleFullscreen,
            accent: true,
          ),
          const SizedBox(width: 2),
          PopupMenuButton<_HeaderMenuAction>(
            tooltip: 'More options',
            color: CinematicColors.surface,
            icon: const Icon(
              Icons.more_vert_rounded,
              size: 19,
              color: CinematicColors.secondaryText,
            ),
            onSelected: (action) {
              switch (action) {
                case _HeaderMenuAction.switchProvider:
                  onSwitchProvider();
                case _HeaderMenuAction.diagnostics:
                  onOpenDiagnostics();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _HeaderMenuAction.switchProvider,
                child: Row(
                  children: [
                    Icon(
                      Icons.swap_horiz_rounded,
                      size: 18,
                      color: CinematicColors.primaryText,
                    ),
                    SizedBox(width: 10),
                    Text('Switch Provider'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _HeaderMenuAction.diagnostics,
                child: Row(
                  children: [
                    Icon(
                      Icons.terminal_rounded,
                      size: 18,
                      color: CinematicColors.primaryText,
                    ),
                    SizedBox(width: 10),
                    Text('Diagnostics'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Auto-hiding top gradient overlay shown on mouse activity in fullscreen.
class CinematicFullscreenOverlay extends StatelessWidget {
  const CinematicFullscreenOverlay({
    super.key,
    required this.visible,
    required this.title,
    required this.subtitle,
    required this.onExitAndBack,
    required this.onSwitchProvider,
    required this.onOpenDiagnostics,
    required this.onReload,
    required this.onExitFullscreen,
    this.onToggleEpisodes,
    this.episodesOpen = false,
  });

  final bool visible;
  final String title;
  final String subtitle;
  final VoidCallback onExitAndBack;
  final VoidCallback onSwitchProvider;
  final VoidCallback onOpenDiagnostics;
  final VoidCallback onReload;
  final VoidCallback onExitFullscreen;
  final VoidCallback? onToggleEpisodes;
  final bool episodesOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Container(
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xE6090B10),
                  Color(0x80090B10),
                  Color(0x00090B10),
                ],
              ),
            ),
            child: Row(
              children: [
                _SubtleIconAction(
                  tooltip: 'Exit & Back',
                  icon: Icons.arrow_back_rounded,
                  onPressed: onExitAndBack,
                ),
                Container(
                  width: 1,
                  height: 18,
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  color: Colors.white12,
                ),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: CinematicColors.primaryText,
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: CinematicColors.secondaryText,
                            fontSize: 12.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onToggleEpisodes != null) ...[
                  _SubtleIconAction(
                    tooltip: episodesOpen ? 'Hide Episodes' : 'Episodes',
                    icon: Icons.playlist_play_rounded,
                    onPressed: onToggleEpisodes!,
                    accent: episodesOpen,
                  ),
                  const SizedBox(width: 4),
                ],
                _SubtleIconAction(
                  tooltip: 'Reload',
                  icon: Icons.refresh_rounded,
                  onPressed: onReload,
                ),
                const SizedBox(width: 4),
                _SubtleIconAction(
                  tooltip: 'Exit Fullscreen (Esc)',
                  icon: Icons.fullscreen_exit_rounded,
                  onPressed: onExitFullscreen,
                  accent: true,
                ),
                const SizedBox(width: 2),
                PopupMenuButton<_HeaderMenuAction>(
                  tooltip: 'More options',
                  color: CinematicColors.surface,
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    size: 19,
                    color: CinematicColors.secondaryText,
                  ),
                  onSelected: (action) {
                    switch (action) {
                      case _HeaderMenuAction.switchProvider:
                        onSwitchProvider();
                      case _HeaderMenuAction.diagnostics:
                        onOpenDiagnostics();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: _HeaderMenuAction.switchProvider,
                      child: Row(
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 18,
                            color: CinematicColors.primaryText,
                          ),
                          SizedBox(width: 10),
                          Text('Switch Provider'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: _HeaderMenuAction.diagnostics,
                      child: Row(
                        children: [
                          Icon(
                            Icons.terminal_rounded,
                            size: 18,
                            color: CinematicColors.primaryText,
                          ),
                          SizedBox(width: 10),
                          Text('Diagnostics'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Animated cinematic loading state displaying the movie/episode title.
class CinematicLoadingOverlay extends StatefulWidget {
  const CinematicLoadingOverlay({
    super.key,
    required this.title,
    required this.providerName,
    required this.progress,
  });

  final String title;
  final String providerName;
  final int progress;

  @override
  State<CinematicLoadingOverlay> createState() =>
      _CinematicLoadingOverlayState();
}

class _CinematicLoadingOverlayState extends State<CinematicLoadingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: const Color(0xCC090B10),
      alignment: Alignment.center,
      child: FadeTransition(
        opacity: Tween<double>(begin: 0.78, end: 1.0).animate(
          CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 38,
              height: 38,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                value: widget.progress > 0 && widget.progress < 100
                    ? widget.progress / 100
                    : null,
                color: CinematicColors.accent,
                backgroundColor: CinematicColors.secondarySurface,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: CinematicColors.primaryText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Preparing ${widget.providerName}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: CinematicColors.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Polished error state hiding raw technical strings behind an optional link.
class CinematicErrorPanel extends StatelessWidget {
  const CinematicErrorPanel({
    super.key,
    required this.title,
    required this.summary,
    required this.onRetry,
    required this.onReturn,
    required this.onSwitchProvider,
    required this.onOpenDiagnostics,
  });

  final String title;
  final String summary;
  final VoidCallback onRetry;
  final VoidCallback onReturn;
  final VoidCallback onSwitchProvider;
  final VoidCallback onOpenDiagnostics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: CinematicColors.background,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.play_disabled_rounded,
              color: CinematicColors.accent,
              size: 36,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: CinematicColors.primaryText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              summary,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: CinematicColors.secondaryText,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onRetry,
                  style: FilledButton.styleFrom(
                    backgroundColor: CinematicColors.accent,
                    foregroundColor: CinematicColors.primaryText,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Try Again'),
                ),
                OutlinedButton(
                  onPressed: onSwitchProvider,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: CinematicColors.primaryText,
                    side: const BorderSide(color: CinematicColors.border),
                  ),
                  child: const Text('Switch Provider'),
                ),
                TextButton(
                  onPressed: onReturn,
                  style: TextButton.styleFrom(
                    foregroundColor: CinematicColors.secondaryText,
                  ),
                  child: const Text('Go Back'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onOpenDiagnostics,
              style: TextButton.styleFrom(
                foregroundColor: CinematicColors.secondaryText,
                textStyle: theme.textTheme.labelSmall,
              ),
              child: const Text('Technical Diagnostics'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fallback surface shown only when no platform WebView backend is active.
class CinematicFallbackSurface extends StatelessWidget {
  const CinematicFallbackSurface({
    super.key,
    required this.title,
    required this.providerName,
    required this.onRetry,
  });

  final String title;
  final String providerName;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: CinematicColors.surface,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.smart_display_outlined,
            color: CinematicColors.secondaryText,
            size: 38,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: CinematicColors.primaryText,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'WebView surface inactive in headless/test environment ($providerName).',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: CinematicColors.secondaryText,
            ),
          ),
          const SizedBox(height: 14),
          TextButton.icon(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: CinematicColors.primaryText,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('Reload'),
          ),
        ],
      ),
    );
  }
}

class _SubtleIconAction extends StatelessWidget {
  const _SubtleIconAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.accent = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          hoverColor: accent
              ? CinematicColors.accent.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.08),
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(
              icon,
              size: 19,
              color: accent
                  ? const Color(0xFFB5A3FF)
                  : CinematicColors.primaryText,
            ),
          ),
        ),
      ),
    );
  }
}
