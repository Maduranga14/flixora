import 'dart:convert';

import '../../domain/dynamic_provider_spec_validator.dart';

/// Builds a minimal, Flixora-owned HTML wrapper document that embeds an
/// authorized HTTPS provider URL inside a full-bleed `<iframe>`.
class EmbedIframeWrapperBuilder {
  const EmbedIframeWrapperBuilder._();

  static final Uri wrapperUri = Uri.parse(
    'https://flixora-embed-wrapper.invalid/',
  );

  static const HtmlEscape _attrEscape = HtmlEscape(HtmlEscapeMode.attribute);

  /// Returns the wrapper HTML for [uri], or `null` if [uri] is not a safe
  /// public HTTPS URL.
  static String? buildHtml(Uri? uri) {
    if (uri == null) return null;
    final raw = uri.toString().trim();
    if (!DynamicProviderSpecValidator.isSafeHttpsUrl(raw)) {
      return null;
    }
    final escapedUrl = _attrEscape.convert(raw);
    return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>
html, body {
  margin: 0;
  padding: 0;
  width: 100%;
  height: 100%;
  background: #000;
  overflow: hidden;
}
iframe {
  border: 0;
  width: 100%;
  height: 100%;
  display: block;
}
</style>
</head>
<body>
<iframe src="$escapedUrl" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen></iframe>
</body>
</html>
''';
  }
}
