import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../domain/authorized_embed_playback_config.dart';
import '../../domain/dynamic_provider_spec.dart';
import '../../domain/embed_origin_policy.dart';
import 'embed_iframe_wrapper_builder.dart';

enum EmbedPlaybackStatus { loading, ready, error, crashed }

enum EmbedSecurityEventType {
  webViewCreated,
  loadStarted,
  loadFinished,
  navAllowed,
  navBlocked,
  redirectBlocked,
  httpError,
  webResourceError,
  subframeResourceError,
  connectionAbortedSuppressed,
  consoleError,
  loadTimeout,
  popupBlocked,
  downloadBlocked,
  permissionDenied,
  sslError,
  rendererCrash,
  disposed,
}

class EmbedSecurityEvent {
  const EmbedSecurityEvent({
    required this.type,
    required this.detail,
  });

  final EmbedSecurityEventType type;
  final String detail;
}

/// Platform-neutral runtime security guard for [AuthorizedEmbedPlaybackPage].
///
/// Enforces [EmbedOriginPolicy] on every navigation, redirect, subframe, popup,
/// download, permission request, SSL error, and renderer crash, and exposes
/// deterministic state for both real platform WebViews and unit/widget tests.
class AuthorizedEmbedGuard extends ChangeNotifier {
  AuthorizedEmbedGuard({
    required this.config,
    this.logger,
    this.loadTimeout = const Duration(seconds: 20),
    this.isWindowsOverride,
  }) {
    _validateInitial();
  }

  final AuthorizedEmbedPlaybackConfig config;
  final AppLogger? logger;
  final Duration loadTimeout;
  final bool? isWindowsOverride;

  EmbedPlaybackStatus _status = EmbedPlaybackStatus.loading;
  String? _errorMessage;
  int _progress = 0;
  bool _disposed = false;
  Timer? _loadTimer;
  Uri? _lastMainUrl;
  Uri? _pendingBlockedPopupUri;
  final List<EmbedSecurityEvent> _events = <EmbedSecurityEvent>[];

  EmbedPlaybackStatus get status => _status;
  String? get errorMessage => _errorMessage;
  int get progress => _progress;
  bool get isDisposed => _disposed;
  List<EmbedSecurityEvent> get securityEvents =>
      List<EmbedSecurityEvent>.unmodifiable(_events);

  /// Count of blocked subframe navigations/redirects in the current session.
  int get blockedSubframeCount => _events
      .where(
        (e) =>
            (e.type == EmbedSecurityEventType.navBlocked ||
                e.type == EmbedSecurityEventType.redirectBlocked) &&
            e.detail.startsWith('main=false'),
      )
      .length;

  /// Distinguishes top-level document loading from actual player readiness.
  /// Never claims a video is playable merely because document progress hit 100%.
  String get diagnosticSummary {
    switch (_status) {
      case EmbedPlaybackStatus.loading:
        return 'Loading top-level embed document ($_progress%)...';
      case EmbedPlaybackStatus.error:
      case EmbedPlaybackStatus.crashed:
        return _errorMessage ?? 'Embed document failed to load.';
      case EmbedPlaybackStatus.ready:
        final blockedSubframes = blockedSubframeCount;
        if (!config.allowJavaScript && blockedSubframes > 0) {
          return 'Top-level document loaded (100%), but JavaScript is disabled '
              'and $blockedSubframes subframe navigation(s) were blocked — '
              'embedded player cannot initialize.';
        }
        if (!config.allowJavaScript) {
          return 'Top-level document loaded (100%), but JavaScript is disabled — '
              'interactive player scripts cannot execute.';
        }
        if (blockedSubframes > 0) {
          return 'Top-level document loaded (100%), but $blockedSubframes '
              'subframe navigation(s) were blocked — inner player frame may be blank.';
        }
        return 'Top-level document loaded (100%). Actual video playback depends '
            'on the embed player initializing inside the page.';
    }
  }

  /// Validated initial HTTPS [Uri], or `null` if [config] fails authorization
  /// or [EmbedOriginPolicy] validation.
  Uri? get initialUri {
    if (!config.source.isAuthorizedEmbed) return null;
    final uri = config.source.uri;
    final allowed = EmbedOriginPolicy.isAllowedNavigation(
      uri,
      isMainFrame: true,
      allowedOrigins: config.allowedOrigins,
    );
    return allowed ? uri : null;
  }

  static String _sanitizeUri(Uri? uri) {
    if (uri == null) return '<null>';
    if (!uri.hasScheme) return '<invalid>';
    return uri.replace(query: '', fragment: '', userInfo: '').toString();
  }

  void _logInfo(String message) {
    logger?.info('AuthorizedEmbed', message);
  }

  void _logWarning(String message) {
    logger?.warning('AuthorizedEmbed', message);
  }

  void _armLoadTimer() {
    _loadTimer?.cancel();
    if (_disposed || loadTimeout <= Duration.zero) return;
    _loadTimer = Timer(loadTimeout, _onLoadTimeout);
  }

  void _cancelLoadTimer() {
    _loadTimer?.cancel();
    _loadTimer = null;
  }

  void _onLoadTimeout() {
    if (_disposed || _status != EmbedPlaybackStatus.loading) return;
    // If DOMContentLoaded (>= 66%) already fired, a slow or blocked third-party
    // subresource is stalling window.onload; reveal the already-parsed player
    // instead of covering it with a fatal error screen.
    if (_progress >= 66) {
      _status = EmbedPlaybackStatus.ready;
      _errorMessage = null;
      _events.add(
        EmbedSecurityEvent(
          type: EmbedSecurityEventType.loadTimeout,
          detail: 'load_timeout_after_dom_interactive (progress=$_progress)',
        ),
      );
      _logWarning(
        'load_timeout_after_dom_interactive provider=${config.source.id} progress=$_progress',
      );
      notifyListeners();
      return;
    }

    _status = EmbedPlaybackStatus.error;
    _errorMessage = 'Timed out waiting for embed page to load.';
    _events.add(
      const EmbedSecurityEvent(
        type: EmbedSecurityEventType.loadTimeout,
        detail: 'load_timeout',
      ),
    );
    _logWarning('load_timeout provider=${config.source.id}');
    notifyListeners();
  }

  void _validateInitial() {
    final uri = initialUri;
    final sanitized = _sanitizeUri(config.source.uri);
    if (uri == null) {
      _status = EmbedPlaybackStatus.error;
      _errorMessage =
          'Embed source is not authorized or failed origin validation.';
      _logWarning(
        'init_rejected provider=${config.source.id} url=$sanitized '
        'authorized=${config.source.isAuthorizedEmbed}',
      );
    } else {
      _logInfo(
        'init_accepted provider=${config.source.id} url=$sanitized '
        'js=${config.allowJavaScript} subframeHttps=${config.allowSubframeHttps}',
      );
      _armLoadTimer();
    }
  }

  void onWebViewCreated() {
    if (_disposed) return;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.webViewCreated,
        detail: 'provider=${config.source.id}',
      ),
    );
    _logInfo('webview_created provider=${config.source.id}');
    notifyListeners();
  }

  void onWebViewUnavailable(String reason) {
    if (_disposed) return;
    _cancelLoadTimer();
    _status = EmbedPlaybackStatus.error;
    _errorMessage = reason;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.webResourceError,
        detail: reason,
      ),
    );
    _logWarning('webview_unavailable provider=${config.source.id} reason=$reason');
    notifyListeners();
  }

  void onPageStarted({Uri? url, bool isMainFrame = true}) {
    if (_disposed || initialUri == null || !isMainFrame) return;
    final target = url ?? initialUri;
    // Do not regress an already-ready document for duplicate/same-URL loadStart
    // callbacks; only legitimate new main-frame navigations restart loading.
    if (_status == EmbedPlaybackStatus.ready &&
        (url == null || _sanitizeUri(url) == _sanitizeUri(_lastMainUrl))) {
      return;
    }
    _lastMainUrl = target;
    _status = EmbedPlaybackStatus.loading;
    _errorMessage = null;
    _armLoadTimer();
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.loadStarted,
        detail: _sanitizeUri(target),
      ),
    );
    _logInfo('load_started provider=${config.source.id} url=${_sanitizeUri(target)}');
    notifyListeners();
  }

  void onPageFinished({Uri? url}) {
    if (_disposed || _status == EmbedPlaybackStatus.crashed) return;
    _cancelLoadTimer();
    if (url != null) {
      _lastMainUrl = url;
    } else {
      _lastMainUrl ??= initialUri;
    }
    if (_errorMessage == null) {
      _status = EmbedPlaybackStatus.ready;
    }
    _progress = 100;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.loadFinished,
        detail: 'document_loaded (status=${_status.name})',
      ),
    );
    _logInfo('load_finished provider=${config.source.id} status=${_status.name}');
    notifyListeners();
  }

  void onProgressChanged(int progress) {
    if (_disposed ||
        _status == EmbedPlaybackStatus.error ||
        _status == EmbedPlaybackStatus.crashed) {
      return;
    }
    _progress = progress.clamp(0, 100);
    if (_progress >= 100 &&
        _status == EmbedPlaybackStatus.loading &&
        _errorMessage == null) {
      _cancelLoadTimer();
      _lastMainUrl ??= initialUri;
      _status = EmbedPlaybackStatus.ready;
      _events.add(
        const EmbedSecurityEvent(
          type: EmbedSecurityEventType.loadFinished,
          detail: 'document_loaded (progress=100)',
        ),
      );
      _logInfo('load_progress_complete provider=${config.source.id}');
    }
    notifyListeners();
  }

  void onWebResourceError(
    String description, {
    bool isMainFrame = true,
    bool isConnectionAborted = false,
    Uri? url,
  }) {
    if (_disposed) return;
    final cleanDesc = description.trim();
    final sanitizedUrl = _sanitizeUri(url);

    if (!isMainFrame) {
      _events.add(
        EmbedSecurityEvent(
          type: EmbedSecurityEventType.subframeResourceError,
          detail: 'main=false url=$sanitizedUrl desc=$cleanDesc',
        ),
      );
      _logWarning(
        'subframe_resource_error provider=${config.source.id} url=$sanitizedUrl desc=$cleanDesc',
      );
      notifyListeners();
      return;
    }

    if (isConnectionAborted && _status == EmbedPlaybackStatus.ready) {
      _events.add(
        EmbedSecurityEvent(
          type: EmbedSecurityEventType.connectionAbortedSuppressed,
          detail: 'post_load_abort url=$sanitizedUrl desc=$cleanDesc',
        ),
      );
      _logInfo(
        'post_load_abort_suppressed provider=${config.source.id} url=$sanitizedUrl',
      );
      notifyListeners();
      return;
    }

    _cancelLoadTimer();
    _status = EmbedPlaybackStatus.error;
    _errorMessage = cleanDesc.isEmpty
        ? 'Failed to load embedded player.'
        : 'Failed to load embedded player: $cleanDesc';
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.webResourceError,
        detail: 'main=true url=$sanitizedUrl desc=$cleanDesc',
      ),
    );
    _logWarning(
      'web_resource_error provider=${config.source.id} url=$sanitizedUrl desc=$cleanDesc',
    );
    notifyListeners();
  }

  /// Records a sanitized and truncated JavaScript console error without
  /// failing the main document or leaking query parameters/tokens.
  void onConsoleError(String message) {
    if (_disposed) return;
    final sanitized = _sanitizeConsoleMessage(message);
    if (sanitized.isEmpty) return;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.consoleError,
        detail: sanitized,
      ),
    );
    _logWarning('console_error provider=${config.source.id} msg=$sanitized');
    notifyListeners();
  }

  static String _sanitizeConsoleMessage(String raw) {
    var msg = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (msg.isEmpty) return '';
    // Strip query strings and fragments from any embedded URLs.
    msg = msg.replaceAllMapped(
      RegExp(r'https?://[^\s"<>]+', caseSensitive: false),
      (m) {
        final parsed = Uri.tryParse(m.group(0)!);
        return parsed != null ? _sanitizeUri(parsed) : '<url>';
      },
    );
    // Redact common credential/token key=value or Bearer patterns.
    msg = msg.replaceAll(
      RegExp(
        r'(token|key|secret|password|auth|authorization)\s*[:=]\s*[^\s,;]+',
        caseSensitive: false,
      ),
      r'$1=<redacted>',
    );
    msg = msg.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
      'Bearer <redacted>',
    );
    if (msg.length > 160) {
      msg = '${msg.substring(0, 157)}...';
    }
    return msg;
  }

  /// Records HTTP errors from the embedded WebView; main-frame 4xx/5xx errors
  /// transition the page into an explicit error state.
  void onReceivedHttpError({
    required int statusCode,
    required bool isMainFrame,
    Uri? url,
  }) {
    if (_disposed) return;
    final sanitized = _sanitizeUri(url);
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.httpError,
        detail: 'status=$statusCode main=$isMainFrame url=$sanitized',
      ),
    );
    _logWarning(
      'http_error provider=${config.source.id} status=$statusCode main=$isMainFrame url=$sanitized',
    );
    if (isMainFrame && statusCode >= 400) {
      _cancelLoadTimer();
      _status = EmbedPlaybackStatus.error;
      _errorMessage = 'Embed provider returned HTTP $statusCode.';
      notifyListeners();
    }
  }

  /// Evaluates any main-frame or subframe navigation/redirect against
  /// [EmbedOriginPolicy].
  bool handleNavigationRequest(
    Uri? target, {
    required bool isMainFrame,
    bool isRedirect = false,
  }) {
    if (_disposed) return false;
    if (isMainFrame && _pendingBlockedPopupUri != null) {
      final pendingPopup = _pendingBlockedPopupUri;
      _pendingBlockedPopupUri = null;
      if (config.blockPopups && target == pendingPopup) {
        final sanitized = _sanitizeUri(target);
        _events.add(
          EmbedSecurityEvent(
            type: EmbedSecurityEventType.popupBlocked,
            detail: 'main_frame_popup_suppressed target=$sanitized',
          ),
        );
        _logWarning(
          'popup_main_frame_suppressed provider=${config.source.id} url=$sanitized',
        );
        notifyListeners();
        return false;
      }
    }

    final isWrapperNavigation = isMainFrame &&
        !isRedirect &&
        config.embedMode == EmbedMode.iframeWrapper &&
        target == EmbedIframeWrapperBuilder.wrapperUri;

    final allowed = isWrapperNavigation ||
        EmbedOriginPolicy.isAllowedNavigation(
          target,
          isMainFrame: isMainFrame,
          allowedOrigins: config.allowedOrigins,
          allowSubframeHttps: config.allowSubframeHttps,
          allowedSubframeOrigins: config.allowedSubframeOrigins,
        );
    final sanitized = _sanitizeUri(target);
    if (allowed) {
      if (isMainFrame) {
        _events.add(
          EmbedSecurityEvent(
            type: EmbedSecurityEventType.navAllowed,
            detail: 'main=$isMainFrame target=$sanitized',
          ),
        );
        _logInfo('nav_allowed main=true redirect=$isRedirect url=$sanitized');
      }
      return true;
    }

    final eventType = isRedirect
        ? EmbedSecurityEventType.redirectBlocked
        : EmbedSecurityEventType.navBlocked;
    _events.add(
      EmbedSecurityEvent(
        type: eventType,
        detail: 'main=$isMainFrame target=$sanitized',
      ),
    );
    _logWarning(
      '${eventType.name} main=$isMainFrame redirect=$isRedirect url=$sanitized',
    );
    if (isMainFrame && _status != EmbedPlaybackStatus.ready) {
      _cancelLoadTimer();
      _status = EmbedPlaybackStatus.error;
      _errorMessage = isRedirect
          ? 'Blocked redirect to unapproved origin.'
          : 'Blocked navigation to unapproved origin or unsafe scheme.';
    }
    notifyListeners();
    return false;
  }

  /// Always blocks popups and new windows.
  bool handlePopupRequest(Uri? target) {
    if (_disposed) return false;
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    if (config.blockPopups && isWindows && target != null) {
      // `flutter_inappwebview_windows` falls back to `loadUrl(urlRequest)`
      // when `onCreateWindow` returns false; suppress that follow-up load.
      _pendingBlockedPopupUri = target;
    }
    final sanitized = _sanitizeUri(target);
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.popupBlocked,
        detail: sanitized,
      ),
    );
    _logWarning(
      'popup_blocked provider=${config.source.id} blockPopups=${config.blockPopups} url=$sanitized',
    );
    notifyListeners();
    return false;
  }

  /// Always blocks file downloads from embedded pages.
  bool handleDownloadRequest(Uri? target) {
    if (_disposed) return false;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.downloadBlocked,
        detail: target?.scheme ?? 'unknown',
      ),
    );
    notifyListeners();
    return false;
  }

  /// Always denies WebView runtime permission requests (camera, mic, etc.).
  bool handlePermissionRequest(List<String> resources) {
    if (_disposed) return false;
    _events.add(
      EmbedSecurityEvent(
        type: EmbedSecurityEventType.permissionDenied,
        detail: resources.join(','),
      ),
    );
    notifyListeners();
    return false;
  }

  /// Records and surfaces an SSL/TLS error; never bypasses certificate checks.
  void handleSslError() {
    if (_disposed) return;
    _cancelLoadTimer();
    _status = EmbedPlaybackStatus.error;
    _errorMessage = 'TLS certificate validation failed. Connection cancelled.';
    _events.add(
      const EmbedSecurityEvent(
        type: EmbedSecurityEventType.sslError,
        detail: 'certificate_rejected',
      ),
    );
    _logWarning('ssl_error provider=${config.source.id}');
    notifyListeners();
  }

  /// Marks the WebView renderer as crashed without opening any fallback URL.
  void handleRendererCrash() {
    if (_disposed) return;
    _cancelLoadTimer();
    _status = EmbedPlaybackStatus.crashed;
    _errorMessage = 'Embedded player renderer stopped unexpectedly.';
    _events.add(
      const EmbedSecurityEvent(
        type: EmbedSecurityEventType.rendererCrash,
        detail: 'render_process_gone',
      ),
    );
    _logWarning('renderer_crash provider=${config.source.id}');
    notifyListeners();
  }

  /// Resets transient error/crash state so the host can reload [initialUri].
  bool retry() {
    if (_disposed || initialUri == null) return false;
    _status = EmbedPlaybackStatus.loading;
    _errorMessage = null;
    _progress = 0;
    _armLoadTimer();
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _cancelLoadTimer();
    _disposed = true;
    _events.add(
      const EmbedSecurityEvent(
        type: EmbedSecurityEventType.disposed,
        detail: 'guard_disposed',
      ),
    );
    super.dispose();
  }
}
