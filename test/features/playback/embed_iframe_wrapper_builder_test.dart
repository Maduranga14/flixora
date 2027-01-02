import 'package:flixora/features/playback/presentation/embed/embed_iframe_wrapper_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EmbedIframeWrapperBuilder', () {
    test('builds full-bleed iframe HTML for valid HTTPS URL without no-referrer', () {
      final html = EmbedIframeWrapperBuilder.buildHtml(
        Uri.parse('https://keepfast.st/embed/movie/550'),
      );
      expect(html, isNotNull);
      expect(
        html,
        contains(
          '<iframe src="https://keepfast.st/embed/movie/550" '
          'allow="autoplay; fullscreen; encrypted-media; picture-in-picture" '
          'allowfullscreen></iframe>',
        ),
      );
      expect(html, isNot(contains('referrerpolicy="no-referrer"')));
    });

    test('escapes HTML attribute characters in query parameters safely', () {
      final html = EmbedIframeWrapperBuilder.buildHtml(
        Uri.parse('https://player.example.org/embed?a=1&b="><script>'),
      );
      expect(html, isNotNull);
      expect(html, contains('&amp;'));
      expect(html, isNot(contains('<script>')));
      expect(html, contains('%22%3E%3Cscript%3E'));
    });

    test('rejects null, non-HTTPS, dangerous schemes, and private/reserved IPs', () {
      expect(EmbedIframeWrapperBuilder.buildHtml(null), isNull);
      for (final bad in const <String>[
        'http://player.example.org/embed/550',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'data:text/html,<script>alert(1)</script>',
        'https://127.0.0.1/embed/550',
        'https://localhost/embed/550',
      ]) {
        expect(
          EmbedIframeWrapperBuilder.buildHtml(Uri.tryParse(bad)),
          isNull,
          reason: '$bad must be rejected',
        );
      }
    });
  });
}
