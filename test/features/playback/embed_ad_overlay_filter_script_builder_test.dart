import 'package:flixora/features/playback/domain/authorized_embed_playback_config.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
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
      expect(diagOn, contains('inspected: stats.inspected'));
      expect(diagOn, contains('hidden: stats.hidden'));
      expect(diagOn, contains('shadowFound: stats.shadowFound || 0'));
      expect(diagOn, contains('shadowTraversed: stats.shadowTraversed || 0'));
      expect(diagOn, contains('hitCandidateLimit: Boolean(stats.hitCandidateLimit)'));
      expect(diagOn, contains('hitAllNodesLimit: Boolean(stats.hitAllNodesLimit)'));
      expect(diagOn, contains('hitShadowLimit: Boolean(stats.hitShadowLimit)'));
      expect(diagOn, contains('hasVpnText: hasVpn'));
      expect(diagOn, contains('hasDownloadText: hasDl'));
      expect(diagOn, contains('isAboutBlank: isAboutBlank'));
      expect(diagOn, contains('isSrcdoc: isSrcdoc'));
      expect(diagOn, contains('parentAccessible: parentAccessible'));
      expect(diagOn, isNot(contains('attachShadow')));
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

    test('registers debug diagnostic relay before allowedOrigins early-return while keeping wrapper DOM filtering disabled', () {
      final config = AuthorizedEmbedPlaybackConfig(
        source: PlayableSource(
          id: 'keepfast_movie_embed',
          providerName: 'KeepFast',
          type: SourceType.embeddedDeferred,
          uri: Uri.parse('https://keepfast.st/embed/movie/969681'),
          license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
        ),
        allowedOrigins: const <String>{'https://keepfast.st'},
        allowJavaScript: true,
        allowSubframeHttps: true,
        allowedSubframeOrigins: const <String>{
          'https://keepfast.st',
          'https://stellardraftnexus.com',
        },
        blockAdOverlays: true,
        embedMode: EmbedMode.iframeWrapper,
      );

      final diagOn = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        config,
        enableDiagnostics: true,
      )!;
      final listenerIndex = diagOn.indexOf('window.__flixoraDiagListener = true;');
      final originCheckIndex = diagOn.indexOf(
        'if (allowedOrigins.indexOf(currentOrigin) === -1 && !isTrustedAboutBlankChild())',
      );
      final filterActiveIndex = diagOn.indexOf('window.__flixoraAdFilterActive = true;');

      expect(listenerIndex, greaterThan(-1));
      expect(originCheckIndex, greaterThan(listenerIndex));
      expect(filterActiveIndex, greaterThan(originCheckIndex));
      // Synthetic wrapper origin must not be added to allowedOrigins.
      expect(diagOn, isNot(contains('flixora-embed-wrapper.invalid')));
      // Incoming diagnostic messages must validate event.origin against allowedOrigins.
      expect(
        diagOn,
        contains(
          'if (allowedOrigins.length === 0 || allowedOrigins.indexOf(e.origin) === -1) return;',
        ),
      );
      expect(diagOn, contains('https://keepfast.st'));
      expect(diagOn, contains('https://stellardraftnexus.com'));

      final diagOff = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        config,
        enableDiagnostics: false,
      )!;
      expect(diagOff, contains('var enableDiag = false;'));
      expect(
        diagOff,
        contains('if (enableDiag && window.self === window.top && !window.__flixoraDiagListener)'),
      );
    });

    test('ad-container identifier heuristic matches rotating ad classes without matching ordinary or player words', () {
      const positiveCases = <String>[
        'homeAd',
        'horizontalAd',
        'insertad',
        'leaderAdvert',
        'header-ad-wrapper',
        'ad-banner',
        'ad_box',
      ];
      for (final ident in positiveCases) {
        expect(
          EmbedAdOverlayFilterScriptBuilder.matchesAdContainerIdentifier(ident),
          isTrue,
          reason: '$ident should match ad-container heuristic',
        );
      }

      const negativeCases = <String>[
        'header',
        'fade',
        'loading',
        'vds-buffering-indicator',
        'vds-slider-track',
        'play-pause-button',
        'resume',
        'ad-free-badge',
      ];
      for (final ident in negativeCases) {
        expect(
          EmbedAdOverlayFilterScriptBuilder.matchesAdContainerIdentifier(ident),
          isFalse,
          reason: '$ident must not match ad-container heuristic',
        );
      }

      final enabledScript = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(blockAdOverlays: true),
        enableDiagnostics: false,
      )!;
      expect(enabledScript, contains('var enableHeuristic = true;'));
      expect(enabledScript, contains('hasAdContainerIdentifier(el)'));
      // Guard ordering: protected-element & fixed/absolute checks precede identifier check.
      final protectedIdx = enabledScript.indexOf('if (isProtectedPlayerElement(el)) return false;');
      final posIdx = enabledScript.indexOf("if (pos !== 'fixed' && pos !== 'absolute') return false;");
      final identIdx = enabledScript.indexOf('if (hasAdContainerIdentifier(el)) {');
      expect(protectedIdx, greaterThan(-1));
      expect(posIdx, greaterThan(protectedIdx));
      expect(identIdx, greaterThan(posIdx));

      // blockAdOverlays=false with only custom selectors disables heuristic.
      final disabledScript = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        buildConfig(
          blockAdOverlays: false,
          adOverlaySelectors: const <String>['.custom-ad'],
        ),
        enableDiagnostics: false,
      )!;
      expect(disabledScript, contains('var enableHeuristic = false;'));
    });

    test('trusts about:blank child only when accessible parent origin is in allowedOrigins', () {
      const allowed = <String>[
        'https://keepfast.st',
        'https://stellardraftnexus.com',
      ];

      // Positive: about:blank child with accessible allowed parent origins.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:blank',
          isTop: false,
          parentAccessible: true,
          parentOrigin: 'https://keepfast.st',
        ),
        isTrue,
      );
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:blank#frag',
          isTop: false,
          parentAccessible: true,
          parentOrigin: 'https://stellardraftnexus.com',
        ),
        isTrue,
      );

      // Positive: existing allowed-origin frame unchanged.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'https://stellardraftnexus.com',
          currentHref: 'https://stellardraftnexus.com/embed/123',
          isTop: false,
          parentAccessible: false,
        ),
        isTrue,
      );

      // Negative: about:blank child with unapproved parent origin.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:blank',
          isTop: false,
          parentAccessible: true,
          parentOrigin: 'https://evil-ads.example.net',
        ),
        isFalse,
      );

      // Negative: about:blank child whose parent access throws / is inaccessible.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:blank',
          isTop: false,
          parentAccessible: false,
          parentOrigin: 'https://keepfast.st',
        ),
        isFalse,
      );

      // Negative: top-level about:blank document.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:blank',
          isTop: true,
          parentAccessible: false,
        ),
        isFalse,
      );

      // Negative: opaque-origin srcdoc or sandboxed frame.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'about:srcdoc',
          isTop: false,
          parentAccessible: true,
          parentOrigin: 'https://stellardraftnexus.com',
        ),
        isFalse,
      );

      // Negative: ordinary opaque-origin frame without accessible trusted parent.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'null',
          currentHref: 'data:text/html,hi',
          isTop: false,
          parentAccessible: false,
        ),
        isFalse,
      );

      // Negative: ordinary disallowed origin.
      expect(
        EmbedAdOverlayFilterScriptBuilder.isTrustedFrameContext(
          allowedOrigins: allowed,
          currentOrigin: 'https://untrusted.example.com',
          currentHref: 'https://untrusted.example.com/ad',
          isTop: false,
          parentAccessible: false,
        ),
        isFalse,
      );

      final script = EmbedAdOverlayFilterScriptBuilder.buildForConfig(
        AuthorizedEmbedPlaybackConfig(
          source: PlayableSource(
            id: 'keepfast_movie_embed',
            providerName: 'KeepFast',
            type: SourceType.embeddedDeferred,
            uri: Uri.parse('https://keepfast.st/embed/movie/969681'),
            license: const SourceLicenseInfo(name: 'explicit', isAuthorized: true),
          ),
          allowedOrigins: const <String>{'https://keepfast.st'},
          allowJavaScript: true,
          allowSubframeHttps: true,
          allowedSubframeOrigins: const <String>{
            'https://keepfast.st',
            'https://stellardraftnexus.com',
          },
          blockAdOverlays: true,
          embedMode: EmbedMode.iframeWrapper,
        ),
        enableDiagnostics: false,
      )!;
      expect(script, contains('function isTrustedAboutBlankChild()'));
      expect(
        script,
        contains(
          'if (allowedOrigins.indexOf(currentOrigin) === -1 && !isTrustedAboutBlankChild())',
        ),
      );
      expect(script, isNot(contains('"null"')));
      expect(script, isNot(contains('document.domain')));
    });
  });
}
