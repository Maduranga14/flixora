import 'dart:async';

import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/embed_demo/presentation/widgets/cinematic_embed_chrome.dart';
import 'package:flixora/features/embed_demo/presentation/widgets/embed_episode_drawer.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/data/dynamic/dynamic_embed_source_provider.dart';
import 'package:flixora/features/playback/data/dynamic/dynamic_http_source_provider.dart';
import 'package:flixora/features/playback/domain/authorized_embed_playback_config.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
import 'package:flixora/features/playback/domain/embed_origin_policy.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flixora/features/playback/presentation/embed/authorized_embed_controller.dart';
import 'package:flixora/features/playback/presentation/pages/authorized_embed_playback_page.dart';
import 'package:flixora/features/playback/presentation/pages/playback_page.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyVideoBackend implements VideoPlayerBackend {
  final StreamController<PlaybackState> _ctrl =
      StreamController<PlaybackState>.broadcast();
  final PlaybackState _state = const PlaybackState();
  int openCalls = 0;
  int stopCalls = 0;

  @override
  Stream<PlaybackState> get stateStream => _ctrl.stream;

  @override
  PlaybackState get currentState => _state;

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {
    openCalls++;
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    await _ctrl.close();
  }
}

void main() {
  AuthorizedEmbedPlaybackConfig buildConfig({
    bool allowSubframeHttps = false,
    Set<String> allowedSubframeOrigins = const <String>{},
    bool isAuthorized = true,
  }) {
    return AuthorizedEmbedPlaybackConfig(
      source: PlayableSource(
        id: 'embed_1',
        providerName: 'Embed One',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/movie/550'),
        label: 'Embed One (Embed)',
        license: SourceLicenseInfo(
          name: 'explicit',
          isAuthorized: isAuthorized,
        ),
      ),
      allowedOrigins: const <String>{'https://player.example.org'},
      allowSubframeHttps: allowSubframeHttps,
      allowedSubframeOrigins: allowedSubframeOrigins,
      mediaTitle: 'Fight Club',
    );
  }

  group('AuthorizedEmbedGuard security controls', () {
    test('enforces main-frame origins, redirects, subframe rules, and dangerous schemes', () {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(
          allowSubframeHttps: true,
          allowedSubframeOrigins: const <String>{'https://cdn-frame.example.org'},
        ),
      );
      addTearDown(guard.dispose);

      expect(guard.initialUri, isNotNull);

      // Approved main-frame origin allowed
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://player.example.org/watch/550'),
          isMainFrame: true,
        ),
        isTrue,
      );

      // Unapproved main-frame redirect blocked and surfaced as error
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://evil.example.net/redirect'),
          isMainFrame: true,
          isRedirect: true,
        ),
        isFalse,
      );
      expect(guard.status, EmbedPlaybackStatus.error);
      expect(
        guard.securityEvents.last.type,
        EmbedSecurityEventType.redirectBlocked,
      );

      // Unlisted HTTPS subframe blocked; explicit subframe origin allowed
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://unlisted.example.org/frame'),
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://cdn-frame.example.org/frame'),
          isMainFrame: false,
        ),
        isTrue,
      );

      // Dangerous schemes blocked
      for (final bad in const <String>[
        'file:///etc/passwd',
        'javascript:alert(1)',
        'intent://open/#Intent;end',
        'data:text/html,hi',
      ]) {
        expect(
          guard.handleNavigationRequest(
            Uri.tryParse(bad),
            isMainFrame: true,
          ),
          isFalse,
        );
      }
    });

    test('blocks popups, downloads, permissions, SSL errors, and handles renderer crashes', () {
      final guard = AuthorizedEmbedGuard(config: buildConfig());
      addTearDown(guard.dispose);

      expect(
        guard.handlePopupRequest(Uri.parse('https://ads.example.net')),
        isFalse,
      );
      expect(
        guard.handleDownloadRequest(Uri.parse('https://player.example.org/a.apk')),
        isFalse,
      );
      expect(guard.handlePermissionRequest(const <String>['CAMERA']), isFalse);

      guard.handleSslError();
      expect(guard.status, EmbedPlaybackStatus.error);
      expect(guard.errorMessage, contains('TLS certificate'));

      guard.handleRendererCrash();
      expect(guard.status, EmbedPlaybackStatus.crashed);
      expect(guard.errorMessage, contains('stopped unexpectedly'));

      expect(
        guard.securityEvents.map((e) => e.type),
        containsAll(<EmbedSecurityEventType>[
          EmbedSecurityEventType.popupBlocked,
          EmbedSecurityEventType.downloadBlocked,
          EmbedSecurityEventType.permissionDenied,
          EmbedSecurityEventType.sslError,
          EmbedSecurityEventType.rendererCrash,
        ]),
      );

      // Retry resets back to loading state
      expect(guard.retry(), isTrue);
      expect(guard.status, EmbedPlaybackStatus.loading);
      expect(guard.errorMessage, isNull);
    });

    test('rejects unauthorized embed source on initialization', () {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(isAuthorized: false),
      );
      addTearDown(guard.dispose);

      expect(guard.initialUri, isNull);
      expect(guard.status, EmbedPlaybackStatus.error);
    });

    test('builds hardened InAppWebViewSettings with incognito and disabled JS/files/popups', () {
      final defaultSettings =
          AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(buildConfig());
      expect(defaultSettings.incognito, isTrue);
      expect(defaultSettings.javaScriptEnabled, isFalse);
      expect(defaultSettings.domStorageEnabled, isFalse);
      expect(defaultSettings.databaseEnabled, isFalse);
      expect(defaultSettings.javaScriptCanOpenWindowsAutomatically, isFalse);
      expect(defaultSettings.supportMultipleWindows, isFalse);
      expect(defaultSettings.allowFileAccess, isFalse);
      expect(defaultSettings.allowContentAccess, isFalse);
      expect(defaultSettings.allowFileAccessFromFileURLs, isFalse);
      expect(defaultSettings.allowUniversalAccessFromFileURLs, isFalse);
      expect(defaultSettings.useShouldOverrideUrlLoading, isTrue);
      expect(defaultSettings.useOnDownloadStart, isTrue);

      final jsEnabledConfig = AuthorizedEmbedPlaybackConfig(
        source: buildConfig().source,
        allowedOrigins: const <String>{'https://player.example.org'},
        allowJavaScript: true,
      );
      final jsSettings =
          AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(jsEnabledConfig);
      expect(jsSettings.incognito, isTrue);
      expect(jsSettings.javaScriptEnabled, isTrue);
      expect(jsSettings.domStorageEnabled, isTrue);
      expect(jsSettings.databaseEnabled, isTrue);
      expect(jsSettings.allowsInlineMediaPlayback, isTrue);
      expect(jsSettings.javaScriptCanOpenWindowsAutomatically, isFalse);
      expect(jsSettings.supportMultipleWindows, isFalse);
    });

    test('onProgressChanged(100) completes loading state', () {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(guard.dispose);

      expect(guard.status, EmbedPlaybackStatus.loading);
      guard.onProgressChanged(50);
      expect(guard.status, EmbedPlaybackStatus.loading);
      guard.onProgressChanged(100);
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(guard.progress, 100);
    });

    test('loadTimeout terminates infinite loading with error and security event', () async {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
        loadTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(guard.dispose);

      expect(guard.status, EmbedPlaybackStatus.loading);
      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(guard.status, EmbedPlaybackStatus.error);
      expect(guard.errorMessage, 'Timed out waiting for embed page to load.');
      expect(
        guard.securityEvents.any((e) => e.type == EmbedSecurityEventType.loadTimeout),
        isTrue,
      );
    });

    test('loadTimeout after 66% DOMContentLoaded reveals player instead of fatal error', () async {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
        loadTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(guard.dispose);

      guard.onProgressChanged(66);
      expect(guard.status, EmbedPlaybackStatus.loading);
      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(guard.errorMessage, isNull);
      expect(
        guard.securityEvents.any(
          (e) =>
              e.type == EmbedSecurityEventType.loadTimeout &&
              e.detail.contains('load_timeout_after_dom_interactive'),
        ),
        isTrue,
      );
    });

    test('records webViewCreated, loadStarted, loadFinished, and handles unavailable runtime', () {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(guard.dispose);

      guard.onWebViewCreated();
      guard.onPageStarted();
      guard.onPageFinished();
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(
        guard.securityEvents.map((e) => e.type).toList(),
        containsAll(<EmbedSecurityEventType>[
          EmbedSecurityEventType.webViewCreated,
          EmbedSecurityEventType.loadStarted,
          EmbedSecurityEventType.loadFinished,
        ]),
      );

      final unavailableGuard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(unavailableGuard.dispose);
      unavailableGuard.onWebViewUnavailable('WebView2 missing');
      expect(unavailableGuard.status, EmbedPlaybackStatus.error);
      expect(unavailableGuard.errorMessage, 'WebView2 missing');
    });

    test('distinguishes document load from player initialization when JS disabled or subframes blocked', () {
      // JS disabled + blocked subframe -> ready document, explicit diagnostic warning
      final jsDisabledGuard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(jsDisabledGuard.dispose);
      jsDisabledGuard.handleNavigationRequest(
        Uri.parse('https://cdn.example.org/frame'),
        isMainFrame: false,
      );
      jsDisabledGuard.onProgressChanged(100);
      expect(jsDisabledGuard.status, EmbedPlaybackStatus.ready);
      expect(jsDisabledGuard.blockedSubframeCount, 1);
      expect(jsDisabledGuard.diagnosticSummary, contains('JavaScript is disabled'));
      expect(jsDisabledGuard.diagnosticSummary, contains('1 subframe navigation(s) were blocked'));

      // JS enabled + blocked subframe -> warns about blocked inner frame
      final jsEnabledGuard = AuthorizedEmbedGuard(
        config: AuthorizedEmbedPlaybackConfig(
          source: buildConfig().source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
        ),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(jsEnabledGuard.dispose);
      jsEnabledGuard.handleNavigationRequest(
        Uri.parse('https://cdn.example.org/frame'),
        isMainFrame: false,
      );
      jsEnabledGuard.onPageFinished();
      expect(jsEnabledGuard.blockedSubframeCount, 1);
      expect(jsEnabledGuard.diagnosticSummary, contains('inner player frame may be blank'));
    });

    test('records HTTP errors and redacts sensitive query parameters in diagnostic events', () {
      final guard = AuthorizedEmbedGuard(
        config: AuthorizedEmbedPlaybackConfig(
          source: PlayableSource(
            id: 'embed_q',
            providerName: 'Embed Q',
            type: SourceType.embeddedDeferred,
            uri: Uri.parse(
              'https://player.example.org/embed/550?token=secret_123',
            ),
            license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
          ),
          allowedOrigins: const <String>{'https://player.example.org'},
        ),
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(guard.dispose);

      guard.handleNavigationRequest(
        Uri.parse('https://player.example.org/embed/550?token=secret_123'),
        isMainFrame: true,
      );
      expect(guard.securityEvents.last.detail, isNot(contains('secret_123')));

      guard.onReceivedHttpError(
        statusCode: 404,
        isMainFrame: true,
        url: Uri.parse('https://player.example.org/embed/550?token=secret_123'),
      );
      expect(guard.status, EmbedPlaybackStatus.error);
      expect(guard.errorMessage, 'Embed provider returned HTTP 404.');
      expect(guard.securityEvents.last.detail, isNot(contains('secret_123')));
    });
  });

  group('AuthorizedEmbedPlaybackPage & PlaybackPage integration', () {
    testWidgets('AuthorizedEmbedPlaybackPage disposes guard and surfaces crash/retry UI', (tester) async {
      late AuthorizedEmbedGuard capturedGuard;
      var disposeCallbackTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: AuthorizedEmbedPlaybackPage(
            config: buildConfig(),
            webViewHostBuilder: (_, guard, onDispose) {
              capturedGuard = guard;
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Fight Club'), findsNWidgets(2));
      expect(find.byType(CinematicTopBar), findsOneWidget);
      expect(find.byType(CinematicLoadingOverlay), findsOneWidget);
      expect(
        find.textContaining('Embedded WebView (Progress & Subtitles Unavailable)'),
        findsOneWidget,
      );

      capturedGuard.handleRendererCrash();
      await tester.pump();
      expect(find.byType(CinematicErrorPanel), findsOneWidget);
      expect(
        find.text('Embedded player renderer stopped unexpectedly.'),
        findsOneWidget,
      );
      expect(find.text('Try Again'), findsOneWidget);

      await tester.tap(find.text('Try Again'));
      await tester.pump();
      expect(capturedGuard.status, EmbedPlaybackStatus.loading);

      // Unmounting disposes the guard cleanly
      await tester.pumpWidget(const SizedBox.shrink());
      expect(capturedGuard.isDisposed, isTrue);
      expect(disposeCallbackTriggered, isFalse);
    });

    testWidgets('AuthorizedEmbedPlaybackPage switches embed source and disposes previous guard cleanly', (tester) async {
      final guards = <AuthorizedEmbedGuard>[];
      final cfg1 = buildConfig();
      final cfg2 = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'embed_2',
          providerName: 'Embed Two',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://alt.example.org/embed/movie/550'),
          label: 'Embed Two (Embed)',
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://alt.example.org'},
        mediaTitle: 'Fight Club',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AuthorizedEmbedPlaybackPage(
            config: cfg1,
            availableEmbedConfigs: <AuthorizedEmbedPlaybackConfig>[cfg1, cfg2],
            webViewHostBuilder: (_, guard, _) {
              if (!guards.contains(guard)) guards.add(guard);
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      );
      await tester.pump();
      expect(guards.length, 1);
      expect(guards.first.isDisposed, isFalse);

      await tester.tap(find.byTooltip('Switch provider'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Embed Two'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(guards.length, 2);
      expect(guards.first.isDisposed, isTrue);
      expect(guards.last.isDisposed, isFalse);
      expect(
        guards.last.initialUri.toString(),
        'https://alt.example.org/embed/movie/550',
      );
    });

    testWidgets('PlaybackPage never auto-launches embed on direct failure and requires explicit user tap', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final logger = StructuredAppLogger(verbose: false);
      final backend = _SpyVideoBackend();
      final registry = StreamingProviderRegistry();

      registry.register(
        DynamicEmbedSourceProvider(
          registration: DynamicProviderRegistration(
            config: const AdminProviderConfig(
              id: 'embed_one',
              name: 'Embed One',
              enabled: true,
              supportedTypes: <String>['movie'],
              supportedFormats: <String>['embedded_deferred'],
            ),
            spec: const DynamicProviderSpec(
              specVersion: '1.0',
              integrationType: ProviderIntegrationType.dynamicEmbedTemplate,
              authMode: ProviderAuthMode.none,
              apiBaseUrl: 'https://player.example.org',
              embedTemplate: DynamicEmbedTemplateSpec(
                requireAuthorizedEndpoint: true,
              ),
            ),
            endpoints: const <AdminPlaybackEndpoint>[
              AdminPlaybackEndpoint(
                id: 'embed_one_movie',
                providerId: 'embed_one',
                contentType: 'movie',
                apiBaseUrl: 'https://player.example.org',
                embedUrlTemplate:
                    'https://player.example.org/embed/movie/{tmdb_id}',
                licensePolicy: 'explicit',
                enabled: true,
              ),
            ],
          ),
          logger: logger,
        ),
      );

      final coordinator = DefaultPlaybackCoordinator(
        providers: const [],
        registry: registry,
        backend: backend,
        logger: logger,
      );

      addTearDown(() async {
        await registry.dispose();
        await db.close();
      });

      const movie = MediaItem(
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appLoggerProvider.overrideWithValue(logger),
            streamingProviderRegistryProvider.overrideWithValue(registry),
            playbackCoordinatorProvider.overrideWithValue(coordinator),
          ],
          child: const MaterialApp(
            home: PlaybackPage(item: movie),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Must NOT auto-launch AuthorizedEmbedPlaybackPage or send embed to MediaKit
      expect(find.byType(PlaybackPage), findsOneWidget);
      expect(find.byType(AuthorizedEmbedPlaybackPage), findsNothing);
      expect(backend.openCalls, 0);

      // Explicit embed option is presented to user
      expect(find.text('Authorized Embed Players (WebView)'), findsOneWidget);
      expect(find.text('Open Embed One (Embed)'), findsOneWidget);

      // Explicit tap stops MediaKit and opens AuthorizedEmbedPlaybackPage
      await tester.tap(find.text('Open Embed One (Embed)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(backend.stopCalls, greaterThanOrEqualTo(1));
      expect(backend.openCalls, 0);
      expect(find.byType(AuthorizedEmbedPlaybackPage), findsOneWidget);
    });

    testWidgets('AuthorizedEmbedPlaybackPage restores TV episode side panel and switches episodes on same provider', (tester) async {
      final guards = <AuthorizedEmbedGuard>[];
      final ep1Cfg = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'embed_tv',
          providerName: 'Embed TV',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://player.example.org/embed/tv/1399/1/1'),
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://player.example.org'},
        mediaTitle: 'Winter Is Coming',
        seasonNumber: 1,
        episodeNumber: 1,
      );
      final ep2Cfg = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'embed_tv',
          providerName: 'Embed TV',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://player.example.org/embed/tv/1399/1/2'),
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://player.example.org'},
        mediaTitle: 'The Kingsroad',
        seasonNumber: 1,
        episodeNumber: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mediaDetailsProvider.overrideWith(
              (ref, key) async => const Success<MediaItem>(
                MediaItem(
                  externalId: '1399',
                  provider: MetadataProviderId.tmdb,
                  mediaType: MediaType.tv,
                  title: 'Game of Thrones',
                  seasons: <SeasonSummary>[
                    SeasonSummary(seasonNumber: 1, name: 'Season 1', episodeCount: 2),
                  ],
                ),
              ),
            ),
            tvSeasonEpisodesProvider.overrideWith(
              (ref, key) async => const Success<List<EpisodeSummary>>(<EpisodeSummary>[
                EpisodeSummary(seasonNumber: 1, episodeNumber: 1, name: 'Winter Is Coming'),
                EpisodeSummary(seasonNumber: 1, episodeNumber: 2, name: 'The Kingsroad'),
              ]),
            ),
          ],
          child: MaterialApp(
            home: AuthorizedEmbedPlaybackPage(
              config: ep1Cfg,
              availableEmbedConfigs: <AuthorizedEmbedPlaybackConfig>[ep1Cfg],
              tvId: '1399',
              episodeConfigsLoader: (ep) async =>
                  ep.episodeNumber == 2 ? <AuthorizedEmbedPlaybackConfig>[ep2Cfg] : <AuthorizedEmbedPlaybackConfig>[ep1Cfg],
              webViewHostBuilder: (_, guard, _) {
                if (!guards.contains(guard)) guards.add(guard);
                return const ColoredBox(color: Colors.black);
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('Episodes'), findsOneWidget);
      await tester.tap(find.byTooltip('Episodes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(EmbedEpisodeSidePanel), findsOneWidget);
      expect(find.text('The Kingsroad'), findsOneWidget);

      await tester.tap(find.text('The Kingsroad'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(guards.length, 2);
      expect(guards.first.isDisposed, isTrue);
      expect(guards.last.initialUri.toString(), 'https://player.example.org/embed/tv/1399/1/2');
    });

    test('protects against stale callbacks after dispose and handles post-load CONNECTION_ABORTED, subframe errors, console errors, and main-frame navigations', () {
      final guard = AuthorizedEmbedGuard(
        config: buildConfig(),
        logger: StructuredAppLogger(verbose: false),
      );

      // Subframe resource error does not fail main document.
      guard.onWebResourceError(
        'net::ERR_FAILED',
        isMainFrame: false,
        url: Uri.parse('https://cdn.example.org/sub.js?token=abc'),
      );
      expect(guard.status, EmbedPlaybackStatus.loading);
      expect(
        guard.securityEvents.last.type,
        EmbedSecurityEventType.subframeResourceError,
      );
      expect(guard.securityEvents.last.detail, isNot(contains('token=abc')));

      // Pre-load CONNECTION_ABORTED is still fatal.
      guard.onWebResourceError(
        'net::ERR_ABORTED',
        isMainFrame: true,
        isConnectionAborted: true,
        url: Uri.parse('https://player.example.org/embed/movie/550'),
      );
      expect(guard.status, EmbedPlaybackStatus.error);

      // Retry -> ready -> post-load CONNECTION_ABORTED is suppressed with diagnostic event.
      expect(guard.retry(), isTrue);
      guard.onPageStarted(
        url: Uri.parse('https://player.example.org/embed/movie/550'),
        isMainFrame: true,
      );
      guard.onPageFinished(
        url: Uri.parse('https://player.example.org/embed/movie/550'),
      );
      expect(guard.status, EmbedPlaybackStatus.ready);

      guard.onWebResourceError(
        'net::ERR_ABORTED',
        isMainFrame: true,
        isConnectionAborted: true,
        url: Uri.parse('https://player.example.org/embed/movie/550?sid=secret'),
      );
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(
        guard.securityEvents.last.type,
        EmbedSecurityEventType.connectionAbortedSuppressed,
      );
      expect(guard.securityEvents.last.detail, isNot(contains('sid=secret')));

      // Post-ready blocked main-frame ad redirect is cancelled without tearing
      // down the already-loaded player, and its resulting CONNECTION_ABORTED
      // is suppressed.
      final adAllowed = guard.handleNavigationRequest(
        Uri.parse('https://ad.unapproved.example/click?id=99'),
        isMainFrame: true,
      );
      expect(adAllowed, isFalse);
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(
        guard.securityEvents.last.type,
        EmbedSecurityEventType.navBlocked,
      );
      guard.onWebResourceError(
        'Indicates that the connection was stopped.',
        isMainFrame: true,
        isConnectionAborted: true,
        url: Uri.parse('https://player.example.org/embed/movie/550'),
      );
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(
        guard.securityEvents.last.type,
        EmbedSecurityEventType.connectionAbortedSuppressed,
      );

      // Duplicate/same-URL onPageStarted does not regress ready -> loading.
      guard.onPageStarted(
        url: Uri.parse('https://player.example.org/embed/movie/550'),
        isMainFrame: true,
      );
      expect(guard.status, EmbedPlaybackStatus.ready);

      // Legitimate new main-frame URL updates state to loading, then ready.
      guard.onPageStarted(
        url: Uri.parse('https://player.example.org/embed/movie/550/v2'),
        isMainFrame: true,
      );
      expect(guard.status, EmbedPlaybackStatus.loading);
      guard.onPageFinished(
        url: Uri.parse('https://player.example.org/embed/movie/550/v2'),
      );
      expect(guard.status, EmbedPlaybackStatus.ready);

      // Console error is sanitized and truncated to <= 160 chars.
      final longMsg =
          'Uncaught Error at https://player.example.org/app.js?token=xyz123 '
          'Bearer my_jwt_secret_token ${'x' * 200}';
      guard.onConsoleError(longMsg);
      final consoleEv = guard.securityEvents.last;
      expect(consoleEv.type, EmbedSecurityEventType.consoleError);
      expect(consoleEv.detail.length, lessThanOrEqualTo(160));
      expect(consoleEv.detail, isNot(contains('xyz123')));
      expect(consoleEv.detail, isNot(contains('my_jwt_secret_token')));

      // Stale callbacks after dispose are ignored.
      final eventsBeforeDispose = guard.securityEvents.length;
      guard.dispose();
      guard.onPageStarted(url: Uri.parse('https://player.example.org/x'));
      guard.onPageFinished();
      guard.onWebResourceError('fatal');
      guard.onConsoleError('late error');
      expect(guard.status, EmbedPlaybackStatus.ready);
      expect(guard.securityEvents.length, eventsBeforeDispose + 1); // only disposed
    });

    testWidgets('handles F11/Escape fullscreen toggle and restores keyboard focus after sheets and provider switches', (tester) async {
      final guards = <AuthorizedEmbedGuard>[];
      final cfg1 = buildConfig();
      final cfg2 = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'embed_2',
          providerName: 'Embed Two',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://alt.example.org/embed/movie/550'),
          label: 'Embed Two (Embed)',
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://alt.example.org'},
        mediaTitle: 'Fight Club',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AuthorizedEmbedPlaybackPage(
            config: cfg1,
            availableEmbedConfigs: <AuthorizedEmbedPlaybackConfig>[cfg1, cfg2],
            webViewHostBuilder: (_, guard, _) {
              if (!guards.contains(guard)) guards.add(guard);
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Page focus node should hold focus initially.
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'AuthorizedEmbedPageFocus');

      // F11 enters fullscreen (hides CinematicTopBar, shows CinematicFullscreenOverlay).
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(find.byType(CinematicTopBar), findsNothing);
      expect(find.byType(CinematicFullscreenOverlay), findsOneWidget);

      // Escape exits fullscreen cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(find.byType(CinematicTopBar), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'AuthorizedEmbedPageFocus');

      // Opening and closing Diagnostics sheet via More options menu restores focus.
      await tester.tap(find.byTooltip('More options'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Diagnostics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Embed Security & Load Diagnostics'), findsOneWidget);
      Navigator.of(tester.element(find.text('Embed Security & Load Diagnostics'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'AuthorizedEmbedPageFocus');

      // Switching provider disposes old guard without navBlocked and restores focus.
      await tester.tap(find.byTooltip('Switch provider'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Embed Two'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(guards.length, 2);
      expect(guards.first.isDisposed, isTrue);
      expect(
        guards.first.securityEvents.any((e) => e.type == EmbedSecurityEventType.navBlocked),
        isFalse,
      );
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'AuthorizedEmbedPageFocus');

      // Clicking Reload in normal view restores focus to the page/player.
      await tester.tap(find.byTooltip('Reload'));
      await tester.pump();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'AuthorizedEmbedPageFocus');

      // Entering fullscreen and unmounting/popping directly must not throw
      // setState() during dispose().
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(find.byType(CinematicFullscreenOverlay), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(guards.last.isDisposed, isTrue);
    });

    test('buildInAppWebViewSettings configures popup blocking without disabling JavaScript', () {
      final baseSource = PlayableSource(
        id: 'embed_popups',
        providerName: 'Embed Popups',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/movie/550'),
        license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
      );

      final blockedSettings = AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(
        AuthorizedEmbedPlaybackConfig(
          source: baseSource,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          blockPopups: true,
        ),
      );
      expect(blockedSettings.javaScriptEnabled, isTrue);
      expect(blockedSettings.domStorageEnabled, isTrue);
      expect(blockedSettings.javaScriptCanOpenWindowsAutomatically, isFalse);
      expect(blockedSettings.supportMultipleWindows, isTrue);

      final defaultSettings = AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(
        AuthorizedEmbedPlaybackConfig(
          source: baseSource,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          blockPopups: false,
        ),
      );
      expect(defaultSettings.javaScriptEnabled, isTrue);
      expect(defaultSettings.javaScriptCanOpenWindowsAutomatically, isFalse);
      expect(defaultSettings.supportMultipleWindows, isFalse);
    });

    test('AuthorizedEmbedGuard blocks popups, sanitizes URLs, and suppresses Windows follow-up load when blockPopups=true', () {
      final source = PlayableSource(
        id: 'embed_popups',
        providerName: 'Embed Popups',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/movie/550'),
        license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
      );

      final enabledGuard = AuthorizedEmbedGuard(
        config: AuthorizedEmbedPlaybackConfig(
          source: source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          blockPopups: true,
        ),
        isWindowsOverride: true,
      );
      enabledGuard.onPageFinished(url: source.uri);

      final sameOriginPopup = Uri.parse(
        'https://player.example.org/popup?token=secret123',
      );
      expect(enabledGuard.handlePopupRequest(sameOriginPopup), isFalse);
      expect(
        enabledGuard.securityEvents.last.detail,
        'https://player.example.org/popup?#',
      );
      expect(
        enabledGuard.securityEvents.last.detail.contains('secret123'),
        isFalse,
      );
      // Windows defaultBehaviour follow-up loadUrl for the popup must be suppressed
      expect(
        enabledGuard.handleNavigationRequest(
          sameOriginPopup,
          isMainFrame: true,
        ),
        isFalse,
      );
      // Legitimate ready player state remains intact
      expect(enabledGuard.status, EmbedPlaybackStatus.ready);
      enabledGuard.dispose();

      // blockPopups=false preserves existing Windows follow-up navigation behavior
      final disabledGuard = AuthorizedEmbedGuard(
        config: AuthorizedEmbedPlaybackConfig(
          source: source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          blockPopups: false,
        ),
        isWindowsOverride: true,
      );
      expect(disabledGuard.handlePopupRequest(sameOriginPopup), isFalse);
      expect(
        disabledGuard.handleNavigationRequest(
          sameOriginPopup,
          isMainFrame: true,
        ),
        isTrue,
      );
      disabledGuard.dispose();
    });

    test('buildInitialUserScripts attaches ad filter only when enabled and JS allowed, scoped to permitted origins', () {
      final source = PlayableSource(
        id: 'embed_ad_filter',
        providerName: 'Embed Ad Filter',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/550'),
        license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
      );

      // Disabled by default -> no UserScripts
      final disabled = AuthorizedEmbedPlaybackPage.buildInitialUserScripts(
        AuthorizedEmbedPlaybackConfig(
          source: source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
        ),
      );
      expect(disabled, isEmpty);

      // JavaScript disabled -> no UserScripts even if blockAdOverlays is true
      final jsDisabledConfig = AuthorizedEmbedPlaybackConfig(
        source: source,
        allowedOrigins: const <String>{'https://player.example.org'},
        allowJavaScript: false,
        blockAdOverlays: true,
        adOverlaySelectors: const <String>['.ad-overlay'],
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInitialUserScripts(jsDisabledConfig),
        isEmpty,
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(jsDisabledConfig)
            .javaScriptEnabled,
        isFalse,
      );

      // Main-frame only when subframes are disabled
      final mainOnlyScripts =
          AuthorizedEmbedPlaybackPage.buildInitialUserScripts(
        AuthorizedEmbedPlaybackConfig(
          source: source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          blockAdOverlays: true,
          adOverlaySelectors: const <String>['.ad-overlay'],
        ),
      );
      expect(mainOnlyScripts.length, 1);
      final mainScript = mainOnlyScripts.single;
      expect(mainScript.groupName, 'flixora_ad_overlay_filter');
      expect(mainScript.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_START);
      expect(mainScript.forMainFrameOnly, isTrue);
      expect(
        mainScript.allowedOriginRules,
        const <String>{'https://player.example.org'},
      );
      expect(
        mainScript.source,
        contains('var allowedOrigins = ["https://player.example.org"];'),
      );

      // Permitted subframes enabled -> forMainFrameOnly=false and exact permitted origins
      final subframeScripts =
          AuthorizedEmbedPlaybackPage.buildInitialUserScripts(
        AuthorizedEmbedPlaybackConfig(
          source: source,
          allowedOrigins: const <String>{'https://player.example.org'},
          allowJavaScript: true,
          allowSubframeHttps: true,
          allowedSubframeOrigins: const <String>{'https://cdn-frame.example.org'},
          blockAdOverlays: true,
        ),
      );
      expect(subframeScripts.length, 1);
      final subScript = subframeScripts.single;
      expect(subScript.forMainFrameOnly, isFalse);
      expect(
        subScript.allowedOriginRules,
        const <String>{
          'https://player.example.org',
          'https://cdn-frame.example.org',
        },
      );
      expect(subScript.allowedOriginRules.contains('*'), isFalse);
    });

    test('enforces nested subframe origin policy, about:blank, dangerous schemes, and disposal safety', () {
      const mainOrigins = <String>{'https://player.example.org'};
      const subframeOrigins = <String>{'https://cdn-frame.example.org'};

      // Explicitly authorized nested subframe origin allowed when enabled
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('https://cdn-frame.example.org/nested/player'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
          allowSubframeHttps: true,
          allowedSubframeOrigins: subframeOrigins,
        ),
        isTrue,
      );

      // Unauthorized nested third-party origins rejected
      for (final bad in const <String>[
        'https://stellardraftnexus.com/ad',
        'https://pagedecipient.org/frame',
        'https://mc.yandex.ru/pixel',
        'http://cdn-frame.example.org/insecure',
        'javascript:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        'blob:https://cdn-frame.example.org/123',
        'file:///etc/passwd',
      ]) {
        expect(
          EmbedOriginPolicy.isAllowedNavigation(
            Uri.tryParse(bad),
            isMainFrame: false,
            allowedOrigins: mainOrigins,
            allowSubframeHttps: true,
            allowedSubframeOrigins: subframeOrigins,
          ),
          isFalse,
          reason: '$bad must be blocked in nested subframes',
        );
      }

      // about:blank preserved for subframes
      expect(
        EmbedOriginPolicy.isAllowedNavigation(
          Uri.parse('about:blank'),
          isMainFrame: false,
          allowedOrigins: mainOrigins,
          allowSubframeHttps: false,
        ),
        isTrue,
      );

      // Guard rejects unauthorized nested navigation and handles disposal safely
      final guard = AuthorizedEmbedGuard(
        config: AuthorizedEmbedPlaybackConfig(
          source: PlayableSource(
            id: 'embed_nested',
            providerName: 'Embed Nested',
            type: SourceType.embeddedDeferred,
            uri: Uri.parse('https://player.example.org/embed/550'),
            license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
          ),
          allowedOrigins: mainOrigins,
          allowJavaScript: true,
          allowSubframeHttps: true,
          allowedSubframeOrigins: subframeOrigins,
        ),
      );
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://stellardraftnexus.com/ad?token=secret'),
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(guard.blockedSubframeCount, 1);
      expect(
        guard.securityEvents.last.detail.contains('secret'),
        isFalse,
      );

      guard.dispose();
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://cdn-frame.example.org/nested/player'),
          isMainFrame: false,
        ),
        isFalse,
      );
    });

    test('synthetic HTTPS wrapper interception, origin scoping, and directNavigation isolation', () {
      final source = PlayableSource(
        id: 'embed_wrapper_test',
        providerName: 'Wrapper Embed',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/550'),
        license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
      );

      final directCfg = AuthorizedEmbedPlaybackConfig(
        source: source,
        allowedOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.directNavigation,
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(directCfg)
            .useShouldInterceptRequest,
        isFalse,
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInitialUrlRequest(
          directCfg,
          source.uri,
        ).url.toString(),
        'https://player.example.org/embed/550',
      );
      expect(
        AuthorizedEmbedPlaybackPage.handleWrapperInterceptRequest(
          config: directCfg,
          request: WebResourceRequest(
            url: WebUri('https://flixora-embed-wrapper.invalid/'),
            isForMainFrame: true,
          ),
        ),
        isNull,
      );

      final directGuard = AuthorizedEmbedGuard(config: directCfg);
      expect(
        directGuard.handleNavigationRequest(
          Uri.parse('https://flixora-embed-wrapper.invalid/'),
          isMainFrame: true,
        ),
        isFalse,
      );
      directGuard.dispose();

      final wrapperCfg = AuthorizedEmbedPlaybackConfig(
        source: source,
        allowedOrigins: const <String>{'https://player.example.org'},
        allowJavaScript: true,
        allowSubframeHttps: true,
        allowedSubframeOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.iframeWrapper,
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(wrapperCfg)
            .useShouldInterceptRequest,
        isTrue,
      );
      expect(
        AuthorizedEmbedPlaybackPage.buildInitialUrlRequest(
          wrapperCfg,
          source.uri,
        ).url.toString(),
        'https://flixora-embed-wrapper.invalid/',
      );

      // Intercepts exact synthetic URL on main frame (Android isForMainFrame=true & Windows null)
      for (final mainFrameFlag in <bool?>[true, null]) {
        final res = AuthorizedEmbedPlaybackPage.handleWrapperInterceptRequest(
          config: wrapperCfg,
          request: WebResourceRequest(
            url: WebUri('https://flixora-embed-wrapper.invalid/'),
            isForMainFrame: mainFrameFlag,
          ),
        );
        expect(res, isNotNull);
        expect(res!.statusCode, 200);
        expect(res.contentType, 'text/html');
        expect(
          String.fromCharCodes(res.data!),
          contains('<iframe src="https://player.example.org/embed/550"'),
        );
      }

      // Does not intercept subframe requests even for synthetic URL
      expect(
        AuthorizedEmbedPlaybackPage.handleWrapperInterceptRequest(
          config: wrapperCfg,
          request: WebResourceRequest(
            url: WebUri('https://flixora-embed-wrapper.invalid/'),
            isForMainFrame: false,
          ),
        ),
        isNull,
      );

      // Does not intercept provider URLs, media URLs, or other paths
      for (final otherUrl in const <String>[
        'https://player.example.org/embed/550',
        'https://flixora-embed-wrapper.invalid/other',
        'https://cdn.example.org/video.m3u8',
      ]) {
        expect(
          AuthorizedEmbedPlaybackPage.handleWrapperInterceptRequest(
            config: wrapperCfg,
            request: WebResourceRequest(
              url: WebUri(otherUrl),
              isForMainFrame: true,
            ),
          ),
          isNull,
          reason: '$otherUrl must not be intercepted',
        );
      }

      final guard = AuthorizedEmbedGuard(config: wrapperCfg);
      // Wrapper URL allowed on main frame (non-redirect)
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://flixora-embed-wrapper.invalid/'),
          isMainFrame: true,
        ),
        isTrue,
      );
      // Wrapper URL rejected on redirects and subframes
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://flixora-embed-wrapper.invalid/'),
          isMainFrame: true,
          isRedirect: true,
        ),
        isFalse,
      );
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://flixora-embed-wrapper.invalid/'),
          isMainFrame: false,
        ),
        isFalse,
      );
      // Provider iframe subframe load is allowed
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://player.example.org/embed/550'),
          isMainFrame: false,
        ),
        isTrue,
      );
      // Unauthorized third-party subframe remains blocked
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://evil-ads.example.net/banner'),
          isMainFrame: false,
        ),
        isFalse,
      );
      // Unauthorized main-frame navigation remains blocked
      expect(
        guard.handleNavigationRequest(
          Uri.parse('https://evil.example.net/phish'),
          isMainFrame: true,
        ),
        isFalse,
      );
      guard.dispose();
    });

    test('WrapperInterceptSession enforces one-shot synthetic wrapper response per load/retry and isolates instances', () {
      final authorizedSource = PlayableSource(
        id: 'embed_wrapper_oneshot',
        providerName: 'Wrapper Embed',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/550'),
        license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
      );
      final wrapperCfg = AuthorizedEmbedPlaybackConfig(
        source: authorizedSource,
        allowedOrigins: const <String>{'https://player.example.org'},
        allowJavaScript: true,
        allowSubframeHttps: true,
        allowedSubframeOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.iframeWrapper,
      );
      final wrapperRequest = WebResourceRequest(
        url: WebUri('https://flixora-embed-wrapper.invalid/'),
        isForMainFrame: true,
      );

      // 1. First matching request receives the response; second returns null.
      final session = WrapperInterceptSession(embedMode: EmbedMode.iframeWrapper);
      expect(session.isPending, isTrue);
      final first = session.handleRequest(
        config: wrapperCfg,
        request: wrapperRequest,
      );
      expect(first, isNotNull);
      expect(first!.statusCode, 200);
      expect(session.isPending, isFalse);

      final second = session.handleRequest(
        config: wrapperCfg,
        request: wrapperRequest,
      );
      expect(second, isNull);

      // 2. Retry (reset) permits one new response, then returns null again.
      session.reset(embedMode: EmbedMode.iframeWrapper);
      expect(session.isPending, isTrue);
      final afterRetry = session.handleRequest(
        config: wrapperCfg,
        request: wrapperRequest,
      );
      expect(afterRetry, isNotNull);
      expect(session.isPending, isFalse);
      expect(
        session.handleRequest(config: wrapperCfg, request: wrapperRequest),
        isNull,
      );

      // 3. Invalid provider configuration does not consume the pending state.
      final unauthorizedSource = PlayableSource(
        id: 'embed_wrapper_unauth',
        providerName: 'Unauthorized',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/550'),
        license: const SourceLicenseInfo(name: 'none', isAuthorized: false),
      );
      final unauthorizedCfg = AuthorizedEmbedPlaybackConfig(
        source: unauthorizedSource,
        allowedOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.iframeWrapper,
      );
      final invalidHostCfg = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'embed_wrapper_bad_host',
          providerName: 'Localhost',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://127.0.0.1/embed/550'),
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.iframeWrapper,
      );
      final validationSession = WrapperInterceptSession(
        embedMode: EmbedMode.iframeWrapper,
      );
      expect(
        validationSession.handleRequest(
          config: unauthorizedCfg,
          request: wrapperRequest,
        ),
        isNull,
      );
      expect(validationSession.isPending, isTrue);
      expect(
        validationSession.handleRequest(
          config: invalidHostCfg,
          request: wrapperRequest,
        ),
        isNull,
      );
      expect(validationSession.isPending, isTrue);
      // Valid config still succeeds once.
      expect(
        validationSession.handleRequest(
          config: wrapperCfg,
          request: wrapperRequest,
        ),
        isNotNull,
      );
      expect(validationSession.isPending, isFalse);

      // 4. Direct navigation never intercepts the wrapper URL.
      final directCfg = AuthorizedEmbedPlaybackConfig(
        source: authorizedSource,
        allowedOrigins: const <String>{'https://player.example.org'},
        embedMode: EmbedMode.directNavigation,
      );
      final directSession = WrapperInterceptSession(
        embedMode: EmbedMode.directNavigation,
      );
      expect(directSession.isPending, isFalse);
      expect(
        directSession.handleRequest(
          config: directCfg,
          request: wrapperRequest,
        ),
        isNull,
      );

      // 5. Different playback instances have independent state.
      final instanceA = WrapperInterceptSession(
        embedMode: EmbedMode.iframeWrapper,
      );
      final instanceB = WrapperInterceptSession(
        embedMode: EmbedMode.iframeWrapper,
      );
      expect(
        instanceA.handleRequest(config: wrapperCfg, request: wrapperRequest),
        isNotNull,
      );
      expect(instanceA.isPending, isFalse);
      expect(instanceB.isPending, isTrue);
      expect(
        instanceB.handleRequest(config: wrapperCfg, request: wrapperRequest),
        isNotNull,
      );
      expect(instanceB.isPending, isFalse);
    });
  });
}
