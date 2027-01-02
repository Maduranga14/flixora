import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec_validator.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/safe_json_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SafeJsonPath', () {
    test('extracts nested keys and array indices safely', () {
      final root = <String, dynamic>{
        'status': 200,
        'data': <String, dynamic>{
          'streams': <Map<String, dynamic>>[
            <String, dynamic>{
              'playback': <String, dynamic>{'url': 'https://cdn.example.org/a.m3u8'},
            },
          ],
        },
      };

      expect(SafeJsonPath.extract(root, r'$'), root);
      expect(SafeJsonPath.extractInt(root, 'status'), 200);
      expect(
        SafeJsonPath.extractString(root, 'data.streams[0].playback.url'),
        'https://cdn.example.org/a.m3u8',
      );
      expect(SafeJsonPath.extract(root, 'data.streams[5].playback.url'), isNull);
    });

    test('rejects wildcards, recursive descent, expressions, and excessive depth', () {
      expect(SafeJsonPath.isValid('data..url'), isFalse);
      expect(SafeJsonPath.isValid('data.*.url'), isFalse);
      expect(SafeJsonPath.isValid('data[?(@.ok)].url'), isFalse);
      expect(SafeJsonPath.isValid('a.b.c.d.e.f.g.h.i'), isFalse);
      expect(SafeJsonPath.isValid('a.b.c.d.e.f.g.h'), isTrue);
    });
  });

  group('DynamicProviderSpecValidator', () {
    Map<String, dynamic> validHttpSpec() => <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_http_json',
          'auth_mode': 'none',
          'api_base_url': 'https://api.example-vod.org',
          'request': <String, dynamic>{
            'method': 'GET',
            'path_template': '/v2/sources/{media_type}/{tmdb_id}',
            'query_template': <String, dynamic>{'page': '{page}'},
            'headers': <String, dynamic>{'Accept': 'application/json'},
          },
          'response_mapping': <String, dynamic>{
            'items_path': 'data.streams',
            'fields': <String, dynamic>{
              'url': 'playback.url',
              'format_hint': 'protocol',
            },
            'format_detection': <String, dynamic>{
              'strategy': 'field_map',
              'value_map': <String, dynamic>{'hls': 'hls', 'mp4': 'direct_http'},
            },
          },
        };

    test('accepts valid native, dynamic_http_json, and dynamic_embed_template specs', () {
      final httpRes = DynamicProviderSpecValidator.validatePublicSettings(
        validHttpSpec(),
      );
      expect(httpRes.isSuccess, isTrue);
      expect(httpRes.valueOrNull!.integrationType, ProviderIntegrationType.dynamicHttpJson);

      final proxyHttp = validHttpSpec()..['auth_mode'] = 'server_proxy';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(proxyHttp).isSuccess,
        isTrue,
      );

      final nativeRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'native',
          'auth_mode': 'none',
          'native_adapter_key': 'internet_archive',
        },
      );
      expect(nativeRes.isSuccess, isTrue);

      final embedRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allowed_origins': <String>['https://player.example-partner.org'],
          },
        },
      );
      expect(embedRes.isSuccess, isTrue);
      expect(
        embedRes.valueOrNull!.embedTemplate!.defaultSourceType,
        SourceType.embeddedDeferred,
      );
    });

    test('rejects invalid version, GET with body, forbidden secrets, and unsafe URLs', () {
      final badVersion = validHttpSpec()..['spec_version'] = '2.0';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(badVersion)
            .failureOrNull!
            .code,
        'unsupported_spec_version',
      );

      final getWithBody = validHttpSpec();
      (getWithBody['request'] as Map<String, dynamic>)['body_template'] =
          <String, dynamic>{'id': '{tmdb_id}'};
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(getWithBody)
            .failureOrNull!
            .code,
        'get_with_body_template',
      );

      final withSecret = validHttpSpec();
      ((withSecret['request'] as Map)['headers'] as Map)['Authorization'] =
          'Bearer abc';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(withSecret)
            .failureOrNull!
            .code,
        'forbidden_secret_key',
      );

      final badPlaceholder = validHttpSpec();
      (badPlaceholder['request'] as Map)['path_template'] = '/v2/{evil_param}';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(badPlaceholder)
            .failureOrNull!
            .code,
        'invalid_placeholder',
      );

      final badPath = validHttpSpec();
      (badPath['response_mapping'] as Map)['items_path'] = 'data..streams';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(badPath)
            .failureOrNull!
            .code,
        'invalid_json_path',
      );

      final protocolRelative = validHttpSpec();
      (protocolRelative['request'] as Map)['path_template'] = '//evil.com/x';
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(protocolRelative)
            .failureOrNull!
            .code,
        'invalid_path_template',
      );

      final missingPage = validHttpSpec();
      (missingPage['request'] as Map)['pagination'] = <String, dynamic>{
        'enabled': true,
        'mode': 'path',
        'param_name': 'page',
      };
      expect(
        DynamicProviderSpecValidator.validatePublicSettings(missingPage)
            .failureOrNull!
            .code,
        'missing_page_placeholder',
      );
    });

    test('enforces conservative verified license_policy allowlist', () {
      for (final ok in const <String>[
        'explicit',
        'explicit_verified',
        'authorized',
        'partner_authorized',
        'public_domain_verified',
        'cc_by_verified',
      ]) {
        expect(
          DynamicProviderSpecValidator.isAuthorizedLicensePolicy(ok),
          isTrue,
          reason: '$ok should be authorized',
        );
      }

      for (final bad in <String?>[
        null,
        '',
        '   ',
        'unknown',
        'unverified',
        'pending',
        'restricted',
        'denied',
        'none',
        'public_domain',
        'partner_licensed',
      ]) {
        expect(
          DynamicProviderSpecValidator.isAuthorizedLicensePolicy(bad),
          isFalse,
          reason: '$bad must never be authorized',
        );
      }
    });

    test('rejects unsafe URLs and private/reserved IP literals', () {
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://cdn.example.org/a.m3u8'), isTrue);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('http://cdn.example.org/a.m3u8'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://user:pass@cdn.example.org'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://localhost/api'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://127.0.0.1/api'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://10.0.0.1/api'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://169.254.169.254/latest'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://[::1]/api'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://[fc00::1]/api'), isFalse);
      expect(DynamicProviderSpecValidator.isSafeHttpsUrl('https://[::ffff:127.0.0.1]/api'), isFalse);
      expect(
        DynamicProviderSpecValidator.isSafeHttpsUrl(
          'https://{tmdb_id}.example.org/embed',
          allowTemplatePlaceholders: true,
        ),
        isFalse,
      );
    });

    test('sanitizes placeholder substitution and blocks injection', () {
      expect(
        DynamicProviderSpecValidator.substitutePlaceholders(
          '/v2/{media_type}/{tmdb_id}',
          <String, String?>{'media_type': 'movie', 'tmdb_id': '550'},
        ),
        '/v2/movie/550',
      );
      expect(
        DynamicProviderSpecValidator.substitutePlaceholders(
          '/v2/{media_type}/{tmdb_id}',
          <String, String?>{'media_type': 'movie', 'tmdb_id': '550/../admin'},
        ),
        isNull,
      );
      expect(
        DynamicProviderSpecValidator.substitutePlaceholders(
          '/v2/imdb/{imdb_id}',
          <String, String?>{'imdb_id': 'tt0137523'},
        ),
        '/v2/imdb/tt0137523',
      );
    });

    test('validates exact safe HTTPS origins and rejects paths, queries, credentials, and unsafe IPs', () {
      expect(
        DynamicProviderSpecValidator.isExactSafeHttpsOrigin('https://cdn.example.org'),
        isTrue,
      );
      expect(
        DynamicProviderSpecValidator.isExactSafeHttpsOrigin('https://cdn.example.org:8443'),
        isTrue,
      );

      for (final bad in const <String>[
        'http://cdn.example.org',
        'https://cdn.example.org/',
        'https://cdn.example.org/embed',
        'https://cdn.example.org?a=1',
        'https://cdn.example.org#frag',
        'https://user:pass@cdn.example.org',
        'https://127.0.0.1',
        'https://10.0.0.1',
        'https://169.254.169.254',
        'not-a-url',
      ]) {
        expect(
          DynamicProviderSpecValidator.isExactSafeHttpsOrigin(bad),
          isFalse,
          reason: '$bad must be rejected as exact safe HTTPS origin',
        );

        final res = DynamicProviderSpecValidator.validatePublicSettings(<String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allow_subframe_https': true,
            'allowed_subframe_origins': <String>[bad],
          },
        });
        expect(
          res.isFailure,
          isTrue,
          reason: 'allowed_subframe_origins with $bad must fail validation',
        );
      }
    });

    test('DynamicEmbedTemplateSpec parses and serializes block_popups with false default', () {
      final omitted = DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
      })!;
      expect(omitted.blockPopups, isFalse);
      expect(omitted.toJson().containsKey('block_popups'), isFalse);

      final explicitFalse =
          DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'block_popups': false,
      })!;
      expect(explicitFalse.blockPopups, isFalse);
      expect(explicitFalse.toJson().containsKey('block_popups'), isFalse);

      final explicitTrue =
          DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'allow_javascript': true,
        'block_popups': true,
      })!;
      expect(explicitTrue.blockPopups, isTrue);
      expect(explicitTrue.toJson()['block_popups'], isTrue);

      final specRes =
          DynamicProviderSpecValidator.validatePublicSettings(<String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_embed_template',
        'auth_mode': 'none',
        'api_base_url': 'https://player.example.org',
        'embed_template': explicitTrue.toJson(),
      });
      expect(specRes.isSuccess, isTrue);
      expect(
        specRes.valueOrNull!.embedTemplate!.blockPopups,
        isTrue,
      );
    });

    test('DynamicEmbedTemplateSpec parses and serializes block_ad_overlays and ad_overlay_selectors', () {
      final omitted = DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
      })!;
      expect(omitted.blockAdOverlays, isFalse);
      expect(omitted.adOverlaySelectors, isEmpty);
      expect(omitted.toJson().containsKey('block_ad_overlays'), isFalse);
      expect(omitted.toJson().containsKey('ad_overlay_selectors'), isFalse);

      final explicitFalse =
          DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'block_ad_overlays': false,
      })!;
      expect(explicitFalse.blockAdOverlays, isFalse);
      expect(explicitFalse.toJson().containsKey('block_ad_overlays'), isFalse);

      final explicitTrue =
          DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'block_ad_overlays': true,
        'ad_overlay_selectors': <String>[
          '.ad-overlay',
          '#vpn-banner',
          'div.download-card > a[href*="vpn"]',
        ],
      })!;
      expect(explicitTrue.blockAdOverlays, isTrue);
      expect(explicitTrue.adOverlaySelectors, const <String>[
        '.ad-overlay',
        '#vpn-banner',
        'div.download-card > a[href*="vpn"]',
      ]);
      expect(explicitTrue.toJson()['block_ad_overlays'], isTrue);
      expect(explicitTrue.toJson()['ad_overlay_selectors'], const <String>[
        '.ad-overlay',
        '#vpn-banner',
        'div.download-card > a[href*="vpn"]',
      ]);

      final specRes =
          DynamicProviderSpecValidator.validatePublicSettings(<String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_embed_template',
        'auth_mode': 'none',
        'api_base_url': 'https://player.example.org',
        'embed_template': explicitTrue.toJson(),
      });
      expect(specRes.isSuccess, isTrue);
      expect(specRes.valueOrNull!.embedTemplate!.blockAdOverlays, isTrue);
      expect(
        specRes.valueOrNull!.embedTemplate!.adOverlaySelectors,
        const <String>[
          '.ad-overlay',
          '#vpn-banner',
          'div.download-card > a[href*="vpn"]',
        ],
      );
    });

    test('validates ad_overlay_selectors with restricted grammar and rejects unsafe/broad selectors', () {
      for (final ok in const <String>[
        '.ad-overlay',
        '#vpn-banner',
        'div.download-card > a[href*="vpn"]',
        'aside[data-ad="1"]',
      ]) {
        expect(
          DynamicProviderSpecValidator.isSafeAdOverlaySelector(ok),
          isTrue,
          reason: '$ok should be accepted',
        );
      }

      for (final bad in <String>[
        '',
        '   ',
        '*',
        'div',
        'a',
        'iframe',
        'video',
        'video.ad',
        'body.overlay',
        'html',
        '#player',
        '.player',
        '.vjs-control-bar',
        '.plyr__controls',
        '<script>alert(1)</script>',
        'div[onclick="javascript:alert(1)"]',
        '.ad{display:none}',
        '.ad;alert(1)',
        '.ad, .other',
        'div:has(video)',
        'div[style*="url(https://evil.example)"]',
        r'\76ideo.ad',
        r'.ad\20overlay',
        'div.a\t.b',
        'div.a\n.b',
        'div.a\u00A0.b',
        'div.a > div.b > div.c > div.d > div.e > div.f',
        '[id="player"]',
        '[class*="vjs-"]',
        'a[href^="data:text/html"]',
        '.${'a' * 165}',
      ]) {
        expect(
          DynamicProviderSpecValidator.isSafeAdOverlaySelector(bad),
          isFalse,
          reason: '$bad must be rejected',
        );

        final res = DynamicProviderSpecValidator.validatePublicSettings(
          <String, dynamic>{
            'spec_version': '1.0',
            'integration_type': 'dynamic_embed_template',
            'auth_mode': 'none',
            'api_base_url': 'https://player.example.org',
            'embed_template': <String, dynamic>{
              'require_authorized_endpoint': true,
              'default_source_type': 'embedded_deferred',
              'ad_overlay_selectors': <String>[bad],
            },
          },
        );
        expect(
          res.isFailure,
          isTrue,
          reason: 'ad_overlay_selectors containing $bad must fail validation',
        );
      }

      // Reject > 20 selectors
      final tooMany = List<String>.generate(21, (i) => '.ad-item-$i');
      final tooManyRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'ad_overlay_selectors': tooMany,
          },
        },
      );
      expect(tooManyRes.isFailure, isTrue);
      expect(tooManyRes.failureOrNull!.code, 'too_many_ad_selectors');
    });

    test('allows up to 30 exact safe HTTPS origins in allowed_subframe_origins and rejects 31', () {
      final okOrigins = List<String>.generate(
        30,
        (i) => 'https://sub$i.example.org',
      );
      final okRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allow_subframe_https': true,
            'allowed_subframe_origins': okOrigins,
          },
        },
      );
      expect(okRes.isSuccess, isTrue);
      expect(okRes.valueOrNull!.embedTemplate!.allowedSubframeOrigins.length, 30);

      final tooManyOrigins = List<String>.generate(
        31,
        (i) => 'https://sub$i.example.org',
      );
      final badRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allow_subframe_https': true,
            'allowed_subframe_origins': tooManyOrigins,
          },
        },
      );
      expect(badRes.isFailure, isTrue);
      expect(badRes.failureOrNull!.code, 'unsafe_allowed_origin');
    });

    test('DynamicEmbedTemplateSpec parses and serializes embed_mode with direct_navigation default and rejects invalid values', () {
      final omitted = DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
      })!;
      expect(omitted.embedMode, EmbedMode.directNavigation);
      expect(omitted.toJson().containsKey('embed_mode'), isFalse);

      final explicitDirect = DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'embed_mode': 'direct_navigation',
      })!;
      expect(explicitDirect.embedMode, EmbedMode.directNavigation);
      expect(explicitDirect.toJson().containsKey('embed_mode'), isFalse);

      final iframeMode = DynamicEmbedTemplateSpec.tryFromJson(<String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        'embed_mode': 'iframe_wrapper',
      })!;
      expect(iframeMode.embedMode, EmbedMode.iframeWrapper);
      expect(iframeMode.toJson()['embed_mode'], 'iframe_wrapper');

      final invalidRes = DynamicProviderSpecValidator.validatePublicSettings(
        <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'embed_mode': 'popup_window',
          },
        },
      );
      expect(invalidRes.isFailure, isTrue);
    });
  });
}
