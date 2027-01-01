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
  if (allowedOrigins.length > 0) {
    var currentOrigin = window.location ? window.location.origin : '';
    if (allowedOrigins.indexOf(currentOrigin) === -1) {
      if (enableDiag) {
        try {
          var skipPayload = JSON.stringify({
            origin: currentOrigin,
            isTop: window.self === window.top
          });
          if (window.self === window.top) {
            console.info('[FLIXORA_AD_DIAG_SKIP] ' + skipPayload);
          } else if (window.top && window.top.postMessage) {
            window.top.postMessage({ __flixoraDiagSkip: 1, json: skipPayload }, '*');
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

  if (enableDiag && window.self === window.top && !window.__flixoraDiagListener) {
    window.__flixoraDiagListener = true;
    window.addEventListener('message', function(e) {
      if (!e || !e.data || typeof e.data.json !== 'string') return;
      if (e.data.__flixoraDiagSkip === 1) {
        console.info('[FLIXORA_AD_DIAG_SKIP] ' + e.data.json);
        return;
      }
      if (e.data.__flixoraDiag !== 1) return;
      if (allowedOrigins.length > 0 && allowedOrigins.indexOf(e.origin) === -1) return;
      console.info('[FLIXORA_AD_DIAG] ' + e.data.json);
    });
  }

  function emitDiag(observerStarted, inspectedCount, hiddenCount) {
    if (!enableDiag || diagLogCount >= 5) return;
    diagLogCount++;
    try {
      var origin = window.location ? window.location.origin : '';
      var isTop = window.self === window.top;
      var payload = JSON.stringify({
        origin: origin,
        isTop: isTop,
        initialized: true,
        observerStarted: observerStarted,
        inspected: inspectedCount,
        hidden: hiddenCount,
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
      var shadowCount = 0;
      var scanLimit = Math.min(allNodes.length, MAX_NODES_PER_PASS);
      for (var k = 0; k < scanLimit && shadowCount < MAX_SHADOW_ROOTS; k++) {
        var sr = allNodes[k].shadowRoot;
        if (sr) {
          shadowCount++;
          observeNode(sr);
          scanElements(sr, depth + 1, stats);
        }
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
        emitDiag(rootObserverStarted, stats.inspected, stats.hidden);
      }
    });
  }

  function startObserver() {
    var stats = { inspected: 0, hidden: 0 };
    if (document.documentElement) {
      rootObserverStarted = observeNode(document.documentElement);
    }
    scanElements(document, 0, stats);
    emitDiag(rootObserverStarted, stats.inspected, stats.hidden);
    if (enableDiag && !postLoadDiagScheduled) {
      postLoadDiagScheduled = true;
      setTimeout(function() {
        var delayedStats = { inspected: 0, hidden: 0 };
        scanElements(document, 0, delayedStats);
        emitDiag(rootObserverStarted, delayedStats.inspected, delayedStats.hidden);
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
