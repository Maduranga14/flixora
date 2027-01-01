import 'package:flixora/features/playback/domain/authorized_embed_playback_config.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/presentation/embed/embed_ad_overlay_filter_script_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AuthorizedEmbedPlaybackConfig buildConfig({
    bool blockAdOverlays = false,
    List<String> adOverlaySelectors = const <String>[],
  }) {
    return AuthorizedEmbedPlaybackConfig(
      source: PlayableSource(
        id: 'test_embed',
        providerName: 'Test Embed',
        type: SourceType.embeddedDeferred,
        uri: Uri.parse('https://player.example.org/embed/550'),
        license: const SourceLicenseInfo(
          name: 'explicit',
          isAuthorized: true,
        ),
      ),
      allowedOrigins: const <String>{'https://player.example.org'},
      allowJavaScript: true,
      blockAdOverlays: blockAdOverlays,
      adOverlaySelectors: adOverlaySelectors,
    );
  }

  group('EmbedAdOverlayFilterScriptBuilder', () {
    test('returns null when filtering is disabled and no selectors are provided', () {
      expect(
        EmbedAdOverlayFilterScriptBuilder.buildForConfig(buildConfig()),
        isNull,
      );
      expect(
        EmbedAdOverlayFilterScriptBuilder.build(
          blockAdOverlays: false,
          adOverlaySelectors: const <String>['*', 'video', '<script>'],
        ),
        isNull,
      );
      expect(
        EmbedAdOverlayFilterScriptBuilder.buildForConfig(
          AuthorizedEmbedPlaybackConfig(
            source: PlayableSource(
              id: 'test_embed_no_js',
              providerName: 'Test Embed',
              type: SourceType.embeddedDeferred,
              uri: Uri.parse('https://player.example.org/embed/550'),
              license: const SourceLicenseInfo(
                name: 'explicit',
                isAuthorized: true,
              ),
            ),
            allowedOrigins: const <String>{'https://player.example.org'},
            allowJavaScript: false,
            blockAdOverlays: true,
          ),
        ),
        isNull,
      );
    });

    test('safely JSON-encodes valid selectors and strips unsafe selectors', () {
      final script = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(
          blockAdOverlays: true,
          adOverlaySelectors: const <String>[
            '.ad-overlay',
            'div[data-ad="vpn"]',
            '<script>alert(1)</script>',
            '*',
            'video',
          ],
        ),
      );

      expect(script, isNotNull);
      expect(script, contains('var customSelectors = [".ad-overlay","div[data-ad=\\"vpn\\"]"];'));
      expect(script, contains('var enableHeuristic = true;'));
      expect(script, isNot(contains('<script>')));
      expect(script, isNot(contains('eval(')));
      expect(script, isNot(contains('Function(')));
    });

    test('includes player-protection safeguards, non-destructive hiding, and bounded MutationObserver', () {
      final script = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(
          blockAdOverlays: true,
          adOverlaySelectors: const <String>['.ad-overlay'],
        ),
      )!;

      // No unconditional <style> CSS rule injection
      expect(script, isNot(contains("createElement('style')")));
      expect(script, isNot(contains('flixora-ad-filter-style')));

      // Guarded per-selector querySelectorAll + hideAdElement
      expect(script, contains('root.querySelectorAll(customSelectors[s])'));
      expect(script, contains('hideAdElement(matched[i])'));
      expect(script, contains('} catch (_) {}'));

      // Player protection (video, audio, source, track, canvas, ancestors, controls)
      expect(script, contains("tag === 'VIDEO'"));
      expect(script, contains("tag === 'AUDIO'"));
      expect(script, contains("tag === 'SOURCE'"));
      expect(script, contains("tag === 'TRACK'"));
      expect(script, contains("tag === 'CANVAS'"));
      expect(script, contains("el.closest('video, audio, source, track')"));
      expect(script, contains('PROTECTED_DESCENDANT_SELECTOR'));
      expect(script, contains('PLAYER_CLASS_PATTERN'));
      expect(script, contains('CONTROL_LABEL_PATTERN'));

      // Multi-signal promotional detection: buttons, onclick, role="button", z-index:auto, CTA keywords
      expect(script, contains('hasPromotionalAction(el, style)'));
      expect(script, contains("tag === 'BUTTON' || role === 'button' || el.hasAttribute('onclick')"));
      expect(script, contains("rawZ !== 'auto'"));
      expect(script, contains("'div, section, aside, a, span, button, article'"));
      expect(script, isNot(contains("'iframe'")));
      expect(script, contains('CTA_PATTERN'));

      // Bounded open Shadow DOM support
      expect(script, contains('MAX_SHADOW_ROOTS'));
      expect(script, contains('allNodes[k].shadowRoot'));
      expect(script, contains('__flixoraObserved'));

      // Non-destructive hiding and idempotency
      expect(script, contains("el.style.setProperty('display', 'none', 'important')"));
      expect(script, contains('data-flixora-ad-hidden'));
      expect(script, isNot(contains('.remove()')));

      // Bounded batched MutationObserver for dynamic elements and DOMContentLoaded wait
      expect(script, contains('DOMContentLoaded'));
      expect(script, contains('new MutationObserver'));
      expect(script, contains('requestAnimationFrame'));
      expect(script, contains('MAX_NODES_PER_PASS'));
      expect(script, contains('childList: true, subtree: true'));
      expect(script, contains('scheduleScan();'));
    });

    test('gates diagnostics via enableDiagnostics and logs only safe structural fields', () {
      final diagOn = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(blockAdOverlays: true),
        enableDiagnostics: true,
      )!;
      expect(diagOn, contains('var enableDiag = true;'));
      expect(diagOn, contains('[FLIXORA_AD_DIAG]'));
      expect(diagOn, contains('[FLIXORA_AD_DIAG_SKIP]'));
      expect(diagOn, contains('postLoadDiagScheduled'));
      expect(diagOn, contains('2000'));
      expect(diagOn, contains('observerStarted: observerStarted'));
      expect(diagOn, contains('inspected: inspectedCount'));
      expect(diagOn, contains('hidden: hiddenCount'));
      expect(diagOn, contains('hasPromoText: CTA_PATTERN.test(promoText)'));
      expect(diagOn, isNot(contains('document.cookie')));
      expect(diagOn, isNot(contains('localStorage')));
      expect(diagOn, isNot(contains('sessionStorage')));

      final diagOff = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(blockAdOverlays: true),
        enableDiagnostics: false,
      )!;
      expect(diagOff, contains('var enableDiag = false;'));
    });
  });
}
