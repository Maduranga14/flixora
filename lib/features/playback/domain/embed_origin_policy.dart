import 'dynamic_provider_spec_validator.dart';

/// Pure Dart security policy governing embed origin normalization and WebView
/// navigation filtering for authorized `embeddedDeferred` playback.
class EmbedOriginPolicy {
  const EmbedOriginPolicy._();

  static const Set<String> dangerousSchemes = <String>{
    'file',
    'javascript',
    'intent',
    'data',
    'vbscript',
    'content',
    'market',
    'tel',
    'mailto',
    'blob',
  };

  /// Normalizes a safe HTTPS [uri] to its canonical `scheme://host[:port]`
  /// origin string, or returns `null` if [uri] is not a safe public HTTPS URL.
  static String? normalizeOrigin(Uri? uri) {
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    if (!DynamicProviderSpecValidator.isSafeHttpsUrl(uri.toString())) {
      return null;
    }
    final host = uri.host.toLowerCase();
    final portSuffix = (uri.hasPort && uri.port != 443) ? ':${uri.port}' : '';
    return 'https://$host$portSuffix';
  }

  /// Validates and normalizes an iterable of configured origin strings,
  /// discarding any non-HTTPS, private-IP, or malformed entries.
  static Set<String> validateAllowedOrigins(Iterable<String> rawOrigins) {
    final result = <String>{};
    for (final raw in rawOrigins) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (!DynamicProviderSpecValidator.isExactSafeHttpsOrigin(trimmed)) {
        continue;
      }
      final normalized = normalizeOrigin(Uri.tryParse(trimmed));
      if (normalized != null) {
        result.add(normalized);
      }
    }
    return Set<String>.unmodifiable(result);
  }

  /// Returns `true` only when navigating to [target] is permitted under
  /// [allowedOrigins] (main frame) or [allowedSubframeOrigins] (subframe).
  ///
  /// Main-frame navigations require `https://`, a safe public host, and an
  /// exact origin match in [allowedOrigins].
  /// Subframe navigations are disabled by default ([allowSubframeHttps] = false)
  /// except `about:blank`; when enabled, subframes require `https://`, a safe
  /// public host, and an explicit match in [allowedSubframeOrigins] (never
  /// reusing [allowedOrigins] implicitly). Dangerous schemes are always blocked.
  static bool isAllowedNavigation(
    Uri? target, {
    required bool isMainFrame,
    required Set<String> allowedOrigins,
    bool allowSubframeHttps = false,
    Set<String> allowedSubframeOrigins = const <String>{},
  }) {
    if (target == null) return false;
    final scheme = target.scheme.toLowerCase();

    if (dangerousSchemes.contains(scheme)) {
      return false;
    }

    if (!isMainFrame) {
      if (scheme == 'about' && target.toString().toLowerCase() == 'about:blank') {
        return true;
      }
      if (!allowSubframeHttps || scheme != 'https') {
        return false;
      }
      final subframeOrigin = normalizeOrigin(target);
      if (subframeOrigin == null) return false;
      return allowedSubframeOrigins.contains(subframeOrigin);
    }

    if (scheme != 'https') return false;
    final origin = normalizeOrigin(target);
    if (origin == null) return false;
    return allowedOrigins.contains(origin);
  }
}
