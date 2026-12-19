import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/source_authorization_policy.dart';
import 'package:flixora/features/playback/domain/source_ranker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const policy = SourceAuthorizationPolicy();

  group('SourceAuthorizationPolicy', () {
    test('authorizes Internet Archive Public Domain and Creative Commons items', () {
      final pd = policy.evaluateInternetArchive(
        licenseUrl: 'https://creativecommons.org/publicdomain/mark/1.0/',
      );
      expect(pd.isAuthorized, isTrue);
      expect(pd.attributionRequired, isFalse);

      final ccBy = policy.evaluateInternetArchive(
        licenseUrl: 'https://creativecommons.org/licenses/by-nc-sa/4.0/',
        creator: 'Blender Foundation',
      );
      expect(ccBy.isAuthorized, isTrue);
      expect(ccBy.name, 'CC BY-NC-SA');
      expect(ccBy.attributionRequired, isTrue);
      expect(ccBy.attributionText, contains('Blender Foundation'));
    });

    test('rejects conflicting rights, spoofed hosts, and missing PeerTube privacy', () {
      final conflicting = policy.evaluateInternetArchive(
        licenseUrl: 'https://creativecommons.org/licenses/by/4.0/',
        rights: 'Copyrighted; All rights reserved',
      );
      expect(conflicting.isAuthorized, isFalse);

      final spoofed = policy.evaluateInternetArchive(
        licenseUrl:
            'https://evil.example/?redirect=creativecommons.org/licenses/by/4.0/',
      );
      expect(spoofed.isAuthorized, isFalse);

      final missingPrivacy = policy.evaluatePeerTube(
        licenseId: 1,
        privacyId: null,
      );
      expect(missingPrivacy.isAuthorized, isFalse);
    });

    test('rejects Internet Archive restricted or unknown-rights items', () {
      final restricted = policy.evaluateInternetArchive(
        licenseUrl: 'https://creativecommons.org/publicdomain/mark/1.0/',
        isAccessRestricted: true,
      );
      expect(restricted.isAuthorized, isFalse);

      final unknown = policy.evaluateInternetArchive(rights: 'All rights reserved');
      expect(unknown.isAuthorized, isFalse);
    });

    test('authorizes public PeerTube CC/CC0 videos and rejects private/unknown', () {
      final cc = policy.evaluatePeerTube(
        licenseId: 1,
        licenseLabel: 'Attribution',
        privacyId: 1,
        channelName: 'Framasoft',
        instanceHost: 'framatube.org',
      );
      expect(cc.isAuthorized, isTrue);
      expect(cc.attributionRequired, isTrue);

      final privateVid = policy.evaluatePeerTube(
        licenseId: 1,
        privacyId: 2,
      );
      expect(privateVid.isAuthorized, isFalse);

      final unknownLic = policy.evaluatePeerTube(
        licenseId: null,
        privacyId: 1,
      );
      expect(unknownLic.isAuthorized, isFalse);
    });
  });

  group('SourceRanker', () {
    test('filters unauthorized/expired sources and ranks best compatible first', () {
      const ranker = SourceRanker(preferredLanguage: 'en');

      final unauthorized = PlayableSource(
        id: 'unauth',
        providerName: 'Test',
        type: SourceType.hls,
        uri: Uri.parse('https://example.com/1.m3u8'),
        license: const SourceLicenseInfo(name: 'Unknown', isAuthorized: false),
        qualityHeight: 1080,
      );

      final expired = PlayableSource(
        id: 'expired',
        providerName: 'Test',
        type: SourceType.directHttp,
        uri: Uri.parse('https://example.com/old.mp4'),
        license: const SourceLicenseInfo(name: 'PD', isAuthorized: true),
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );

      final lowDirect = PlayableSource(
        id: 'low_mp4',
        providerName: 'IA',
        type: SourceType.directHttp,
        uri: Uri.parse('https://archive.org/low.mp4'),
        license: const SourceLicenseInfo(name: 'PD', isAuthorized: true),
        contentKind: SourceContentKind.fullMovie,
        qualityHeight: 360,
        reliabilityScore: 0.7,
      );

      final unknownDirect = PlayableSource(
        id: 'unknown_720',
        providerName: 'IA',
        type: SourceType.directHttp,
        uri: Uri.parse('https://archive.org/unknown.mp4'),
        license: const SourceLicenseInfo(name: 'PD', isAuthorized: true),
        contentKind: SourceContentKind.unknown,
        qualityHeight: 720,
        reliabilityScore: 0.8,
      );

      final highHlsTrailer = PlayableSource(
        id: 'high_hls_trailer',
        providerName: 'PeerTube',
        type: SourceType.hls,
        uri: Uri.parse('https://framatube.org/trailer.m3u8'),
        license: const SourceLicenseInfo(name: 'CC-BY', isAuthorized: true),
        contentKind: SourceContentKind.trailer,
        qualityHeight: 1080,
        language: 'en',
        reliabilityScore: 0.9,
      );

      final ranked = ranker.rank([
        unauthorized,
        expired,
        highHlsTrailer,
        unknownDirect,
        lowDirect,
      ]);
      expect(
        ranked.map((s) => s.id).toList(),
        ['low_mp4', 'unknown_720', 'high_hls_trailer'],
      );
    });
  });
}
