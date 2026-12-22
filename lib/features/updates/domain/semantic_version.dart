/// Strict Semantic Versioning 2.0.0 representation and comparator.
///
/// Build metadata (`+...`) is preserved for display/diagnostics but ignored
/// during version precedence comparisons (`0.5.1+2` is not newer than `0.5.1+1`).
class SemanticVersion implements Comparable<SemanticVersion> {
  const SemanticVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = const <String>[],
    this.buildMetadata,
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;
  final String? buildMetadata;

  bool get isPreRelease => preRelease.isNotEmpty;

  /// Canonical version string without build metadata (e.g. `0.5.1` or `0.5.1-beta.1`).
  String get canonical {
    final base = '$major.$minor.$patch';
    if (preRelease.isEmpty) return base;
    return '$base-${preRelease.join('.')}';
  }

  String get tag => 'v$canonical';

  @override
  String toString() {
    if (buildMetadata == null || buildMetadata!.isEmpty) return canonical;
    return '$canonical+$buildMetadata';
  }

  /// Parses a semantic version string such as `0.5.1`, `v0.5.1`, `0.5.1+1`,
  /// or `1.0.0-rc.1+build.42`. Returns `null` if malformed.
  static SemanticVersion? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final withoutPrefix = (trimmed.startsWith('v') || trimmed.startsWith('V'))
        ? trimmed.substring(1)
        : trimmed;
    if (withoutPrefix.isEmpty) return null;

    String coreAndPre = withoutPrefix;
    String? build;
    final plusIdx = withoutPrefix.indexOf('+');
    if (plusIdx != -1) {
      coreAndPre = withoutPrefix.substring(0, plusIdx);
      build = withoutPrefix.substring(plusIdx + 1);
      if (!_isValidBuildMetadata(build)) return null;
    }

    String core = coreAndPre;
    List<String> pre = const <String>[];
    final dashIdx = coreAndPre.indexOf('-');
    if (dashIdx != -1) {
      core = coreAndPre.substring(0, dashIdx);
      final preRaw = coreAndPre.substring(dashIdx + 1);
      if (preRaw.isEmpty) return null;
      pre = preRaw.split('.');
      for (final id in pre) {
        if (!_isValidPreReleaseId(id)) return null;
      }
    }

    final parts = core.split('.');
    if (parts.length != 3) return null;

    final major = _parseNonNegativeNoLeadingZero(parts[0]);
    final minor = _parseNonNegativeNoLeadingZero(parts[1]);
    final patch = _parseNonNegativeNoLeadingZero(parts[2]);
    if (major == null || minor == null || patch == null) return null;

    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: List<String>.unmodifiable(pre),
      buildMetadata: build,
    );
  }

  static int? _parseNonNegativeNoLeadingZero(String part) {
    if (part.isEmpty || !RegExp(r'^[0-9]+$').hasMatch(part)) return null;
    if (part.length > 1 && part.startsWith('0')) return null;
    return int.tryParse(part);
  }

  static bool _isValidPreReleaseId(String id) {
    if (id.isEmpty || !RegExp(r'^[0-9A-Za-z-]+$').hasMatch(id)) return false;
    if (RegExp(r'^[0-9]+$').hasMatch(id) && id.length > 1 && id.startsWith('0')) {
      return false;
    }
    return true;
  }

  static bool _isValidBuildMetadata(String build) {
    if (build.isEmpty) return false;
    final parts = build.split('.');
    return parts.every(
      (p) => p.isNotEmpty && RegExp(r'^[0-9A-Za-z-]+$').hasMatch(p),
    );
  }

  bool isNewerThan(SemanticVersion other) => compareTo(other) > 0;

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;

    final minLen = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var i = 0; i < minLen; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;

      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  @override
  bool operator ==(Object other) {
    return other is SemanticVersion && compareTo(other) == 0;
  }

  @override
  int get hashCode => Object.hash(
        major,
        minor,
        patch,
        Object.hashAll(preRelease),
      );
}
