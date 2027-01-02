import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/presentation/providers/auth_providers.dart';
import '../features/dashboard/presentation/pages/user_dashboard_page.dart';
import '../features/discovery/presentation/pages/about_page.dart';
import '../features/discovery/presentation/pages/discovery_page.dart';
import '../features/discovery/presentation/pages/search_page.dart';
import '../features/discovery/presentation/pages/watchlist_page.dart';
import '../features/discovery/presentation/widgets/flixora_top_nav.dart';
import '../features/discovery/presentation/widgets/media_details_chrome.dart';
import '../features/library/domain/library_models.dart';
import '../features/playback/presentation/pages/provider_management_page.dart';
import '../features/playback/presentation/providers/playback_providers.dart';
import 'providers.dart';

/// Root Flixora application with full-width horizontal navigation on desktop
/// (`>= 600px`, no sidebar) and compact bottom [NavigationBar] on mobile.
class FlixoraApp extends ConsumerStatefulWidget {
  const FlixoraApp({super.key});

  @override
  ConsumerState<FlixoraApp> createState() => _FlixoraAppState();
}

class _FlixoraAppState extends ConsumerState<FlixoraApp>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _triggerSyncIfAuthenticated();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _triggerSyncIfAuthenticated();
      unawaited(ref.read(providerCatalogSyncProvider)());
    }
  }

  void _triggerSyncIfAuthenticated() {
    if (!mounted) return;
    final accountId = ref.read(activeAccountIdProvider);
    if (accountId == kGuestAccountId) return;
    final port = ref.read(cloudSyncPortProvider);
    if (port.isEnabled) {
      port.scheduleDebouncedSync();
    }
  }

  void _openCategory(DiscoveryCategory cat) {
    final target = switch (cat) {
      DiscoveryCategory.all => 0,
      DiscoveryCategory.movies => 1,
      DiscoveryCategory.tv => 2,
      DiscoveryCategory.anime => 3,
    };
    setState(() => _selectedIndex = target);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(connectivitySyncObserverProvider);
    ref.listen<String>(activeAccountIdProvider, (prev, next) {
      if (next != prev) {
        unawaited(ref.read(providerCatalogSyncProvider)());
      }
      if (next != kGuestAccountId && next != prev) {
        _triggerSyncIfAuthenticated();
      }
    });
    ref.listen<int>(postAuthHomeNavigationProvider, (prev, next) {
      if (next != prev && _selectedIndex != 0 && mounted) {
        setState(() => _selectedIndex = 0);
      }
    });

    final currentAccount = ref.watch(currentAuthAccountProvider);

    final desktopPages = <Widget>[
      DiscoveryPage(
        category: DiscoveryCategory.all,
        onOpenSearch: () => setState(() => _selectedIndex = 5),
        onSelectCategory: _openCategory,
      ),
      DiscoveryPage(
        category: DiscoveryCategory.movies,
        onOpenSearch: () => setState(() => _selectedIndex = 5),
      ),
      DiscoveryPage(
        category: DiscoveryCategory.tv,
        onOpenSearch: () => setState(() => _selectedIndex = 5),
      ),
      DiscoveryPage(
        category: DiscoveryCategory.anime,
        onOpenSearch: () => setState(() => _selectedIndex = 5),
      ),
      const WatchlistPage(),
      const SearchPage(),
      const ProviderManagementPage(),
      const AboutPage(),
      const UserDashboardPage(),
    ];

    final mobilePages = <Widget>[
      DiscoveryPage(
        category: DiscoveryCategory.all,
        onOpenSearch: () => setState(() => _selectedIndex = 1),
      ),
      const SearchPage(),
      const WatchlistPage(),
      const ProviderManagementPage(),
      const UserDashboardPage(),
    ];

    return MaterialApp(
      title: 'Flixora',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: DetailsColors.background,
        canvasColor: DetailsColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: DetailsColors.accent,
          brightness: Brightness.dark,
          surface: DetailsColors.surface,
        ),
        useMaterial3: true,
      ),
      home: LayoutBuilder(
        builder: (context, constraints) {
          final useTopNav = constraints.maxWidth >= 600;
          if (useTopNav) {
            final safeIndex = _selectedIndex.clamp(0, desktopPages.length - 1);
            return Scaffold(
              backgroundColor: DetailsColors.background,
              body: Column(
                children: [
                  FlixoraTopNav(
                    selectedIndex: safeIndex,
                    isAuthenticated: !currentAccount.isGuest,
                    onSelectIndex: (idx) =>
                        setState(() => _selectedIndex = idx),
                  ),
                  Expanded(child: desktopPages[safeIndex]),
                ],
              ),
            );
          }

          final mobileIndex = _selectedIndex.clamp(0, mobilePages.length - 1);
          return Scaffold(
            backgroundColor: DetailsColors.background,
            body: mobilePages[mobileIndex],
            bottomNavigationBar: NavigationBar(
              backgroundColor: DetailsColors.surface,
              indicatorColor: DetailsColors.accent.withValues(alpha: 0.22),
              selectedIndex: mobileIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _selectedIndex = idx),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home_rounded),
                  label: 'Discover',
                ),
                NavigationDestination(
                  icon: Icon(Icons.search_rounded),
                  label: 'Search',
                ),
                NavigationDestination(
                  icon: Icon(Icons.bookmark_outline_rounded),
                  selectedIcon: Icon(Icons.bookmark_rounded),
                  label: 'Watchlist',
                ),
                NavigationDestination(
                  icon: Icon(Icons.dns_outlined),
                  selectedIcon: Icon(Icons.dns_rounded),
                  label: 'Providers',
                ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline_rounded),
                  selectedIcon: Icon(Icons.person_rounded),
                  label: 'Dashboard',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
