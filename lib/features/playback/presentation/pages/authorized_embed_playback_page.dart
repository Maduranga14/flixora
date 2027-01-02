import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../discovery/domain/media_item.dart';
import '../../../embed_demo/presentation/widgets/cinematic_embed_chrome.dart';
import '../../../embed_demo/presentation/widgets/embed_episode_drawer.dart';
import '../../domain/authorized_embed_playback_config.dart';
import '../../domain/dynamic_provider_spec.dart';
import '../embed/authorized_embed_controller.dart';
import '../embed/embed_ad_overlay_filter_script_builder.dart';
import '../embed/embed_iframe_wrapper_builder.dart';
import '../providers/playback_providers.dart';

/// Builder hook allowing tests to inject a deterministic WebView host widget
/// wired to [guard].
typedef AuthorizedEmbedWebViewHostBuilder = Widget Function(
  BuildContext context,
  AuthorizedEmbedGuard guard,
  VoidCallback onDisposeRegister,
);

/// Per-playback-instance one-shot gate for the synthetic `iframeWrapper`
/// HTML response so it can be served at most once per initial load or retry.
@visibleForTesting
class WrapperInterceptSession {
  WrapperInterceptSession({required EmbedMode embedMode})
    : _pending = embedMode == EmbedMode.iframeWrapper;

  bool _pending;

  bool get isPending => _pending;

  /// Resets the one-shot gate for a new load/retry or provider switch.
  void reset({required EmbedMode embedMode}) {
    _pending = embedMode == EmbedMode.iframeWrapper;
  }

  /// Serves the synthetic wrapper response at most once while pending and
  /// consumes the pending state only after [config] and HTML generation succeed.
  WebResourceResponse? handleRequest({
    required AuthorizedEmbedPlaybackConfig config,
    required WebResourceRequest request,
  }) {
    if (config.embedMode != EmbedMode.iframeWrapper) return null;
    if (!_pending) return null;
    final response = AuthorizedEmbedPlaybackPage.handleWrapperInterceptRequest(
      config: config,
      request: request,
    );
    if (response == null) return null;
    _pending = false;
    return response;
  }
}

/// Sandboxed, cinematic WebView playback page for explicitly selected,
/// authorized `embeddedDeferred` sources on Android and Windows using
/// `flutter_inappwebview`.
///
/// Restores the previous Flixora embed playback UI (16:9 centered stage,
/// [CinematicTopBar], [CinematicFullscreenOverlay], [CinematicLoadingOverlay],
/// [CinematicErrorPanel], provider switcher, and diagnostics) while keeping
/// MediaKit direct playback and all embed security protections strictly intact.
class AuthorizedEmbedPlaybackPage extends StatefulWidget {
  const AuthorizedEmbedPlaybackPage({
    super.key,
    required this.config,
    this.availableEmbedConfigs = const <AuthorizedEmbedPlaybackConfig>[],
    this.tvId,
    this.episodeConfigsLoader,
    this.webViewHostBuilder,
    this.logger,
    this.loadTimeout = const Duration(seconds: 20),
  });

  final AuthorizedEmbedPlaybackConfig config;
  final List<AuthorizedEmbedPlaybackConfig> availableEmbedConfigs;
  final String? tvId;
  final Future<List<AuthorizedEmbedPlaybackConfig>> Function(
    EpisodeSummary episode,
  )? episodeConfigsLoader;
  final AuthorizedEmbedWebViewHostBuilder? webViewHostBuilder;
  final AppLogger? logger;
  final Duration loadTimeout;

  /// Builds the hardened [InAppWebViewSettings] shared across Android and Windows.
  @visibleForTesting
  static InAppWebViewSettings buildInAppWebViewSettings(
    AuthorizedEmbedPlaybackConfig config,
  ) {
    return InAppWebViewSettings(
      incognito: true,
      javaScriptEnabled: config.allowJavaScript,
      domStorageEnabled: config.allowJavaScript,
      databaseEnabled: config.allowJavaScript,
      allowsInlineMediaPlayback: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: config.blockPopups,
      allowFileAccess: false,
      allowContentAccess: false,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      mediaPlaybackRequiresUserGesture: false,
      useShouldOverrideUrlLoading: true,
      useShouldInterceptRequest:
          config.embedMode == EmbedMode.iframeWrapper,
      useOnDownloadStart: true,
    );
  }

  /// Builds initial [UserScript]s for [AuthorizedEmbedPlaybackPage].
  ///
  /// Returns an empty list when JavaScript is disabled or when in-page ad
  /// overlay filtering is not enabled for the provider.
  @visibleForTesting
  static List<UserScript> buildInitialUserScripts(
    AuthorizedEmbedPlaybackConfig config,
  ) {
    final permittedOrigins = <String>{
      ...config.allowedOrigins,
      if (config.allowSubframeHttps) ...config.allowedSubframeOrigins,
    };
    if (kDebugMode) {
      debugPrint(
        '[FLIXORA_AD_DIAG_INIT] provider=${config.source.id} '
        'allowJS=${config.allowJavaScript} '
        'blockAdOverlays=${config.blockAdOverlays} '
        'selectors=${config.adOverlaySelectors.length} '
        'origins=${permittedOrigins.join(",")}',
      );
    }
    if (!config.allowJavaScript) return const <UserScript>[];
    final scriptSource =
        EmbedAdOverlayFilterScriptBuilder.buildForConfig(config);
    if (scriptSource == null) return const <UserScript>[];

    final allowPermittedSubframes =
        config.allowSubframeHttps && config.allowedSubframeOrigins.isNotEmpty;

    return <UserScript>[
      UserScript(
        groupName: 'flixora_ad_overlay_filter',
        source: scriptSource,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: !allowPermittedSubframes,
        allowedOriginRules: permittedOrigins,
      ),
    ];
  }

  /// Builds the initial [URLRequest] for [AuthorizedEmbedPlaybackPage].
  ///
  /// Uses the synthetic wrapper HTTPS URL when [config.embedMode] is
  /// [EmbedMode.iframeWrapper], or the validated provider URL for
  /// [EmbedMode.directNavigation].
  @visibleForTesting
  static URLRequest buildInitialUrlRequest(
    AuthorizedEmbedPlaybackConfig config,
    Uri validatedProviderUri,
  ) {
    if (config.embedMode == EmbedMode.iframeWrapper) {
      return URLRequest(url: WebUri.uri(EmbedIframeWrapperBuilder.wrapperUri));
    }
    return URLRequest(url: WebUri.uri(validatedProviderUri));
  }

  /// Intercepts ONLY the exact synthetic wrapper URL on the main frame when
  /// [config.embedMode] is [EmbedMode.iframeWrapper], returning `null` for
  /// every other request.
  @visibleForTesting
  static WebResourceResponse? handleWrapperInterceptRequest({
    required AuthorizedEmbedPlaybackConfig config,
    required WebResourceRequest request,
  }) {
    if (config.embedMode != EmbedMode.iframeWrapper) return null;
    if (request.isForMainFrame == false) return null;
    if (request.url.uriValue != EmbedIframeWrapperBuilder.wrapperUri) {
      return null;
    }
    if (!config.source.isAuthorizedEmbed) return null;
    final html = EmbedIframeWrapperBuilder.buildHtml(config.source.uri);
    if (html == null) return null;
    return WebResourceResponse(
      contentType: 'text/html',
      contentEncoding: 'utf-8',
      statusCode: 200,
      reasonPhrase: 'OK',
      data: Uint8List.fromList(utf8.encode(html)),
    );
  }

  @override
  State<AuthorizedEmbedPlaybackPage> createState() =>
      _AuthorizedEmbedPlaybackPageState();
}

class _AuthorizedEmbedPlaybackPageState
    extends State<AuthorizedEmbedPlaybackPage> {
  static const MethodChannel _windowFullscreenChannel = MethodChannel(
    'flixora/window_fullscreen',
  );
  static const MethodChannel _windowsSubframePolicyChannel = MethodChannel(
    'com.pichillilorenzo/flutter_inappwebview_manager',
  );

  late AuthorizedEmbedPlaybackConfig _activeConfig;
  late List<AuthorizedEmbedPlaybackConfig> _availableConfigs;
  late AuthorizedEmbedGuard _guard;
  bool _isFullscreen = false;
  bool _overlayVisible = true;
  bool _showEpisodes = false;
  bool _windowsPolicySynced = false;
  Timer? _overlayTimer;

  InAppWebViewController? _inAppController;
  late final WrapperInterceptSession _wrapperInterceptSession;
  int _reloadToken = 0;
  int _webViewGeneration = 0;
  final FocusNode _keyboardFocusNode = FocusNode(
    debugLabel: 'AuthorizedEmbedPageFocus',
  );
  final FocusScopeNode _chromeFocusScopeNode = FocusScopeNode(
    debugLabel: 'AuthorizedEmbedChromeScope',
  );
  final FocusScopeNode _drawerFocusScopeNode = FocusScopeNode(
    debugLabel: 'AuthorizedEmbedDrawerScope',
  );

  @override
  void initState() {
    super.initState();
    _activeConfig = widget.config;
    _availableConfigs = widget.availableEmbedConfigs;
    _wrapperInterceptSession = WrapperInterceptSession(
      embedMode: _activeConfig.embedMode,
    );
    _initGuard();
    _windowsPolicySynced = !_needsWindowsSubframePolicySync();
    if (!_windowsPolicySynced) {
      unawaited(_syncWindowsSubframePolicy(_activeConfig));
    }
    _restorePlayerFocus();
  }

  bool _needsWindowsSubframePolicySync() =>
      Platform.isWindows &&
      widget.webViewHostBuilder == null &&
      InAppWebViewPlatform.instance != null;

  Future<void> _syncWindowsSubframePolicy(
    AuthorizedEmbedPlaybackConfig config,
  ) async {
    if (!_needsWindowsSubframePolicySync()) return;
    try {
      await _windowsSubframePolicyChannel.invokeMethod<void>(
        'flixoraSetSubframePolicy',
        <String, dynamic>{
          'allowSubframeHttps': config.allowSubframeHttps,
          'allowedSubframeOrigins': config.allowedSubframeOrigins.toList(),
        },
      );
    } catch (_) {
      // Safe fallback: native default remains fail-closed (allowSubframeHttps=false).
    } finally {
      if (mounted && !_windowsPolicySynced) {
        setState(() => _windowsPolicySynced = true);
      }
    }
  }

  void _restorePlayerFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_keyboardFocusNode.hasPrimaryFocus) {
        _keyboardFocusNode.requestFocus();
      }
    });
  }

  void _initGuard() {
    _guard = AuthorizedEmbedGuard(
      config: _activeConfig,
      logger: widget.logger ?? StructuredAppLogger(verbose: kDebugMode),
      loadTimeout: widget.loadTimeout,
    )..addListener(_onGuardChanged);
  }

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  void _bumpOverlayActivity() {
    if (!_isFullscreen) return;
    if (!_overlayVisible) {
      setState(() => _overlayVisible = true);
    }
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isFullscreen) {
        setState(() => _overlayVisible = false);
      }
    });
  }

  void _disposePlatformWebViews() {
    final controller = _inAppController;
    _inAppController = null;
    if (controller != null) {
      unawaited(controller.stopLoading().catchError((_) {}));
    }
  }

  Future<void> _switchConfig(AuthorizedEmbedPlaybackConfig next) async {
    if (next.source.id == _activeConfig.source.id &&
        next.source.uri == _activeConfig.source.uri) {
      return;
    }
    _webViewGeneration++;
    _guard
      ..removeListener(_onGuardChanged)
      ..dispose();
    _disposePlatformWebViews();
    if (_needsWindowsSubframePolicySync()) {
      await _syncWindowsSubframePolicy(next);
    }
    if (!mounted) return;
    _wrapperInterceptSession.reset(embedMode: next.embedMode);
    setState(() {
      _activeConfig = next;
      _reloadToken++;
      _initGuard();
    });
    _restorePlayerFocus();
  }

  Future<void> _selectEpisode(EpisodeSummary episode) async {
    final tvId = widget.tvId;
    if (tvId == null) return;
    final List<AuthorizedEmbedPlaybackConfig> configs;
    if (widget.episodeConfigsLoader != null) {
      configs = await widget.episodeConfigsLoader!(episode);
    } else {
      final container = ProviderScope.containerOf(context, listen: false);
      configs = await container.read(
        authorizedEmbedConfigsProvider((
          externalId: tvId,
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.tv,
          title: episode.name.isNotEmpty
              ? episode.name
              : 'Episode ${episode.episodeNumber}',
          seasonNumber: episode.seasonNumber,
          episodeNumber: episode.episodeNumber,
        )).future,
      );
    }
    if (!mounted || configs.isEmpty) return;
    final next = configs.firstWhere(
      (c) => c.source.id == _activeConfig.source.id,
      orElse: () => configs.first,
    );
    _availableConfigs = configs;
    await _switchConfig(next);
    _restorePlayerFocus();
  }

  Future<void> _retry() async {
    if (!_guard.retry()) return;
    final uri = _guard.initialUri;
    if (uri == null) return;
    _wrapperInterceptSession.reset(embedMode: _activeConfig.embedMode);
    if (_inAppController != null) {
      await _inAppController!.loadUrl(
        urlRequest: AuthorizedEmbedPlaybackPage.buildInitialUrlRequest(
          _activeConfig,
          uri,
        ),
      );
    } else {
      setState(() => _reloadToken++);
    }
    _restorePlayerFocus();
  }

  Future<void> _setFullscreen(bool next) async {
    if (_isFullscreen == next) return;
    setState(() {
      _isFullscreen = next;
      _overlayVisible = true;
    });
    if (next) {
      _bumpOverlayActivity();
    } else {
      _overlayTimer?.cancel();
    }
    if (Platform.isWindows) {
      try {
        await _windowFullscreenChannel.invokeMethod<void>(
          'setFullscreen',
          next,
        );
      } catch (_) {}
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
    _restorePlayerFocus();
  }

  static int? _windowsVirtualKeyFor(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return 0x20;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      return 0x0D;
    }
    if (key == LogicalKeyboardKey.arrowLeft) return 0x25;
    if (key == LogicalKeyboardKey.arrowUp) return 0x26;
    if (key == LogicalKeyboardKey.arrowRight) return 0x27;
    if (key == LogicalKeyboardKey.arrowDown) return 0x28;
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape && _isFullscreen) {
      unawaited(_setFullscreen(false));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f11) {
      unawaited(_setFullscreen(!_isFullscreen));
      return KeyEventResult.handled;
    }

    // Forward player keys only when focus is on the player (not in top-bar/drawer chrome).
    if (Platform.isWindows &&
        !_chromeFocusScopeNode.hasFocus &&
        !_drawerFocusScopeNode.hasFocus &&
        _keyboardFocusNode.hasFocus &&
        _guard.status == EmbedPlaybackStatus.ready) {
      final vk = _windowsVirtualKeyFor(event.logicalKey);
      if (vk != null) {
        unawaited(
          _windowFullscreenChannel
              .invokeMethod<bool>('forwardWebViewKey', <String, dynamic>{
                'vk': vk,
              })
              .catchError((_) => false),
        );
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  Future<void> _showProviderSwitcher() async {
    final configs = _availableConfigs.isNotEmpty
        ? _availableConfigs
        : <AuthorizedEmbedPlaybackConfig>[_activeConfig];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CinematicColors.surface,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  'Switch Embed Provider',
                  style: TextStyle(
                    color: CinematicColors.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Divider(height: 1, color: CinematicColors.border),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: configs.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: CinematicColors.border),
                  itemBuilder: (ctx, index) {
                    final cfg = configs[index];
                    final selected = cfg.source.id == _activeConfig.source.id;
                    return ListTile(
                      leading: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.play_circle_outline_rounded,
                        color: selected
                            ? CinematicColors.accent
                            : CinematicColors.secondaryText,
                      ),
                      title: Text(
                        cfg.source.providerName,
                        style: const TextStyle(
                          color: CinematicColors.primaryText,
                        ),
                      ),
                      subtitle: Text(
                        'Authorized Embed • ${cfg.source.license.name}',
                        style: const TextStyle(
                          color: CinematicColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(_switchConfig(cfg));
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    _restorePlayerFocus();
  }

  Future<void> _showDiagnosticsSheet() async {
    final events = _guard.securityEvents;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CinematicColors.surface,
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Embed Security & Load Diagnostics',
                  style: TextStyle(
                    color: CinematicColors.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Provider: ${_activeConfig.source.providerName} (${_activeConfig.source.id})\n'
                  'Document Status: ${_guard.status.name} • Progress: ${_guard.progress}%\n'
                  'JavaScript: ${_activeConfig.allowJavaScript ? "enabled (no bridge)" : "disabled"} • '
                  'Subframes: ${_activeConfig.allowSubframeHttps ? "explicit allowlist" : "disabled"} '
                  '• Blocked Subframes: ${_guard.blockedSubframeCount}\n'
                  'Allowed Main Origins: ${_activeConfig.allowedOrigins.join(", ")}\n'
                  'Allowed Subframe Origins: ${_activeConfig.allowedSubframeOrigins.isEmpty ? "none" : _activeConfig.allowedSubframeOrigins.join(", ")}\n'
                  'Player Readiness: ${_guard.diagnosticSummary}',
                  style: const TextStyle(
                    color: CinematicColors.secondaryText,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: CinematicColors.border),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: events.isEmpty
                      ? const Text(
                          'No security or navigation events recorded yet.',
                          style: TextStyle(
                            color: CinematicColors.secondaryText,
                            fontSize: 12,
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: events.length,
                          itemBuilder: (_, idx) {
                            final ev = events[events.length - 1 - idx];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(
                                '[${ev.type.name}] ${ev.detail}',
                                style: const TextStyle(
                                  color: CinematicColors.primaryText,
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
    _restorePlayerFocus();
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    if (_isFullscreen) {
      if (Platform.isWindows) {
        unawaited(
          _windowFullscreenChannel
              .invokeMethod<void>('setFullscreen', false)
              .catchError((_) {}),
        );
      } else {
        unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
        );
      }
    }
    _webViewGeneration++;
    _wrapperInterceptSession.reset(embedMode: EmbedMode.directNavigation);
    if (_needsWindowsSubframePolicySync()) {
      unawaited(
        _windowsSubframePolicyChannel.invokeMethod<void>(
          'flixoraSetSubframePolicy',
          const <String, dynamic>{
            'allowSubframeHttps': false,
            'allowedSubframeOrigins': <String>[],
          },
        ).catchError((_) {}),
      );
    }
    _guard
      ..removeListener(_onGuardChanged)
      ..dispose();
    _inAppController = null;
    _keyboardFocusNode.dispose();
    _chromeFocusScopeNode.dispose();
    _drawerFocusScopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = (_activeConfig.mediaTitle ?? '').trim().isNotEmpty
        ? _activeConfig.mediaTitle!.trim()
        : _activeConfig.source.providerName;
    final epBadge = (_activeConfig.seasonNumber != null &&
            _activeConfig.episodeNumber != null)
        ? ' • S${_activeConfig.seasonNumber}E${_activeConfig.episodeNumber}'
        : (_activeConfig.episodeNumber != null
            ? ' • Ep ${_activeConfig.episodeNumber}'
            : '');
    final subtitle =
        '${_activeConfig.source.providerName} • '
        '${_activeConfig.source.license.name} • '
        'Embedded WebView (Progress & Subtitles Unavailable)';

    final hasError = _guard.status == EmbedPlaybackStatus.error ||
        _guard.status == EmbedPlaybackStatus.crashed;

    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          unawaited(_setFullscreen(false));
        }
      },
      child: Focus(
        focusNode: _keyboardFocusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: CinematicColors.background,
          body: MouseRegion(
            onHover: (_) => _bumpOverlayActivity(),
            onEnter: (_) => _bumpOverlayActivity(),
            child: SafeArea(
              top: false,
              bottom: false,
              child: Row(
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _isFullscreen ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 220),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment.center,
                              radius: 1.05,
                              colors: [
                                CinematicColors.accent.withValues(alpha: 0.08),
                                CinematicColors.background,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) {
                        if (_chromeFocusScopeNode.hasFocus ||
                            _drawerFocusScopeNode.hasFocus) {
                          _restorePlayerFocus();
                        }
                      },
                      child: LayoutBuilder(
                      builder: (context, viewport) {
                        final isWide = viewport.maxWidth >= 960;
                        final outerPadding = _isFullscreen
                            ? EdgeInsets.zero
                            : (isWide
                                ? const EdgeInsets.fromLTRB(48, 74, 48, 36)
                                : const EdgeInsets.fromLTRB(20, 66, 20, 20));
                        final availW = math.max(
                          0.0,
                          viewport.maxWidth - outerPadding.horizontal,
                        );
                        final availH = math.max(
                          0.0,
                          viewport.maxHeight - outerPadding.vertical,
                        );

                        double targetW = availW;
                        double targetH = availH;
                        if (!_isFullscreen && availW > 0 && availH > 0) {
                          targetW = math.min(availW, 1220.0);
                          targetH = targetW / (16 / 9);
                          if (targetH > availH) {
                            targetH = availH;
                            targetW = targetH * (16 / 9);
                          }
                        }

                        return AnimatedPadding(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          padding: outerPadding,
                          child: Center(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              width: targetW,
                              height: targetH,
                              decoration: _isFullscreen
                                  ? const BoxDecoration(color: Colors.black)
                                  : BoxDecoration(
                                      color: Colors.black,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.08,
                                        ),
                                        width: 0.5,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0xB3000000),
                                          blurRadius: 48,
                                          offset: Offset(0, 20),
                                        ),
                                      ],
                                    ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  _isFullscreen ? 0 : 10,
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Positioned.fill(
                                      child: _buildWebViewSurface(context),
                                    ),
                                    if (_guard.status ==
                                            EmbedPlaybackStatus.loading &&
                                        !hasError)
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: CinematicLoadingOverlay(
                                            title: '$title$epBadge',
                                            providerName:
                                                _activeConfig.source.providerName,
                                            progress: _guard.progress,
                                          ),
                                        ),
                                      ),
                                    if (hasError)
                                      Positioned.fill(
                                        child: ColoredBox(
                                          color: CinematicColors.background,
                                          child: CinematicErrorPanel(
                                            title: _guard.status ==
                                                    EmbedPlaybackStatus.crashed
                                                ? 'Embed Player Stopped'
                                                : 'Unable to Load Stream',
                                            summary: _guard.errorMessage ??
                                                'Unable to load authorized embed.',
                                            onRetry: () => unawaited(_retry()),
                                            onReturn: () =>
                                                Navigator.of(context).maybePop(),
                                            onSwitchProvider:
                                                _showProviderSwitcher,
                                            onOpenDiagnostics:
                                                _showDiagnosticsSheet,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    ),
                  ),
                  if (!_isFullscreen)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: FocusScope(
                        node: _chromeFocusScopeNode,
                        child: SafeArea(
                          bottom: false,
                          child: CinematicTopBar(
                            title: '$title$epBadge',
                            subtitle: subtitle,
                            horizontalPadding: 20,
                            onBack: () => Navigator.of(context).maybePop(),
                            onSwitchProvider: _showProviderSwitcher,
                            onOpenDiagnostics: _showDiagnosticsSheet,
                            onReload: () => unawaited(_retry()),
                            onToggleFullscreen: () =>
                                unawaited(_setFullscreen(true)),
                            onToggleEpisodes: widget.tvId != null
                                ? () {
                                    setState(
                                      () => _showEpisodes = !_showEpisodes,
                                    );
                                    if (!_showEpisodes) {
                                      _restorePlayerFocus();
                                    }
                                  }
                                : null,
                            episodesOpen: _showEpisodes,
                          ),
                        ),
                      ),
                    ),
                  if (_isFullscreen)
                    Positioned.fill(
                      child: FocusScope(
                        node: _chromeFocusScopeNode,
                        child: Stack(
                          children: [
                            CinematicFullscreenOverlay(
                              visible: _overlayVisible,
                              title: '$title$epBadge',
                              subtitle: subtitle,
                              onExitAndBack: () async {
                                await _setFullscreen(false);
                                if (context.mounted) {
                                  await Navigator.of(context).maybePop();
                                }
                              },
                              onSwitchProvider: _showProviderSwitcher,
                              onOpenDiagnostics: _showDiagnosticsSheet,
                              onReload: () => unawaited(_retry()),
                              onExitFullscreen: () =>
                                  unawaited(_setFullscreen(false)),
                              onToggleEpisodes: widget.tvId != null
                                  ? () => setState(
                                        () => _showEpisodes = !_showEpisodes,
                                      )
                                  : null,
                              episodesOpen: _showEpisodes,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_showEpisodes && widget.tvId != null)
              FocusScope(
                node: _drawerFocusScopeNode,
                child: EmbedEpisodeSidePanel(
                  tvId: widget.tvId!,
                  activeSeason: _activeConfig.seasonNumber ?? 1,
                  activeEpisode: _activeConfig.episodeNumber ?? 1,
                  onSelectEpisode: (ep) => unawaited(_selectEpisode(ep)),
                  onClose: () {
                    setState(() => _showEpisodes = false);
                    _restorePlayerFocus();
                  },
                ),
              ),
          ],
        ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWebViewSurface(BuildContext context) {
    final uri = _guard.initialUri;
    if (uri == null) {
      return const SizedBox.shrink();
    }

    if (widget.webViewHostBuilder != null) {
      return KeyedSubtree(
        key: ValueKey<String>('custom_${_activeConfig.source.id}_$_reloadToken'),
        child: widget.webViewHostBuilder!(
          context,
          _guard,
          _disposePlatformWebViews,
        ),
      );
    }

    if (Platform.isAndroid || Platform.isWindows) {
      if (InAppWebViewPlatform.instance == null) {
        final msg = Platform.isWindows
            ? 'Microsoft Edge WebView2 Runtime is required for embedded playback on Windows.'
            : 'Android WebView runtime is unavailable.';
        if (_guard.status == EmbedPlaybackStatus.loading) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _guard.onWebViewUnavailable(msg);
          });
        }
        return Center(
          child: Text(
            msg,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        );
      }

      if (Platform.isWindows && !_windowsPolicySynced) {
        return const SizedBox.shrink();
      }

      final activeGeneration = _webViewGeneration;
      return InAppWebView(
        key: ValueKey<String>(
          'inapp_${Platform.operatingSystem}_${_activeConfig.source.id}_$_reloadToken',
        ),
        initialUrlRequest: AuthorizedEmbedPlaybackPage.buildInitialUrlRequest(
          _activeConfig,
          uri,
        ),
        initialSettings: AuthorizedEmbedPlaybackPage.buildInAppWebViewSettings(
          _activeConfig,
        ),
        initialUserScripts: UnmodifiableListView<UserScript>(
          AuthorizedEmbedPlaybackPage.buildInitialUserScripts(_activeConfig),
        ),
        onWebViewCreated: (controller) {
          if (activeGeneration != _webViewGeneration) return;
          _inAppController = controller;
          _guard.onWebViewCreated();
        },
        onLoadStart: (_, url) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.onPageStarted(url: url?.uriValue, isMainFrame: true);
        },
        onLoadStop: (_, url) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.onPageFinished(url: url?.uriValue);
        },
        onProgressChanged: (_, p) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.onProgressChanged(p);
        },
        onReceivedError: (_, request, error) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.onWebResourceError(
            error.description,
            isMainFrame: request.isForMainFrame ?? true,
            isConnectionAborted:
                error.type == WebResourceErrorType.CONNECTION_ABORTED ||
                error.type == WebResourceErrorType.CANCELLED,
            url: request.url.uriValue,
          );
        },
        onReceivedHttpError: (_, request, errorResponse) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.onReceivedHttpError(
            statusCode: errorResponse.statusCode ?? 0,
            isMainFrame: request.isForMainFrame ?? true,
            url: request.url.uriValue,
          );
        },
        onConsoleMessage: (_, consoleMessage) {
          if (activeGeneration != _webViewGeneration) return;
          if (kDebugMode &&
              (consoleMessage.message.contains('[FLIXORA_AD_DIAG]') ||
                  consoleMessage.message.contains('[FLIXORA_AD_DIAG_SKIP]'))) {
            debugPrint(consoleMessage.message);
          }
          if (consoleMessage.messageLevel == ConsoleMessageLevel.ERROR) {
            _guard.onConsoleError(consoleMessage.message);
          }
        },
        onReceivedServerTrustAuthRequest: (_, _) async {
          if (activeGeneration != _webViewGeneration) {
            return ServerTrustAuthResponse(
              action: ServerTrustAuthResponseAction.CANCEL,
            );
          }
          _guard.handleSslError();
          return ServerTrustAuthResponse(
            action: ServerTrustAuthResponseAction.CANCEL,
          );
        },
        onCreateWindow: (_, createWindowAction) async {
          if (activeGeneration != _webViewGeneration) return false;
          return _guard.handlePopupRequest(
            createWindowAction.request.url?.uriValue,
          );
        },
        onDownloadStartRequest: (_, downloadRequest) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.handleDownloadRequest(downloadRequest.url.uriValue);
        },
        onPermissionRequest: (_, permissionRequest) async {
          if (activeGeneration != _webViewGeneration) {
            return PermissionResponse(
              resources: permissionRequest.resources,
              action: PermissionResponseAction.DENY,
            );
          }
          final allowed = _guard.handlePermissionRequest(
            permissionRequest.resources.map((r) => r.toString()).toList(),
          );
          return PermissionResponse(
            resources: permissionRequest.resources,
            action: allowed
                ? PermissionResponseAction.GRANT
                : PermissionResponseAction.DENY,
          );
        },
        onRenderProcessGone: (_, _) {
          if (activeGeneration != _webViewGeneration) return;
          _guard.handleRendererCrash();
        },
        shouldOverrideUrlLoading: (_, navigationAction) async {
          if (activeGeneration != _webViewGeneration) {
            return NavigationActionPolicy.CANCEL;
          }
          final allowed = _guard.handleNavigationRequest(
            navigationAction.request.url?.uriValue,
            isMainFrame: navigationAction.isForMainFrame,
            isRedirect: navigationAction.isRedirect == true,
          );
          return allowed
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL;
        },
        shouldInterceptRequest: (_, request) async {
          if (activeGeneration != _webViewGeneration) return null;
          return _wrapperInterceptSession.handleRequest(
            config: _activeConfig,
            request: request,
          );
        },
        onEnterFullscreen: (_) => unawaited(_setFullscreen(true)),
        onExitFullscreen: (_) => unawaited(_setFullscreen(false)),
      );
    }

    return const Center(
      child: Text(
        'Embedded WebView playback is only supported on Android and Windows.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white70),
      ),
    );
  }
}
