import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/authorized_embed_playback_config.dart';
import '../../domain/dynamic_provider_spec_validator.dart';

/// Builds a static, Flixora-owned JavaScript payload for hiding in-page
/// advertisement overlays inside authorized embed WebViews.
///
/// Security & playback guarantees:
/// - No remote script URLs, `eval()`, `Function()`, or unconditional `<style>`
///   CSS hiding rules.
/// - Re-validates custom CSS selectors via
///   [DynamicProviderSpecValidator.isSafeAdOverlaySelector] and safely
///   JSON-encodes them.
/// - Enforces an in-script `allowedOrigins` check for platforms (such as
///   Windows WebView2) that do not enforce `UserScript.allowedOriginRules`
///   natively.
/// - Evaluates each selector individually via guarded `querySelectorAll()` in a
///   `try/catch` block so a malformed selector cannot terminate filtering, and
///   every candidate passes player-protection checks before hiding.
/// - Protects `<video>`, `<audio>`, `<source>`, `<track>`, `<canvas>`, video
///   ancestors, recognized player containers, and player controls.
/// - Uses non-destructive hiding (`display: none !important`) and a
///   `requestAnimationFrame`-batched `MutationObserver`.
class EmbedAdOverlayFilterScriptBuilder {
  const EmbedAdOverlayFilterScriptBuilder._();

  @visibleForTesting
  static const String adCamelIdentifierPattern =
      r'(?:^|[a-z0-9])Ad(?:s|vert(?:isement)?|Banner|Box|Container|Slot|Unit|Wrapper)?(?=$|[^a-z])';

  @visibleForTesting
  static const String adDelimitedIdentifierPattern =
      r'(?:^|[-_\s])(?:ads?|advert(?:isement)?|insertad)(?=$|[-_\s])';

  @visibleForTesting
  static const String adFreeExclusionPattern =
      r'(?:^|[-_\s])(?:ad[-_]?free|no[-_]?ads?)(?=$|[-_\s])';

  /// Evaluates the same conservative ad-container identifier rules used in the
  /// injected JS against a space-separated class/id [identifier].
  @visibleForTesting
  static bool matchesAdContainerIdentifier(String identifier) {
    final trimmed = identifier.trim();
    if (trimmed.isEmpty) return false;
    if (RegExp(adFreeExclusionPattern, caseSensitive: false)
        .hasMatch(trimmed)) {
      return false;
    }
    return RegExp(adCamelIdentifierPattern).hasMatch(trimmed) ||
        RegExp(adDelimitedIdentifierPattern, caseSensitive: false)
            .hasMatch(trimmed);
  }

  /// Mirrors the exact origin/parent-origin trust decision used in the
  /// injected JS for unit testing.
  @visibleForTesting
  static bool isTrustedFrameContext({
    required List<String> allowedOrigins,
    required String currentOrigin,
    required String currentHref,
    required bool isTop,
    required bool parentAccessible,
    String? parentOrigin,
  }) {
    if (allowedOrigins.isEmpty) return true;
    if (allowedOrigins.contains(currentOrigin)) return true;
    if (isTop) return false;
    final noQuery = currentHref.split(RegExp(r'[?#]')).first.toLowerCase();
    if (noQuery != 'about:blank') return false;
    if (!parentAccessible) return false;
    final pOrigin = parentOrigin ?? '';
    return pOrigin.isNotEmpty && allowedOrigins.contains(pOrigin);
  }

  /// Returns `null` when [AuthorizedEmbedPlaybackConfig.allowJavaScript] is
  /// `false`, or when both [AuthorizedEmbedPlaybackConfig.blockAdOverlays] is
  /// `false` and no valid custom selectors are configured.
  static String? buildForConfig(
    AuthorizedEmbedPlaybackConfig config, {
    bool enableDiagnostics = kDebugMode,
  }) {
    if (!config.allowJavaScript) return null;
    final permittedOrigins = <String>{
      ...config.allowedOrigins,
      if (config.allowSubframeHttps) ...config.allowedSubframeOrigins,
    };
    return build(
      blockAdOverlays: config.blockAdOverlays,
      adOverlaySelectors: config.adOverlaySelectors,
      allowedOrigins: permittedOrigins,
      enableDiagnostics: enableDiagnostics,
    );
  }

  /// Builds the filter script from explicit parameters, returning `null` if
  /// filtering is disabled and no valid selectors remain.
  static String? build({
    required bool blockAdOverlays,
    List<String> adOverlaySelectors = const <String>[],
    Set<String> allowedOrigins = const <String>{},
    bool enableDiagnostics = kDebugMode,
  }) {
    final safeSelectors = <String>[
      for (final raw in adOverlaySelectors)
        if (DynamicProviderSpecValidator.isSafeAdOverlaySelector(raw))
          raw.trim(),
    ];

    if (!blockAdOverlays && safeSelectors.isEmpty) {
      return null;
    }

    final encodedSelectors = jsonEncode(safeSelectors);
    final encodedOrigins = jsonEncode(allowedOrigins.toList(growable: false));
    final enableHeuristic = blockAdOverlays ? 'true' : 'false';
    final diagEnabled = enableDiagnostics ? 'true' : 'false';

    return '''
(function() {
  var allowedOrigins = $encodedOrigins;
  var enableDiag = $diagEnabled;
  if (enableDiag && window.self === window.top && !window.__flixoraDiagListener) {
    window.__flixoraDiagListener = true;
    window.addEventListener('message', function(e) {
      if (!e || !e.data || typeof e.data.json !== 'string') return;
      if (e.data.__flixoraDiagSkip === 1) {
        console.info('[FLIXORA_AD_DIAG_SKIP] ' + e.data.json);
        return;
      }
      if (e.data.__flixoraDiag !== 1) return;
      if (allowedOrigins.length === 0 || allowedOrigins.indexOf(e.origin) === -1) return;
      console.info('[FLIXORA_AD_DIAG] ' + e.data.json);
    });
  }
  function isTrustedAboutBlankChild() {
    if (window.self === window.top) return false;
    var rawHref = window.location ? (window.location.href || '') : '';
    var noQuery = rawHref.split(/[?#]/)[0].toLowerCase();
    if (noQuery !== 'about:blank') return false;
    try {
      if (!window.parent || window.parent === window.self) return false;
      var parentDoc = window.parent.document;
      if (!parentDoc) return false;
      var parentOrigin = window.parent.location ? window.parent.location.origin : '';
      return Boolean(parentOrigin) && allowedOrigins.indexOf(parentOrigin) !== -1;
    } catch (_) {
      return false;
    }
  }
  if (allowedOrigins.length > 0) {
    var currentOrigin = window.location ? window.location.origin : '';
    if (allowedOrigins.indexOf(currentOrigin) === -1 && !isTrustedAboutBlankChild()) {
      if (enableDiag) {
        try {
          var emitSkipDiag = function(phase) {
            try {
              var rawHref = window.location ? (window.location.href || '') : '';
              var noQuery = rawHref.split(/[?#]/)[0];
              var scheme = window.location ? (window.location.protocol || '') : '';
              var isOpaque = currentOrigin === 'null' || !currentOrigin;
              var isAboutBlank = noQuery.toLowerCase() === 'about:blank';
              var isSrcdoc = noQuery.toLowerCase() === 'about:srcdoc';
              var hasParent = Boolean(window.parent && window.parent !== window.self);
              var parentAccessible = false;
              try {
                parentAccessible = Boolean(
                  hasParent && window.parent.document && window.parent.document.title !== undefined
                );
              } catch (_) {
                parentAccessible = false;
              }
              var bodyText = '';
              try {
                bodyText = document && document.body
                  ? (document.body.innerText || document.body.textContent || '')
                  : '';
              } catch (_) {
                bodyText = '';
              }
              var skipPayload = JSON.stringify({
                origin: currentOrigin,
                isTop: window.self === window.top,
                phase: phase,
                scheme: scheme,
                url: (isAboutBlank || isSrcdoc) ? noQuery : scheme + '//<redacted>',
                isAboutBlank: isAboutBlank,
                isSrcdoc: isSrcdoc,
                isOpaque: isOpaque,
                hasParent: hasParent,
                parentAccessible: parentAccessible,
                hasVpnText: /\\bfree\\s+vpn\\b/i.test(bodyText),
                hasDownloadText: /\\bfree\\s+download\\b|\\bdownload\\b/i.test(bodyText)
              });
              if (window.self === window.top) {
                console.info('[FLIXORA_AD_DIAG_SKIP] ' + skipPayload);
              } else if (window.top && window.top.postMessage) {
                window.top.postMessage({ __flixoraDiagSkip: 1, json: skipPayload }, '*');
              }
            } catch (_) {}
          };
          emitSkipDiag('init');
          if (currentOrigin === 'null') {
            setTimeout(function() { emitSkipDiag('delayed'); }, 1500);
          }
        } catch (_) {}
      }
      return;
    }
  }
  if (window.__flixoraAdFilterActive) return;
  window.__flixoraAdFilterActive = true;

  var customSelectors = $encodedSelectors;
  var enableHeuristic = $enableHeuristic;
  var diagLogCount = 0;
  var postLoadDiagScheduled = false;
  var HIDDEN_ATTR = 'data-flixora-ad-hidden';
  var MAX_NODES_PER_PASS = 250;
  var MAX_SHADOW_ROOTS = 20;
  var CTA_PATTERN = /\\b(download|vpn|install|sponsored|advertisement|free\\s+vpn|get\\s+app)\\b/i;
  var AD_CAMEL_ID_PATTERN = /$adCamelIdentifierPattern/;
  var AD_DELIMITED_ID_PATTERN = /$adDelimitedIdentifierPattern/i;
  var AD_FREE_EXCLUSION_PATTERN = /$adFreeExclusionPattern/i;
  var PLAYER_CLASS_PATTERN = /(vjs-|jw-|plyr|shaka-|video-js|art-|dplayer|player-control|player__control)/i;
  var CONTROL_LABEL_PATTERN = /(play|pause|seek|volume|mute|fullscreen|caption|subtitle|quality|settings|speed|audio|pip)/i;
  var PROTECTED_DESCENDANT_SELECTOR =
    'video, audio, source, track, canvas, [role="slider"], .vjs-control-bar, .jw-controls, .plyr__controls, .shaka-controls-container, ' +
    '[aria-label*="play" i], [aria-label*="pause" i], [aria-label*="seek" i], [aria-label*="volume" i], ' +
    '[aria-label*="fullscreen" i], [aria-label*="subtitle" i], [aria-label*="caption" i], [aria-label*="quality" i], [aria-label*="settings" i]';

  function isProtectedPlayerElement(el) {
    if (!el || el.nodeType !== 1) return true;
    var tag = (el.tagName || '').toUpperCase();
    if (tag === 'VIDEO' || tag === 'AUDIO' || tag === 'SOURCE' ||
        tag === 'TRACK' || tag === 'CANVAS' || tag === 'HTML' ||
        tag === 'BODY' || tag === 'HEAD') {
      return true;
    }
    if (el.closest && el.closest('video, audio, source, track')) {
      return true;
    }
    var role = (el.getAttribute('role') || '').toLowerCase();
    if (role === 'slider') return true;
    var cls = typeof el.className === 'string' ? el.className : '';
    if (PLAYER_CLASS_PATTERN.test(cls)) return true;
    var aria = el.getAttribute('aria-label') || '';
    if (CONTROL_LABEL_PATTERN.test(aria)) return true;
    try {
      if (el.querySelector && el.querySelector(PROTECTED_DESCENDANT_SELECTOR)) {
        return true;
      }
    } catch (_) {
      return true;
    }
    return false;
  }

  function hideAdElement(el) {
    if (!el || el.nodeType !== 1) return false;
    if (el.getAttribute(HIDDEN_ATTR) === '1') return false;
    if (isProtectedPlayerElement(el)) return false;
    el.setAttribute(HIDDEN_ATTR, '1');
    el.style.setProperty('display', 'none', 'important');
    el.style.setProperty('visibility', 'hidden', 'important');
    el.style.setProperty('pointer-events', 'none', 'important');
    return true;
  }

  function hasExternalPromoLink(el) {
    var links = [];
    if ((el.tagName || '').toUpperCase() === 'A') {
      links.push(el);
    } else if (el.querySelectorAll) {
      links = el.querySelectorAll('a[href]');
    }
    var pageOrigin = window.location ? window.location.origin : '';
    for (var i = 0; i < links.length; i++) {
      var href = links[i].getAttribute('href') || '';
      if (!/^https?:\\/\\//i.test(href)) continue;
      try {
        var destOrigin = new URL(href, window.location.href).origin;
        if (destOrigin && destOrigin !== pageOrigin) return true;
      } catch (_) {}
      if ((links[i].getAttribute('target') || '').toLowerCase() === '_blank') {
        return true;
      }
    }
    return false;
  }

  function hasPromotionalAction(el, style) {
    if (hasExternalPromoLink(el)) return true;
    var tag = (el.tagName || '').toUpperCase();
    var role = (el.getAttribute('role') || '').toLowerCase();
    if (tag === 'BUTTON' || role === 'button' || el.hasAttribute('onclick')) {
      return true;
    }
    if (el.querySelector && el.querySelector('button, [role="button"], [onclick]')) {
      return true;
    }
    if (style && style.cursor === 'pointer') {
      return true;
    }
    return false;
  }

  function hasAdContainerIdentifier(el) {
    if (!el || el.nodeType !== 1) return false;
    var cls = typeof el.className === 'string' ? el.className : '';
    var id = el.id || '';
    var ident = (cls + ' ' + id).trim();
    if (!ident) return false;
    if (AD_FREE_EXCLUSION_PATTERN.test(ident)) return false;
    return AD_CAMEL_ID_PATTERN.test(ident) || AD_DELIMITED_ID_PATTERN.test(ident);
  }

  function isLikelyAdOverlay(el) {
    if (!enableHeuristic || !el || el.nodeType !== 1) return false;
    if (el.getAttribute(HIDDEN_ATTR) === '1') return false;
    if (isProtectedPlayerElement(el)) return false;
    var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
    if (!style) return false;
    var pos = style.position;
    if (pos !== 'fixed' && pos !== 'absolute') return false;
    var rawZ = (style.zIndex || '').trim().toLowerCase();
    if (rawZ !== 'auto' && rawZ !== '') {
      var zIndex = parseInt(rawZ, 10);
      if (isNaN(zIndex) || zIndex <= 0) return false;
    }
    if (hasAdContainerIdentifier(el)) {
      return true;
    }
    if (!hasPromotionalAction(el, style)) return false;
    var text = (el.innerText || el.textContent || '') + ' ' +
      (el.getAttribute('aria-label') || '') + ' ' +
      (el.getAttribute('title') || '');
    return CTA_PATTERN.test(text);
  }

  function observeNode(target) {
    if (!target || target.__flixoraObserved) return false;
    if (typeof MutationObserver !== 'function') return false;
    target.__flixoraObserved = true;
    var observer = new MutationObserver(function(mutations) {
      if (mutations && mutations.length > 0) {
        scheduleScan();
      }
    });
    observer.observe(target, { childList: true, subtree: true });
    return true;
  }

  function collectOverlayDiag(root) {
    var out = [];
    try {
      var els = root.querySelectorAll('div, section, aside, a, button, img, iframe, span, article');
      for (var i = 0; i < els.length && out.length < 8; i++) {
        var el = els[i];
        var st = window.getComputedStyle ? window.getComputedStyle(el) : null;
        if (!st) continue;
        if (st.position !== 'fixed' && st.position !== 'absolute') continue;
        if (el.querySelector && el.querySelector('video, audio')) continue;
        var promoText = (el.innerText || el.textContent || '') + ' ' +
          (el.getAttribute('aria-label') || '') + ' ' +
          (el.getAttribute('title') || '');
        out.push({
          tag: el.tagName,
          id: el.id || '',
          cls: (typeof el.className === 'string' ? el.className : '').slice(0, 50),
          role: el.getAttribute('role') || '',
          pos: st.position,
          z: st.zIndex,
          hasImg: Boolean((el.querySelector && el.querySelector('img, svg')) || el.tagName === 'IMG'),
          hasText: ((el.innerText || '').trim().length > 0),
          hasPromoText: CTA_PATTERN.test(promoText),
          hidden: el.getAttribute(HIDDEN_ATTR) === '1'
        });
      }
    } catch (_) {}
    return out;
  }

  function emitDiag(observerStarted, stats) {
    if (!enableDiag || diagLogCount >= 5) return;
    diagLogCount++;
    try {
      var origin = window.location ? window.location.origin : '';
      var isTop = window.self === window.top;
      var bodyText = '';
      try {
        bodyText = document && document.body
          ? (document.body.innerText || document.body.textContent || '')
          : '';
      } catch (_) {
        bodyText = '';
      }
      var hasVpn = Boolean(stats.hasVpnText) || /\\bfree\\s+vpn\\b/i.test(bodyText);
      var hasDl = Boolean(stats.hasDownloadText) || /\\bfree\\s+download\\b/i.test(bodyText);
      var payload = JSON.stringify({
        origin: origin,
        isTop: isTop,
        initialized: true,
        observerStarted: observerStarted,
        inspected: stats.inspected,
        hidden: stats.hidden,
        shadowFound: stats.shadowFound || 0,
        shadowTraversed: stats.shadowTraversed || 0,
        hitCandidateLimit: Boolean(stats.hitCandidateLimit),
        hitAllNodesLimit: Boolean(stats.hitAllNodesLimit),
        hitShadowLimit: Boolean(stats.hitShadowLimit),
        hasVpnText: hasVpn,
        hasDownloadText: hasDl,
        overlays: collectOverlayDiag(document)
      });
      if (isTop) {
        console.info('[FLIXORA_AD_DIAG] ' + payload);
      } else if (window.top && window.top.postMessage) {
        window.top.postMessage({ __flixoraDiag: 1, json: payload }, '*');
      }
    } catch (_) {}
  }

  function scanElements(root, depth, stats) {
    if (!root || !root.querySelectorAll || depth > 2) return;
    if (customSelectors && customSelectors.length > 0) {
      for (var s = 0; s < customSelectors.length; s++) {
        try {
          var matched = root.querySelectorAll(customSelectors[s]);
          for (var i = 0; i < matched.length && i < MAX_NODES_PER_PASS; i++) {
            stats.inspected++;
            if (hideAdElement(matched[i])) {
              stats.hidden++;
            }
          }
        } catch (_) {}
      }
    }
    if (enableHeuristic) {
      var candidates = root.querySelectorAll('div, section, aside, a, span, button, article');
      if (enableDiag && candidates.length > MAX_NODES_PER_PASS) {
        stats.hitCandidateLimit = true;
      }
      var limit = Math.min(candidates.length, MAX_NODES_PER_PASS);
      for (var j = 0; j < limit; j++) {
        var el = candidates[j];
        stats.inspected++;
        if (isLikelyAdOverlay(el) && hideAdElement(el)) {
          stats.hidden++;
        }
      }
    }
    if (depth === 0) {
      var allNodes = root.querySelectorAll('*');
      if (enableDiag && allNodes.length > MAX_NODES_PER_PASS) {
        stats.hitAllNodesLimit = true;
      }
      var shadowCount = 0;
      var scanLimit = Math.min(allNodes.length, MAX_NODES_PER_PASS);
      for (var k = 0; k < scanLimit && shadowCount < MAX_SHADOW_ROOTS; k++) {
        var sr = allNodes[k].shadowRoot;
        if (sr) {
          shadowCount++;
          if (enableDiag) {
            stats.shadowFound = (stats.shadowFound || 0) + 1;
            stats.shadowTraversed = (stats.shadowTraversed || 0) + 1;
            try {
              var srText = sr.textContent || '';
              if (/\\bfree\\s+vpn\\b/i.test(srText)) stats.hasVpnText = true;
              if (/\\bfree\\s+download\\b/i.test(srText)) stats.hasDownloadText = true;
            } catch (_) {}
          }
          observeNode(sr);
          scanElements(sr, depth + 1, stats);
        }
      }
      if (enableDiag && shadowCount >= MAX_SHADOW_ROOTS) {
        stats.hitShadowLimit = true;
      }
    }
  }

  var rootObserverStarted = false;
  var pendingScan = false;
  function scheduleScan() {
    if (pendingScan) return;
    pendingScan = true;
    var raf = window.requestAnimationFrame || function(cb) { return setTimeout(cb, 16); };
    raf(function() {
      pendingScan = false;
      var stats = { inspected: 0, hidden: 0 };
      scanElements(document, 0, stats);
      if (stats.hidden > 0) {
        emitDiag(rootObserverStarted, stats);
      }
    });
  }

  function startObserver() {
    var stats = { inspected: 0, hidden: 0 };
    if (document.documentElement) {
      rootObserverStarted = observeNode(document.documentElement);
    }
    scanElements(document, 0, stats);
    emitDiag(rootObserverStarted, stats);
    if (enableDiag && !postLoadDiagScheduled) {
      postLoadDiagScheduled = true;
      setTimeout(function() {
        var delayedStats = { inspected: 0, hidden: 0 };
        scanElements(document, 0, delayedStats);
        emitDiag(rootObserverStarted, delayedStats);
      }, 2000);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', startObserver, { once: true });
  } else {
    startObserver();
  }
})();
''';
  }
}
