import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../auth/presentation/pages/account_page.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../pages/watchlist_page.dart';
import 'media_details_chrome.dart';

/// Full-width horizontal navigation bar for desktop and tablet viewports.
class FlixoraTopNav extends StatelessWidget {
  const FlixoraTopNav({
    super.key,
    required this.selectedIndex,
    required this.onSelectIndex,
    this.isAuthenticated = false,
  });

  /// Indices:
  /// 0 = Discover, 1 = Movies, 2 = TV Shows, 3 = Anime,
  /// 4 = Watchlist, 5 = Search, 6 = Providers, 7 = About, 8 = Dashboard.
  final int selectedIndex;
  final ValueChanged<int> onSelectIndex;
  final bool isAuthenticated;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final horizontalPad = width >= 1100 ? 36.0 : 18.0;

    return Container(
      height: 64,
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      decoration: const BoxDecoration(
        color: Color(0xF2090B10),
        border: Border(bottom: BorderSide(color: Color(0xFF191F29))),
      ),
      child: Row(
        children: [
          // Left: Flixora branding.
          InkWell(
            onTap: () => onSelectIndex(0),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: DetailsColors.accent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Flixora',
                    style: TextStyle(
                      color: DetailsColors.primaryText,
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 24),
          // Center: Primary category navigation.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _NavTabItem(
                    label: 'Discover',
                    selected: selectedIndex == 0,
                    onTap: () => onSelectIndex(0),
                  ),
                  _NavTabItem(
                    label: 'Movies',
                    selected: selectedIndex == 1,
                    onTap: () => onSelectIndex(1),
                  ),
                  _NavTabItem(
                    label: 'TV Shows',
                    selected: selectedIndex == 2,
                    onTap: () => onSelectIndex(2),
                  ),
                  _NavTabItem(
                    label: 'Anime',
                    selected: selectedIndex == 3,
                    onTap: () => onSelectIndex(3),
                  ),
                  _NavTabItem(
                    label: 'Watchlist',
                    selected: selectedIndex == 4,
                    onTap: () => onSelectIndex(4),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
          // Right: Search, Providers/Settings, About.
          _NavIconAction(
            tooltip: 'Search',
            icon: Icons.search_rounded,
            selected: selectedIndex == 5,
            onTap: () => onSelectIndex(5),
          ),
          const SizedBox(width: 4),
          _NavIconAction(
            tooltip: 'Providers & Settings',
            icon: Icons.tune_rounded,
            selected: selectedIndex == 6,
            onTap: () => onSelectIndex(6),
          ),
          const SizedBox(width: 4),
          _NavIconAction(
            tooltip: 'About Flixora',
            icon: Icons.info_outline_rounded,
            selected: selectedIndex == 7,
            onTap: () => onSelectIndex(7),
          ),
          const SizedBox(width: 4),
          _UserMenuAction(
            isAuthenticated: isAuthenticated,
            selected: selectedIndex == 8,
            onOpenDashboard: () => onSelectIndex(8),
          ),
        ],
      ),
    );
  }
}

class _NavTabItem extends StatefulWidget {
  const _NavTabItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavTabItem> createState() => _NavTabItemState();
}

class _NavTabItemState extends State<_NavTabItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.selected
        ? DetailsColors.primaryText
        : (_hovered ? DetailsColors.primaryText : DetailsColors.secondaryText);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 150),
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
                child: Text(widget.label),
              ),
              const Spacer(),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: widget.selected ? 22 : 0,
                height: 2.5,
                decoration: BoxDecoration(
                  color: DetailsColors.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserMenuAction extends ConsumerWidget {
  const _UserMenuAction({
    required this.isAuthenticated,
    required this.selected,
    required this.onOpenDashboard,
  });

  final bool isAuthenticated;
  final bool selected;
  final VoidCallback onOpenDashboard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: isAuthenticated
          ? 'Dashboard & Sign Out (Signed In)'
          : 'Dashboard & Sign In (Guest)',
      color: DetailsColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: DetailsColors.border),
      ),
      offset: const Offset(0, 46),
      onSelected: (value) async {
        switch (value) {
          case 'dashboard':
            onOpenDashboard();
            break;
          case 'history':
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const WatchlistPage(initialTab: LibraryTab.history),
              ),
            );
            break;
          case 'sign_in':
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AccountPage()),
            );
            break;
          case 'sign_out':
            await ref.read(authControllerProvider.notifier).signOut();
            break;
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'dashboard',
          child: Row(
            children: [
              Icon(
                Icons.dashboard_outlined,
                size: 18,
                color: DetailsColors.primaryText,
              ),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'User Dashboard',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: DetailsColors.primaryText),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'history',
          child: Row(
            children: [
              Icon(
                Icons.history_rounded,
                size: 18,
                color: DetailsColors.primaryText,
              ),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Watch History',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: DetailsColors.primaryText),
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: isAuthenticated ? 'sign_out' : 'sign_in',
          child: Row(
            children: [
              Icon(
                isAuthenticated ? Icons.logout_rounded : Icons.login_rounded,
                size: 18,
                color: DetailsColors.primaryText,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  isAuthenticated ? 'Sign Out' : 'Sign In',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: DetailsColors.primaryText),
                ),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: selected
              ? DetailsColors.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          isAuthenticated
              ? Icons.person_rounded
              : Icons.person_outline_rounded,
          color: selected
              ? DetailsColors.primaryText
              : DetailsColors.secondaryText,
          size: 20,
        ),
      ),
    );
  }
}

class _NavIconAction extends StatelessWidget {
  const _NavIconAction({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected
            ? DetailsColors.accent.withValues(alpha: 0.18)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          hoverColor: DetailsColors.secondarySurface,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 20,
              color: selected
                  ? const Color(0xFFC5B6FF)
                  : DetailsColors.secondaryText,
            ),
          ),
        ),
      ),
    );
  }
}
