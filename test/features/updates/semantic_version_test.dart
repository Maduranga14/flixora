import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SemanticVersion', () {
    test('parses valid versions with and without v prefix and metadata', () {
      final v1 = SemanticVersion.tryParse('v0.5.1');
      expect(v1, isNotNull);
      expect(v1!.major, 0);
      expect(v1.minor, 5);
      expect(v1.patch, 1);
      expect(v1.isPreRelease, isFalse);
      expect(v1.canonical, '0.5.1');

      final v2 = SemanticVersion.tryParse('1.2.3-beta.1+42');
      expect(v2, isNotNull);
      expect(v2!.isPreRelease, isTrue);
      expect(v2.preRelease, ['beta', '1']);
      expect(v2.buildMetadata, '42');
      expect(v2.canonical, '1.2.3-beta.1');
      expect(v2.toString(), '1.2.3-beta.1+42');
    });

    test('rejects malformed semantic versions', () {
      const invalid = <String>[
        '',
        'v',
        '1.2',
        '1.2.3.4',
        '01.2.3',
        '1.02.3',
        '1.2.03',
        '1.2.3-',
        '1.2.3+',
        '1.2.3-01',
        '-1.0.0',
        'abc',
      ];
      for (final raw in invalid) {
        expect(SemanticVersion.tryParse(raw), isNull, reason: 'raw=$raw');
      }
    });

    test('compares precedence and ignores build metadata', () {
      final v051b1 = SemanticVersion.tryParse('0.5.1+1')!;
      final v051b2 = SemanticVersion.tryParse('0.5.1+2')!;
      final v052 = SemanticVersion.tryParse('v0.5.2')!;
      final v060rc1 = SemanticVersion.tryParse('v0.6.0-rc.1')!;
      final v060rc2 = SemanticVersion.tryParse('v0.6.0-rc.2')!;
      final v060 = SemanticVersion.tryParse('v0.6.0')!;

      expect(v051b2.isNewerThan(v051b1), isFalse);
      expect(v051b1.isNewerThan(v051b2), isFalse);
      expect(v051b1, equals(v051b2));

      expect(v052.isNewerThan(v051b1), isTrue);
      expect(v060rc1.isNewerThan(v052), isTrue);
      expect(v060rc2.isNewerThan(v060rc1), isTrue);
      expect(v060.isNewerThan(v060rc2), isTrue);
    });
  });
}
