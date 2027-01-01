import 'dart:io';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import 'dynamic_provider_spec.dart';
import 'playable_source.dart';
import 'safe_json_path.dart';

/// Shared URL, placeholder, and secret-hygiene validator implementing the
/// Phase E1 Security Contract.
class DynamicProviderSpecValidator {
  const DynamicProviderSpecValidator._();

  static const Set<String> allowedPlaceholders = <String>{
    'tmdb_id',
    'imdb_id',
    'media_type',
    'season',
    'episode',
    'query',
    'page',
  };

  static const Set<String> allowedNativeAdapterKeys = <String>{
    'internet_archive',
    'peertube',
  };

  /// Explicit, conservative allowlist of verified authorization policies for
  /// `authorized_playback_endpoints.license_policy`. Missing, empty, unknown,
  /// unverified, pending, restricted, or denied policies are never authorized.
  static const Set<String> verifiedAuthorizationPolicies = <String>{
    'explicit',
    'explicit_verified',
    'authorized',
    'partner_authorized',
    'public_domain_verified',
    'cc_by_verified',
  };

  /// Returns `true` only when [policy] matches an explicitly verified
  /// authorization decision in [verifiedAuthorizationPolicies].
  static bool isAuthorizedLicensePolicy(String? policy) {
    if (policy == null) return false;
    final normalized = policy.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return verifiedAuthorizationPolicies.contains(normalized);
  }

  static const Set<String> _forbiddenKeyTokens = <String>{
    'authorization',
    'cookie',
    'set-cookie',
    'x-api-key',
    'api_key',
    'apikey',
    'secret',
    'token',
    'password',
    'private_key',
    'credential',
    'proxy-authorization',
  };

  static final RegExp _placeholderPattern = RegExp(r'\{([a-zA-Z0-9_]*)\}');
  static final RegExp _anyBracePattern = RegExp(r'[{}]');
  static final RegExp _positiveIntPattern = RegExp(r'^[1-9][0-9]*$');
  static final RegExp _imdbIdPattern = RegExp(r'^tt[0-9]{6,10}$');
  static final RegExp _paramNamePattern = RegExp(r'^[a-zA-Z0-9_-]{1,32}$');

  /// Validates a raw `provider_configs.public_settings` JSON map and parses it
  /// into a [DynamicProviderSpec] on success.
  static Result<DynamicProviderSpec> validatePublicSettings(
    Map<String, dynamic> rawJson,
  ) {
    final secretViolation = _findForbiddenSecretKey(rawJson);
    if (secretViolation != null) {
      return FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message:
              'Public provider configuration cannot contain secret-like key "$secretViolation".',
          code: 'forbidden_secret_key',
        ),
      );
    }

    final specVersion = rawJson['spec_version']?.toString().trim() ?? '';
    if (specVersion != DynamicProviderSpec.currentVersion) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'Unsupported or missing spec_version (expected "1.0").',
          code: 'unsupported_spec_version',
        ),
      );
    }

    final integrationType =
        ProviderIntegrationType.tryParse(rawJson['integration_type']);
    if (integrationType == null) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'Invalid or missing integration_type.',
          code: 'invalid_integration_type',
        ),
      );
    }

    final authMode = ProviderAuthMode.tryParse(rawJson['auth_mode']);
    if (authMode == null) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'Invalid auth_mode (expected "none" or "server_proxy").',
          code: 'invalid_auth_mode',
        ),
      );
    }

    final DynamicProviderSpec spec;
    try {
      spec = DynamicProviderSpec.fromJson(rawJson);
    } catch (_) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'Malformed dynamic provider specification.',
          code: 'invalid_provider_spec',
        ),
      );
    }

    // Validate limits.
    if (spec.limits.timeoutMs < 1000 ||
        spec.limits.timeoutMs > 15000 ||
        spec.limits.maxResponseBytes < 1024 ||
        spec.limits.maxResponseBytes > 1048576 ||
        spec.limits.maxResults < 1 ||
        spec.limits.maxResults > 50 ||
        spec.limits.maxRedirects != 0) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'Provider limits are outside allowed security bounds.',
          code: 'invalid_provider_limits',
        ),
      );
    }

    // Validate optional api_base_url.
    if (spec.apiBaseUrl != null && !isSafeHttpsUrl(spec.apiBaseUrl!)) {
      return const FailureResult<DynamicProviderSpec>(
        ValidationFailure(
          message: 'api_base_url must be a safe public HTTPS URL.',
          code: 'unsafe_api_base_url',
        ),
      );
    }

    // Conditional validation by integration_type.
    switch (spec.integrationType) {
      case ProviderIntegrationType.native:
        if (spec.authMode != ProviderAuthMode.none) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message: 'Native providers must use auth_mode "none".',
              code: 'invalid_native_auth_mode',
            ),
          );
        }
        if (spec.nativeAdapterKey == null ||
            !allowedNativeAdapterKeys.contains(spec.nativeAdapterKey)) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message: 'Native providers require a valid native_adapter_key.',
              code: 'invalid_native_adapter_key',
            ),
          );
        }

      case ProviderIntegrationType.dynamicHttpJson:
        if (spec.request == null || spec.responseMapping == null) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message:
                  'dynamic_http_json requires both request and response_mapping.',
              code: 'missing_http_spec',
            ),
          );
        }
        final reqErr = _validateRequestSpec(spec.request!);
        if (reqErr != null) return FailureResult<DynamicProviderSpec>(reqErr);
        final mapErr = _validateResponseMapping(spec.responseMapping!);
        if (mapErr != null) return FailureResult<DynamicProviderSpec>(mapErr);

      case ProviderIntegrationType.dynamicEmbedTemplate:
        final embed = spec.embedTemplate;
        if (embed == null || !embed.requireAuthorizedEndpoint) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message:
                  'dynamic_embed_template requires embed_template with require_authorized_endpoint=true.',
              code: 'invalid_embed_template_spec',
            ),
          );
        }
        if (embed.defaultSourceType != SourceType.embeddedDeferred) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message:
                  'dynamic_embed_template default_source_type must be embedded_deferred.',
              code: 'invalid_embed_source_type',
            ),
          );
        }
        if (embed.allowedOrigins.length > 5 ||
            embed.allowedOrigins.any((o) => !isExactSafeHttpsOrigin(o))) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message:
                  'allowed_origins must contain <= 5 exact safe HTTPS origins (no paths, queries, or credentials).',
              code: 'unsafe_allowed_origin',
            ),
          );
        }
        if (embed.allowedSubframeOrigins.length > 30 ||
            embed.allowedSubframeOrigins.any(
              (o) => !isExactSafeHttpsOrigin(o),
            )) {
          return const FailureResult<DynamicProviderSpec>(
            ValidationFailure(
              message:
                  'allowed_subframe_origins must contain <= 30 exact safe HTTPS origins (no paths, queries, or credentials).',
              code: 'unsafe_allowed_origin',
            ),
          );
        }
        final adSelErr = _validateAdOverlaySelectors(embed.adOverlaySelectors);
        if (adSelErr != null) {
          return FailureResult<DynamicProviderSpec>(adSelErr);
        }
    }

    return Success<DynamicProviderSpec>(spec);
  }

  static ValidationFailure? _validateRequestSpec(DynamicRequestSpec req) {
    if (!req.pathTemplate.startsWith('/') ||
        req.pathTemplate.startsWith('//') ||
        req.pathTemplate.contains('\\') ||
        req.pathTemplate.contains(RegExp(r'[\s\x00-\x1F\x7F]'))) {
      return const ValidationFailure(
        message: 'request.path_template must be a valid relative path.',
        code: 'invalid_path_template',
      );
    }
    if (!_hasOnlyAllowedPlaceholders(req.pathTemplate)) {
      return const ValidationFailure(
        message: 'request.path_template contains unsupported placeholders.',
        code: 'invalid_placeholder',
      );
    }
    if (req.method == DynamicHttpMethod.get && req.bodyTemplate != null) {
      return const ValidationFailure(
        message: 'GET requests must not specify body_template.',
        code: 'get_with_body_template',
      );
    }
    for (final entry in req.queryTemplate.entries) {
      if (!_hasOnlyAllowedPlaceholders(entry.value)) {
        return const ValidationFailure(
          message: 'request.query_template contains unsupported placeholders.',
          code: 'invalid_placeholder',
        );
      }
    }
    if (req.bodyTemplate != null &&
        !_validateBodyTemplatePlaceholders(req.bodyTemplate!)) {
      return const ValidationFailure(
        message: 'request.body_template contains unsupported placeholders.',
        code: 'invalid_placeholder',
      );
    }
    for (final key in req.headers.keys) {
      final lower = key.toLowerCase().trim();
      if (lower == 'host' || _isForbiddenSecretKey(lower)) {
        return ValidationFailure(
          message: 'Header "$key" is not permitted in public_settings.',
          code: 'forbidden_header',
        );
      }
    }
    if (!_paramNamePattern.hasMatch(req.pagination.paramName)) {
      return const ValidationFailure(
        message: 'Invalid pagination param_name.',
        code: 'invalid_pagination_param',
      );
    }
    if (req.pagination.enabled &&
        req.pagination.mode == DynamicPaginationMode.path &&
        !req.pathTemplate.contains('{page}')) {
      return const ValidationFailure(
        message:
            'Path pagination requires {page} placeholder in request.path_template.',
        code: 'missing_page_placeholder',
      );
    }
    return null;
  }

  static ValidationFailure? _validateResponseMapping(
    DynamicResponseMapping mapping,
  ) {
    if (!SafeJsonPath.isValid(mapping.itemsPath)) {
      return const ValidationFailure(
        message: 'response_mapping.items_path is invalid.',
        code: 'invalid_json_path',
      );
    }
    if (mapping.successCheck != null &&
        !SafeJsonPath.isValid(mapping.successCheck!.path)) {
      return const ValidationFailure(
        message: 'response_mapping.success_check.path is invalid.',
        code: 'invalid_json_path',
      );
    }
    for (final path in mapping.fields.nonEmptyPaths) {
      if (!SafeJsonPath.isValid(path)) {
        return ValidationFailure(
          message: 'Invalid JSON path "$path" in response_mapping.fields.',
          code: 'invalid_json_path',
        );
      }
    }
    final fd = mapping.formatDetection;
    if (fd.strategy == FormatDetectionStrategy.fixed &&
        fd.fixedFormat == null) {
      return const ValidationFailure(
        message: 'fixed format_detection requires fixed_format.',
        code: 'invalid_format_detection',
      );
    }
    if (fd.strategy == FormatDetectionStrategy.fieldMap &&
        (fd.valueMap.isEmpty || fd.valueMap.length > 20)) {
      return const ValidationFailure(
        message:
            'field_map format_detection requires 1..20 entries in value_map.',
        code: 'invalid_format_detection',
      );
    }
    return null;
  }

  static bool _validateBodyTemplatePlaceholders(Object? value) {
    if (value is String) return _hasOnlyAllowedPlaceholders(value);
    if (value is Map) {
      return value.values.every(_validateBodyTemplatePlaceholders);
    }
    if (value is List) {
      return value.every(_validateBodyTemplatePlaceholders);
    }
    return true;
  }

  static bool _hasOnlyAllowedPlaceholders(String input) {
    final matches = _placeholderPattern.allMatches(input).toList();
    final stripped = input.replaceAll(_placeholderPattern, '');
    if (_anyBracePattern.hasMatch(stripped)) {
      return false;
    }
    for (final m in matches) {
      if (!allowedPlaceholders.contains(m.group(1))) {
        return false;
      }
    }
    return true;
  }

  /// Validates that [rawUrl] is a safe HTTPS URL (no userinfo, no spaces,
  /// no backslashes, no private/loopback/link-local/multicast/reserved IP
  /// literals, and no placeholders inside the authority).
  static bool isSafeHttpsUrl(
    String rawUrl, {
    bool allowTemplatePlaceholders = false,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('\\') ||
        trimmed.contains(RegExp(r'[\s\x00-\x1F\x7F]'))) {
      return false;
    }
    if (!trimmed.toLowerCase().startsWith('https://')) {
      return false;
    }

    final rest = trimmed.substring(8);
    final authorityEnd = _firstDelimiterIndex(rest);
    final authority = rest.substring(0, authorityEnd);
    if (authority.isEmpty ||
        authority.contains('@') ||
        authority.contains('%') ||
        authority.contains('{') ||
        authority.contains('}')) {
      return false;
    }

    var candidate = trimmed;
    if (allowTemplatePlaceholders) {
      if (!_hasOnlyAllowedPlaceholders(trimmed)) return false;
      candidate = trimmed
          .replaceAll('{tmdb_id}', '1')
          .replaceAll('{imdb_id}', 'tt0000001')
          .replaceAll('{media_type}', 'movie')
          .replaceAll('{season}', '1')
          .replaceAll('{episode}', '1')
          .replaceAll('{query}', 'test')
          .replaceAll('{page}', '1');
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }

    return !_isDisallowedHost(uri.host);
  }

  /// Validates an exact safe HTTPS origin (`https://host[:port]`) with no
  /// credentials, paths, query strings, fragments, or unsafe IP literals.
  static bool isExactSafeHttpsOrigin(String raw) {
    final trimmed = raw.trim();
    if (!isSafeHttpsUrl(trimmed)) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    return true;
  }

  static int _firstDelimiterIndex(String s) {
    var idx = s.length;
    for (final ch in const <String>['/', '?', '#']) {
      final found = s.indexOf(ch);
      if (found != -1 && found < idx) idx = found;
    }
    return idx;
  }

  static bool _isDisallowedHost(String rawHost) {
    final host = rawHost.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.arpa')) {
      return true;
    }

    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      return _isUnsafeIpAddress(ip);
    }

    // Reject single-integer or octal/hex IPv4 obfuscations.
    if (RegExp(r'^[0-9]+$').hasMatch(host) ||
        RegExp(r'^0x[0-9a-f]+$', caseSensitive: false).hasMatch(host)) {
      return true;
    }

    // Hostnames must contain at least one dot and valid DNS labels.
    if (!host.contains('.') || host.endsWith('.')) return true;
    final labels = host.split('.');
    final labelRegex = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
    return !labels.every(labelRegex.hasMatch);
  }

  static bool _isUnsafeIpAddress(InternetAddress ip) {
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return true;
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 0 || a == 10 || a == 127) return true; // 0/8, 10/8, 127/8
      if (a == 100 && b >= 64 && b <= 127) return true; // 100.64/10 CGNAT
      if (a == 169 && b == 254) return true; // 169.254/16 link-local
      if (a == 172 && b >= 16 && b <= 31) return true; // 172.16/12
      if (a == 192 && b == 168) return true; // 192.168/16
      if (a == 192 && b == 0 && bytes[2] == 0) return true; // 192.0.0/24
      if (a == 192 && b == 0 && bytes[2] == 2) return true; // TEST-NET-1
      if (a == 198 && (b == 18 || b == 19)) return true; // Benchmarking
      if (a == 198 && b == 51 && bytes[2] == 100) return true; // TEST-NET-2
      if (a == 203 && b == 0 && bytes[2] == 113) return true; // TEST-NET-3
      if (a >= 224) return true; // Multicast & Reserved
      return false;
    }

    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      // Unspecified ::, Loopback ::1
      final isAllZeroPrefix = bytes.sublist(0, 15).every((b) => b == 0);
      if (isAllZeroPrefix && (bytes[15] == 0 || bytes[15] == 1)) return true;
      // ULA fc00::/7
      if ((bytes[0] & 0xfe) == 0xfc) return true;
      // Link-local fe80::/10
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
      // Multicast ff00::/8
      if (bytes[0] == 0xff) return true;
      // IPv4-mapped ::ffff:0:0/96
      final isMapped = bytes.sublist(0, 10).every((b) => b == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (isMapped) {
        final v4 = InternetAddress.fromRawAddress(bytes.sublist(12, 16));
        return _isUnsafeIpAddress(v4);
      }
      return false;
    }
    return true;
  }

  /// Sanitizes and substitutes template placeholders into [template].
  /// Returns `null` if any required placeholder in [template] is missing or
  /// fails format validation.
  static String? substitutePlaceholders(
    String template,
    Map<String, String?> values, {
    bool urlEncodeValues = true,
  }) {
    if (!_hasOnlyAllowedPlaceholders(template)) return null;
    var result = template;
    final matches = _placeholderPattern.allMatches(template).toList();
    for (final m in matches) {
      final key = m.group(1)!;
      final raw = values[key]?.trim();
      if (raw == null || raw.isEmpty) return null;

      final validated = _validatePlaceholderValue(key, raw);
      if (validated == null) return null;

      final encoded =
          urlEncodeValues ? Uri.encodeQueryComponent(validated) : validated;
      result = result.replaceAll('{$key}', encoded);
    }
    return result;
  }

  static String? _validatePlaceholderValue(String key, String raw) {
    switch (key) {
      case 'tmdb_id':
      case 'season':
      case 'episode':
      case 'page':
        return _positiveIntPattern.hasMatch(raw) ? raw : null;
      case 'imdb_id':
        return _imdbIdPattern.hasMatch(raw) ? raw : null;
      case 'media_type':
        return (raw == 'movie' || raw == 'tv' || raw == 'anime') ? raw : null;
      case 'query':
        if (raw.length > 120) return null;
        return raw;
      default:
        return null;
    }
  }

  static String? _findForbiddenSecretKey(Object? node) {
    if (node is Map) {
      for (final entry in node.entries) {
        final key = entry.key.toString().toLowerCase().trim();
        if (_isForbiddenSecretKey(key)) return entry.key.toString();
        final nested = _findForbiddenSecretKey(entry.value);
        if (nested != null) return nested;
      }
    } else if (node is List) {
      for (final item in node) {
        final nested = _findForbiddenSecretKey(item);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  static const int maxAdOverlaySelectors = 20;
  static const int maxAdOverlaySelectorLength = 160;
  static const int maxAdOverlaySelectorsTotalLength = 2048;
  static const int maxAdOverlaySelectorSegments = 5;

  static final RegExp _selectorSegmentPattern = RegExp(
    r'^(?:[a-zA-Z][a-zA-Z0-9-]{0,15})?(?:#[a-zA-Z_-][a-zA-Z0-9_-]*|\.[a-zA-Z_-][a-zA-Z0-9_-]*|\[[a-zA-Z][a-zA-Z0-9_-]*(?:[*^$|~]?=(?:"[^"\\<>{};`\x00-\x1F\x7F]+"|'
    r"'[^'\\<>{};`\x00-\x1F\x7F]+'"
    r'))?\])+$',
  );
  static final RegExp _selectorTagPrefixPattern = RegExp(
    r'^([a-zA-Z][a-zA-Z0-9-]*)',
  );
  static final RegExp _disallowedSelectorCharsPattern = RegExp(
    r'[\\\r\n\t\f\v\x00-\x1F\x7F\u00A0\u2000-\u200B\uFEFF]',
  );
  static const Set<String> _protectedSelectorTags = <String>{
    'video',
    'audio',
    'source',
    'track',
    'html',
    'body',
    'head',
  };
  static const List<String> _protectedPlayerTokens = <String>[
    '#player',
    '.player',
    '.video-player',
    '.vjs-',
    '.jw-',
    '.plyr',
    '.plyr__',
    '.plyr-',
    '.shaka-',
    '.controls',
    '.fullscreen',
    '.subtitle',
    '.subtitles',
    '.captions',
    '.seek',
    '.volume',
    '.quality',
  ];
  static const List<String> _protectedAttrTokens = <String>[
    'player',
    'vjs-',
    'jw-',
    'plyr',
    'shaka-',
    'control-bar',
    'fullscreen',
    'subtitle',
    'caption',
  ];

  /// Validates a single CSS selector for `embed_template.ad_overlay_selectors`
  /// using a strict allowlist grammar and player-container safeguards.
  static bool isSafeAdOverlaySelector(String rawSelector) {
    final selector = rawSelector.trim();
    if (selector.isEmpty || selector.length > maxAdOverlaySelectorLength) {
      return false;
    }
    if (_disallowedSelectorCharsPattern.hasMatch(selector)) {
      return false;
    }
    final lower = selector.toLowerCase();
    if (lower.contains('javascript:') ||
        lower.contains('data:') ||
        lower.contains('vbscript:') ||
        lower.contains('expression(') ||
        lower.contains('url(') ||
        lower.contains('/*') ||
        lower.contains('*/') ||
        selector.contains(',') ||
        RegExp(r'\*(?!=)').hasMatch(selector) ||
        selector.contains(':') ||
        selector.contains('<') ||
        selector.contains('>') && !_hasValidCombinatorsOnly(selector)) {
      return false;
    }

    // Split on descendant / child / sibling combinators outside quotes.
    final normalized = selector.replaceAllMapped(
      RegExp(r' *([>+~]) *'),
      (m) => ' ${m.group(1)} ',
    );
    final parts = normalized.split(RegExp(r' +'));
    var segmentCount = 0;
    for (final part in parts) {
      if (part == '>' || part == '+' || part == '~') {
        if (segmentCount == 0) return false;
        continue;
      }
      if (!_selectorSegmentPattern.hasMatch(part)) {
        return false;
      }
      final tagMatch = _selectorTagPrefixPattern.firstMatch(part);
      if (tagMatch != null &&
          _protectedSelectorTags.contains(tagMatch.group(1)!.toLowerCase())) {
        return false;
      }
      segmentCount++;
      if (segmentCount > maxAdOverlaySelectorSegments) {
        return false;
      }
    }
    if (segmentCount == 0) return false;

    for (final token in _protectedPlayerTokens) {
      if (lower == token ||
          lower.endsWith(token) ||
          lower.contains('$token ') ||
          lower.contains('$token.') ||
          lower.contains('$token#') ||
          lower.contains('$token[')) {
        return false;
      }
      if ((token.endsWith('-') || token.endsWith('__')) &&
          lower.contains(token)) {
        return false;
      }
    }

    if (lower.contains('[')) {
      for (final attrToken in _protectedAttrTokens) {
        if (lower.contains(attrToken)) {
          return false;
        }
      }
    }

    return true;
  }

  static bool _hasValidCombinatorsOnly(String selector) {
    // Allow '>' only when used as a CSS child combinator between valid tokens,
    // never as part of HTML-like tags (<...>).
    return !selector.contains('<');
  }

  static ValidationFailure? _validateAdOverlaySelectors(
    List<String> selectors,
  ) {
    if (selectors.length > maxAdOverlaySelectors) {
      return const ValidationFailure(
        message: 'ad_overlay_selectors must contain <= 20 selectors.',
        code: 'too_many_ad_selectors',
      );
    }
    var totalLen = 0;
    for (final sel in selectors) {
      totalLen += sel.length;
      if (totalLen > maxAdOverlaySelectorsTotalLength) {
        return const ValidationFailure(
          message: 'ad_overlay_selectors exceeds maximum total length.',
          code: 'ad_selectors_too_large',
        );
      }
      if (!isSafeAdOverlaySelector(sel)) {
        return const ValidationFailure(
          message:
              'ad_overlay_selectors contains an invalid, unsafe, or overly broad selector.',
          code: 'unsafe_ad_overlay_selector',
        );
      }
    }
    return null;
  }

  static bool _isForbiddenSecretKey(String lowerKey) {
    for (final token in _forbiddenKeyTokens) {
      if (lowerKey == token || lowerKey.contains(token)) {
        return true;
      }
    }
    return false;
  }
}
