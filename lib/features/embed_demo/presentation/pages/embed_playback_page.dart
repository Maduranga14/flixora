import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart' hide WebResourceErrorType;

import '../../../../app/providers.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/embed_provider.dart';
import '../../domain/embed_url_builder.dart';
import '../providers/embed_demo_providers.dart';
import '../widgets/cinematic_embed_chrome.dart';
import '../widgets/embed_episode_drawer.dart';

/// Loads a validated HTTPS embed URL inside an in-app WebView (on Android
/// and Windows WebView2) with a cinematic dark playback interface.
class EmbedPlaybackPage extends ConsumerStatefulWidget {
  const EmbedPlaybackPage({
    super.key,
    required this.initialProvider,
    required this.request,
    required this.availableProviders,
    this.title,
  });

  final EmbedProvider initialProvider;
  final EmbedUrlRequest request;
  final List<EmbedProvider> availableProviders;
  final String? title;

  @override
  ConsumerState<EmbedPlaybackPage> createState() => _EmbedPlaybackPageState();
}

class _EmbedPlaybackPageState extends ConsumerState<EmbedPlaybackPage> {
  late EmbedProvider _activeProvider;
  late EmbedUrlRequest _activeRequest;
  String? _activeTitle;
  bool _showEpisodes = false;
  WebViewController? _webController;
  InAppWebViewController? _windowsWebController;

  Uri? _constructedUri;
  String? _buildError;
  String? _loadError;
  bool _isLoading = false;
  bool _pageLoaded = false;
  bool _streamIssueDetected = false;
  bool _isFullscreen = false;
  int _loadProgress = 0;
  String? _userAgent;
  Uri? _lastBlockedMainNavUri;
  final List<String> _diagnostics = <String>[];

  static const MethodChannel _windowFullscreenChannel = MethodChannel(
    'flixora/window_fullscreen',
  );

  bool _isFullscreenTransitioning = false;
  bool _webViewInFullscreen = false;
  bool _overlayVisible = true;
  Timer? _overlayTimer;
  final GlobalKey _webViewContainerKey = GlobalKey();

  bool get _hasWindowsWebView =>
      Platform.isWindows && InAppWebViewPlatform.instance != null;

  String get _displayTitle {
    final custom = _activeTitle?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return _contentLabel;
  }

  String get _contentBadge {
    final req = _activeRequest;
    if (req.contentType == EmbedContentType.tv &&
        req.season != null &&
        req.episode != null) {
      return 'TV • S${req.season}E${req.episode}';
    }
    return req.contentType == EmbedContentType.movie ? 'MOVIE' : 'TV';
  }

  String get _contentLabel {
    final req = _activeRequest;
    if (req.contentType == EmbedContentType.tv &&
        req.season != null &&
        req.episode != null) {
      return 'TV • TMDB ${req.tmdbId} • S${req.season}E${req.episode}';
    }
    return '${req.contentType == EmbedContentType.movie ? 'Movie' : 'TV'} • TMDB ${req.tmdbId}';
  }

  void _bumpOverlayActivity() {
    if (!mounted) return;
    if (!_overlayVisible) {
      setState(() => _overlayVisible = true);
    }
    _overlayTimer?.cancel();
    if (_isFullscreen) {
      _overlayTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && _isFullscreen) {
          setState(() => _overlayVisible = false);
        }
      });
    }
  }

  String _sanitizeUri(Uri? uri) {
    if (uri == null) return '<null>';
    if (uri.scheme == 'about' || uri.scheme == 'blob') {
      return '${uri.scheme}:${uri.host.isNotEmpty ? uri.host : uri.path}';
    }
    return '${uri.scheme}://${uri.host}${uri.path}';
  }

  void _recordDiagnostic(String category, String message, {bool warn = false}) {
    final logger = ref.read(appLoggerProvider);
    if (warn) {
      logger.warning('EmbedWebView', '[$category] $message');
    } else {
      logger.info('EmbedWebView', '[$category] $message');
    }
    if (!mounted) return;
    setState(() {
      if (_diagnostics.length >= 60) {
        _diagnostics.removeAt(0);
      }
      _diagnostics.add('[$category] $message');
    });
  }

  @override
  void initState() {
    super.initState();
    _activeProvider = widget.initialProvider;
    _activeRequest = widget.request;
    _activeTitle = widget.title;
    unawaited(_loadCurrentProvider());
  }

  void _selectEpisode(EpisodeSummary ep) {
    setState(() {
      _activeRequest = EmbedUrlRequest(
        tmdbId: _activeRequest.tmdbId,
        contentType: EmbedContentType.tv,
        season: ep.seasonNumber,
        episode: ep.episodeNumber,
      );
      _activeTitle = ep.name.isNotEmpty
          ? ep.name
          : 'Episode ${ep.episodeNumber}';
    });
    unawaited(_loadCurrentProvider());
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    if (_isFullscreen) {
      if (Platform.isWindows) {
        unawaited(
          _windowFullscreenChannel
              .invokeMethod<bool>('setFullscreen', false)
              .catchError((_) => false),
        );
      }
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      if (Platform.isAndroid) {
        unawaited(SystemChrome.setPreferredOrientations(const []));
      }
    }
    super.dispose();
  }

  Future<void> _loadCurrentProvider() async {
    final builder = ref.read(embedUrlBuilderProvider);
    final result = builder.build(
      provider: _activeProvider,
      request: _activeRequest,
    );

    result.fold(
      onFailure: (failure) {
        setState(() {
          _constructedUri = null;
          _buildError = failure.message;
          _loadError = null;
          _isLoading = false;
          _pageLoaded = false;
        });
      },
      onSuccess: (uri) async {
        setState(() {
          _constructedUri = uri;
          _buildError = null;
          _loadError = null;
          _isLoading = Platform.isAndroid || _hasWindowsWebView;
          _pageLoaded = false;
          _streamIssueDetected = false;
          _lastBlockedMainNavUri = null;
          _loadProgress = 0;
        });
        _recordDiagnostic('url_built', _sanitizeUri(uri));

        if (_hasWindowsWebView && _windowsWebController != null) {
          await _windowsWebController!.loadUrl(
            urlRequest: URLRequest(url: WebUri.uri(uri)),
          );
          return;
        }

        if (!Platform.isAndroid) return;

        final approvedHost = uri.host.toLowerCase();
        final controller = _webController ?? WebViewController();
        await controller.setJavaScriptMode(JavaScriptMode.disabled);
        await controller.setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (_) {
              if (!mounted) return;
              setState(() {
                _isLoading = true;
                _pageLoaded = false;
                _loadError = null;
              });
            },
            onPageFinished: (_) {
              if (!mounted) return;
              setState(() {
                _isLoading = false;
                _pageLoaded = true;
              });
            },
            onWebResourceError: (err) {
              if (!mounted) return;
              setState(() {
                _isLoading = false;
                _pageLoaded = false;
                _loadError = 'Failed to load embed page: ${err.description}';
              });
            },
            onNavigationRequest: (navReq) {
              final target = Uri.tryParse(navReq.url);
              final isAllowed =
                  target != null &&
                  target.scheme.toLowerCase() == 'https' &&
                  target.host.toLowerCase() == approvedHost;
              return isAllowed
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
          ),
        );
        _webController = controller;
        await controller.loadRequest(uri);
      },
    );
  }

  Future<void> _setFullscreen(bool target, {bool fromWebView = false}) async {
    if (_isFullscreenTransitioning) return;
    if (target == _isFullscreen && !fromWebView) return;

    _isFullscreenTransitioning = true;
    try {
      if (fromWebView) {
        _webViewInFullscreen = target;
      } else if (!target &&
          _webViewInFullscreen &&
          _windowsWebController != null) {
        _webViewInFullscreen = false;
        try {
          await _windowsWebController!.evaluateJavascript(
            source: 'if (document.fullscreenElement) { document.exitFullscreen(); }',
          );
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _isFullscreen = target;
          _overlayVisible = true;
        });
      }

      if (Platform.isWindows) {
        try {
          await _windowFullscreenChannel.invokeMethod<bool>(
            'setFullscreen',
            target,
          );
        } catch (_) {}
      } else {
        await SystemChrome.setEnabledSystemUIMode(
          target ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
        if (Platform.isAndroid) {
          await SystemChrome.setPreferredOrientations(
            target
                ? const [
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]
                : const [],
          );
        }
      }

      _bumpOverlayActivity();
    } finally {
      _isFullscreenTransitioning = false;
    }
  }

  Future<void> _toggleFullscreen() => _setFullscreen(!_isFullscreen);

  Future<void> _switchProvider() async {
    final candidates = widget.availableProviders
        .where(
          (p) =>
              p.enabled &&
              p.supportedContentTypes.contains(_activeRequest.contentType),
        )
        .toList();
    if (candidates.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: candidates.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (ctx, index) {
            final p = candidates[index];
            final selected = p.id == _activeProvider.id;
            return ListTile(
              leading: Icon(selected ? Icons.check_circle : Icons.public),
              title: Text(p.name),
              subtitle: Text(
                _activeRequest.contentType == EmbedContentType.movie
                    ? p.movieUrlTemplate
                    : p.tvUrlTemplate,
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() => _activeProvider = p);
                unawaited(_loadCurrentProvider());
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _showDiagnosticsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'WebView2 Diagnostics ($_loadProgress%)',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _diagnostics.isEmpty
                          ? null
                          : () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: _diagnostics.join('\n')),
                                ),
                              );
                            },
                      child: const Text('Copy'),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() => _diagnostics.clear());
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                if (_constructedUri != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: SelectableText(
                      'URL: $_constructedUri',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Status: URL=${_buildError != null ? 'Failed' : (_constructedUri != null ? 'Constructed' : 'Pending')}  •  '
                    'Page=${(!Platform.isAndroid && !_hasWindowsWebView) ? 'Inactive' : (_loadError != null ? 'Failed' : (_isLoading ? 'Loading ($_loadProgress%)' : (_pageLoaded ? 'Loaded' : 'Idle')))}  •  '
                    'Stream=${_streamIssueDetected ? 'Error Detected' : 'Unverified'}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
                if (_userAgent != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText(
                      'UA: $_userAgent',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                const Divider(height: 1),
                const SizedBox(height: 8),
                Expanded(
                  child: _diagnostics.isEmpty
                      ? const Center(child: Text('No diagnostic events yet.'))
                      : ListView.builder(
                          itemCount: _diagnostics.length,
                          itemBuilder: (_, index) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: SelectableText(
                              _diagnostics[_diagnostics.length - 1 - index],
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uri = _constructedUri;
    final errorMsg = _buildError ?? _loadError;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_isFullscreen) {
            unawaited(_setFullscreen(false));
          } else if (_showEpisodes) {
            setState(() => _showEpisodes = false);
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyF): () {
          unawaited(_toggleFullscreen());
        },
        const SingleActivator(LogicalKeyboardKey.f11): () {
          unawaited(_toggleFullscreen());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: CinematicColors.background,
          body: MouseRegion(
            cursor: (_isFullscreen && !_overlayVisible)
                ? SystemMouseCursors.none
                : SystemMouseCursors.basic,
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
                                      CinematicColors.accent.withValues(
                                        alpha: 0.08,
                                      ),
                                      CinematicColors.background,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: LayoutBuilder(
                            builder: (context, viewport) {
                              final isWide = viewport.maxWidth >= 960;
                              final outerPadding = _isFullscreen
                                  ? EdgeInsets.zero
                                  : (isWide
                                        ? const EdgeInsets.fromLTRB(
                                            48,
                                            74,
                                            48,
                                            36,
                                          )
                                        : const EdgeInsets.fromLTRB(
                                            20,
                                            66,
                                            20,
                                            20,
                                          ));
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
                                        ? const BoxDecoration(
                                            color: Colors.black,
                                          )
                                        : BoxDecoration(
                                            color: Colors.black,
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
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
                                    child: KeyedSubtree(
                                      key: _webViewContainerKey,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          if (errorMsg != null)
                                            CinematicErrorPanel(
                                              title: 'Unable to Load Stream',
                                              summary: _buildError != null
                                                  ? 'The embed URL could not be prepared for this provider. Try switching providers or returning.'
                                                  : 'The provider page could not be reached. Please retry or switch to another provider.',
                                              onRetry: _loadCurrentProvider,
                                              onReturn: () =>
                                                  Navigator.of(context)
                                                      .maybePop(),
                                              onSwitchProvider: _switchProvider,
                                              onOpenDiagnostics:
                                                  _showDiagnosticsSheet,
                                            )
                                          else if (Platform.isAndroid &&
                                              _webController != null)
                                            WebViewWidget(
                                              controller: _webController!,
                                            )
                                          else if (_hasWindowsWebView &&
                                              uri != null)
                                            InAppWebView(
                                              key: ValueKey<String>(
                                                uri.toString(),
                                              ),
                                              initialUrlRequest: URLRequest(
                                                url: WebUri.uri(uri),
                                              ),
                                              initialSettings: InAppWebViewSettings(
                                                javaScriptEnabled: true,
                                                domStorageEnabled: true,
                                                databaseEnabled: true,
                                                mediaPlaybackRequiresUserGesture:
                                                    false,
                                                allowsInlineMediaPlayback: true,
                                                javaScriptCanOpenWindowsAutomatically:
                                                    false,
                                                supportMultipleWindows: false,
                                              ),
                                              onWebViewCreated: (controller) {
                                                _windowsWebController =
                                                    controller;
                                                _recordDiagnostic(
                                                  'webview_created',
                                                  uri.host,
                                                );
                                              },
                                              onLoadStart: (_, url) {
                                                _recordDiagnostic(
                                                  'load_start',
                                                  _sanitizeUri(url?.uriValue),
                                                );
                                                if (!mounted) return;
                                                setState(() {
                                                  _isLoading = true;
                                                  _pageLoaded = false;
                                                  _streamIssueDetected = false;
                                                  _lastBlockedMainNavUri = null;
                                                  _loadError = null;
                                                });
                                              },
                                              onProgressChanged: (_, progress) {
                                                if (!mounted) return;
                                                setState(() {
                                                  _loadProgress = progress;
                                                  if (progress >= 100) {
                                                    _isLoading = false;
                                                  }
                                                });
                                              },
                                              onLoadStop: (controller, url) async {
                                                _recordDiagnostic(
                                                  'load_stop',
                                                  _sanitizeUri(url?.uriValue),
                                                );
                                                if (_userAgent == null) {
                                                  try {
                                                    final ua = await controller
                                                        .evaluateJavascript(
                                                          source: 'navigator.userAgent',
                                                        );
                                                    if (ua is String &&
                                                        ua.isNotEmpty &&
                                                        mounted) {
                                                      setState(
                                                        () => _userAgent = ua,
                                                      );
                                                      _recordDiagnostic(
                                                        'user_agent',
                                                        ua,
                                                      );
                                                    }
                                                  } catch (_) {}
                                                }
                                                if (!mounted) return;
                                                setState(() {
                                                  _isLoading = false;
                                                  _pageLoaded = true;
                                                });
                                              },
                                              onReceivedError: (_, request, error) {
                                                final isMain =
                                                    request.isForMainFrame ??
                                                    true;
                                                final isPostLoadAbort =
                                                    isMain &&
                                                    _pageLoaded &&
                                                    error.type ==
                                                        WebResourceErrorType
                                                            .CONNECTION_ABORTED;
                                                if (isPostLoadAbort) {
                                                  _recordDiagnostic(
                                                    'nav_aborted',
                                                    'type=${error.type} '
                                                        'doc=${_sanitizeUri(request.url.uriValue)} '
                                                        'blocked_target=${_sanitizeUri(_lastBlockedMainNavUri)}',
                                                    warn: true,
                                                  );
                                                  _lastBlockedMainNavUri = null;
                                                  if (mounted) {
                                                    setState(
                                                      () => _isLoading = false,
                                                    );
                                                  }
                                                  return;
                                                }
                                                _recordDiagnostic(
                                                  'resource_error',
                                                  'main=$isMain type=${error.type} '
                                                      'url=${_sanitizeUri(request.url.uriValue)} '
                                                      'desc=${error.description}',
                                                  warn: true,
                                                );
                                                if (_pageLoaded && mounted) {
                                                  setState(
                                                    () => _streamIssueDetected =
                                                        true,
                                                  );
                                                }
                                                if (!mounted || !isMain) {
                                                  return;
                                                }
                                                setState(() {
                                                  _isLoading = false;
                                                  _pageLoaded = false;
                                                  _loadError =
                                                      'Failed to load embed page: ${error.description}';
                                                });
                                              },
                                              onReceivedHttpError:
                                                  (_, request, errorResponse) {
                                                    final isMain =
                                                        request
                                                            .isForMainFrame ??
                                                        true;
                                                    _recordDiagnostic(
                                                      'http_error',
                                                      'status=${errorResponse.statusCode} main=$isMain '
                                                          'url=${_sanitizeUri(request.url.uriValue)}',
                                                      warn: true,
                                                    );
                                                    if (_pageLoaded &&
                                                        mounted) {
                                                      setState(
                                                        () =>
                                                            _streamIssueDetected =
                                                                true,
                                                      );
                                                    }
                                                  },
                                              onReceivedServerTrustAuthRequest: (_, challenge) async {
                                                _recordDiagnostic(
                                                  'tls_error',
                                                  'host=${challenge.protectionSpace.host} '
                                                      'port=${challenge.protectionSpace.port}',
                                                  warn: true,
                                                );
                                                if (_pageLoaded && mounted) {
                                                  setState(
                                                    () => _streamIssueDetected =
                                                        true,
                                                  );
                                                }
                                                return ServerTrustAuthResponse(
                                                  action:
                                                      ServerTrustAuthResponseAction
                                                          .CANCEL,
                                                );
                                              },
                                              onCreateWindow:
                                                  (
                                                    _,
                                                    createWindowAction,
                                                  ) async {
                                                    _recordDiagnostic(
                                                      'popup_blocked',
                                                      _sanitizeUri(
                                                        createWindowAction
                                                            .request
                                                            .url
                                                            ?.uriValue,
                                                      ),
                                                      warn: true,
                                                    );
                                                    return false;
                                                  },
                                              onConsoleMessage: (_, consoleMessage) {
                                                final isErr =
                                                    consoleMessage
                                                        .messageLevel ==
                                                    ConsoleMessageLevel.ERROR;
                                                _recordDiagnostic(
                                                  'console.${consoleMessage.messageLevel}',
                                                  consoleMessage.message,
                                                  warn: isErr,
                                                );
                                                if (isErr &&
                                                    _pageLoaded &&
                                                    mounted) {
                                                  setState(
                                                    () => _streamIssueDetected =
                                                        true,
                                                  );
                                                }
                                              },
                                              onPermissionRequest:
                                                  (_, permissionRequest) async {
                                                    _recordDiagnostic(
                                                      'permission_request',
                                                      permissionRequest
                                                          .resources
                                                          .map(
                                                            (r) => r.toString(),
                                                          )
                                                          .join(','),
                                                    );
                                                    return PermissionResponse(
                                                      resources:
                                                          permissionRequest
                                                              .resources,
                                                      action:
                                                          PermissionResponseAction
                                                              .DENY,
                                                    );
                                                  },
                                              shouldOverrideUrlLoading: (_, navigationAction) async {
                                                final target = navigationAction
                                                    .request
                                                    .url;
                                                final targetUri =
                                                    target?.uriValue;
                                                final scheme =
                                                    targetUri?.scheme
                                                        .toLowerCase() ??
                                                    '';
                                                final approvedHost = uri.host
                                                    .toLowerCase();

                                                if (!navigationAction
                                                        .isForMainFrame &&
                                                    (scheme == 'about' ||
                                                        scheme == 'blob')) {
                                                  return NavigationActionPolicy
                                                      .ALLOW;
                                                }

                                                if (targetUri == null ||
                                                    scheme != 'https') {
                                                  if (navigationAction
                                                      .isForMainFrame) {
                                                    _lastBlockedMainNavUri =
                                                        targetUri;
                                                  }
                                                  _recordDiagnostic(
                                                    'nav_blocked',
                                                    'non_https main=${navigationAction.isForMainFrame} '
                                                        'redirect=${navigationAction.isRedirect} '
                                                        'url=${_sanitizeUri(targetUri)}',
                                                    warn: true,
                                                  );
                                                  return NavigationActionPolicy
                                                      .CANCEL;
                                                }

                                                if (navigationAction
                                                        .isForMainFrame &&
                                                    targetUri.host
                                                            .toLowerCase() !=
                                                        approvedHost) {
                                                  _lastBlockedMainNavUri =
                                                      targetUri;
                                                  _recordDiagnostic(
                                                    'nav_blocked',
                                                    'unapproved_host main=true '
                                                        'redirect=${navigationAction.isRedirect} '
                                                        'url=${_sanitizeUri(targetUri)}',
                                                    warn: true,
                                                  );
                                                  return NavigationActionPolicy
                                                      .CANCEL;
                                                }
                                                return NavigationActionPolicy
                                                    .ALLOW;
                                              },
                                              onEnterFullscreen: (_) {
                                                unawaited(
                                                  _setFullscreen(
                                                    true,
                                                    fromWebView: true,
                                                  ),
                                                );
                                              },
                                              onExitFullscreen: (_) {
                                                unawaited(
                                                  _setFullscreen(
                                                    false,
                                                    fromWebView: true,
                                                  ),
                                                );
                                              },
                                            )
                                          else
                                            CinematicFallbackSurface(
                                              title: _displayTitle,
                                              providerName:
                                                  _activeProvider.name,
                                              onRetry: _loadCurrentProvider,
                                            ),
                                          if (_isLoading && errorMsg == null)
                                            CinematicLoadingOverlay(
                                              title: _displayTitle,
                                              providerName:
                                                  _activeProvider.name,
                                              progress: _loadProgress,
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
                        if (!_isFullscreen)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: LayoutBuilder(
                              builder: (context, constraints) => CinematicTopBar(
                                title: _displayTitle,
                                subtitle:
                                    '$_contentBadge  •  ${_activeProvider.name}',
                                horizontalPadding: constraints.maxWidth >= 960
                                    ? 48
                                    : 20,
                                onBack: () => Navigator.of(context).maybePop(),
                                onSwitchProvider: _switchProvider,
                                onOpenDiagnostics: _showDiagnosticsSheet,
                                onReload: _loadCurrentProvider,
                                onToggleFullscreen: _toggleFullscreen,
                                onToggleEpisodes:
                                    _activeRequest.contentType ==
                                        EmbedContentType.tv
                                    ? () => setState(
                                        () => _showEpisodes = !_showEpisodes,
                                      )
                                    : null,
                                episodesOpen: _showEpisodes,
                              ),
                            ),
                          ),
                        if (_isFullscreen)
                          CinematicFullscreenOverlay(
                            visible: _overlayVisible,
                            title: _displayTitle,
                            subtitle:
                                '$_contentBadge  •  ${_activeProvider.name}',
                            onExitAndBack: () async {
                              await _setFullscreen(false);
                              if (context.mounted) {
                                await Navigator.of(context).maybePop();
                              }
                            },
                            onSwitchProvider: _switchProvider,
                            onOpenDiagnostics: _showDiagnosticsSheet,
                            onReload: _loadCurrentProvider,
                            onExitFullscreen: () => _setFullscreen(false),
                            onToggleEpisodes:
                                _activeRequest.contentType ==
                                    EmbedContentType.tv
                                ? () => setState(
                                    () => _showEpisodes = !_showEpisodes,
                                  )
                                : null,
                            episodesOpen: _showEpisodes,
                          ),
                      ],
                    ),
                  ),
                  if (_showEpisodes &&
                      _activeRequest.contentType == EmbedContentType.tv)
                    EmbedEpisodeSidePanel(
                      tvId: _activeRequest.tmdbId,
                      activeSeason: _activeRequest.season ?? 1,
                      activeEpisode: _activeRequest.episode ?? 1,
                      onSelectEpisode: _selectEpisode,
                      onClose: () => setState(() => _showEpisodes = false),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
