import 'playable_source.dart';

/// Evaluates whether content from external providers meets Flixora's
/// legitimate, authorized-content policy.
///
/// Presence or public visibility on a provider never implies authorization;
/// unknown, conflicting, or restricted rights are rejected.
class SourceAuthorizationPolicy {
  const SourceAuthorizationPolicy();

  static const Set<int> _authorizedPeerTubeLicenseIds = <int>{
    1, // Attribution (CC BY)
    2, // Attribution - Share Alike (CC BY-SA)
    3, // Attribution - No Derivatives (CC BY-ND)
    4, // Attribution - Non Commercial (CC BY-NC)
    5, // Attribution - Non Commercial - Share Alike (CC BY-NC-SA)
    6, // Attribution - Non Commercial - No Derivatives (CC BY-NC-ND)
    7, // Public Domain Dedication (CC0)
  };

  static const List<String> _conflictingRightsMarkers = <String>[
    'all rights reserved',
    'copyrighted',
    'do not distribute',
    'not for redistribution',
    'unauthorized',
    'restricted',
  ];

  /// Evaluates Internet Archive item metadata (`licenseurl`, `rights`,
  /// `access-restricted-item`).
  SourceLicenseInfo evaluateInternetArchive({
    String? licenseUrl,
    String? rights,
    bool isAccessRestricted = false,
    String? creator,
  }) {
    if (isAccessRestricted) {
      return const SourceLicenseInfo(
        name: 'Access Restricted',
        isAuthorized: false,
      );
    }

    final rightsLower = (rights ?? '').toLowerCase();
    for (final marker in _conflictingRightsMarkers) {
      if (rightsLower.contains(marker)) {
        return SourceLicenseInfo(
          name: (rights != null && rights.isNotEmpty)
              ? rights
              : 'Restricted Rights',
          url: licenseUrl,
          isAuthorized: false,
        );
      }
    }

    final parsedUri =
        licenseUrl != null ? Uri.tryParse(licenseUrl.trim()) : null;
    final host = parsedUri?.host.toLowerCase() ?? '';
    final path = parsedUri?.path.toLowerCase() ?? '';
    final isCcHost =
        host == 'creativecommons.org' || host == 'www.creativecommons.org';

    if ((isCcHost && path.startsWith('/publicdomain/')) ||
        rightsLower.contains('public domain') ||
        rightsLower.contains('publicdomain')) {
      return SourceLicenseInfo(
        name: path.contains('/zero/') ? 'CC0 Public Domain' : 'Public Domain',
        url: licenseUrl,
        isAuthorized: true,
        attributionRequired: false,
      );
    }

    if (isCcHost && path.startsWith('/licenses/')) {
      final ccName = _parseCcLicenseName(path);
      return SourceLicenseInfo(
        name: ccName,
        url: licenseUrl,
        isAuthorized: true,
        attributionRequired: true,
        attributionText: creator != null && creator.isNotEmpty
            ? 'Creator: $creator (via Internet Archive)'
            : 'Licensed under $ccName via Internet Archive',
      );
    }

    return SourceLicenseInfo(
      name: (rights != null && rights.isNotEmpty) ? rights : 'Unknown Rights',
      url: licenseUrl,
      isAuthorized: false,
    );
  }

  /// Evaluates PeerTube video license and privacy status.
  ///
  /// Requires both explicit public visibility (`privacyId == 1`) and
  /// an explicitly allowlisted open license ID.
  SourceLicenseInfo evaluatePeerTube({
    int? licenseId,
    String? licenseLabel,
    int? privacyId,
    String? channelName,
    String? instanceHost,
  }) {
    if (privacyId != 1) {
      return const SourceLicenseInfo(
        name: 'Non-Public or Unknown Privacy',
        isAuthorized: false,
      );
    }

    if (licenseId != null && _authorizedPeerTubeLicenseIds.contains(licenseId)) {
      final isPublicDomain = licenseId == 7;
      return SourceLicenseInfo(
        name: licenseLabel ??
            (isPublicDomain ? 'Public Domain' : 'Creative Commons'),
        isAuthorized: true,
        attributionRequired: !isPublicDomain,
        attributionText: channelName != null && instanceHost != null
            ? '$channelName ($instanceHost)'
            : channelName,
      );
    }

    return SourceLicenseInfo(
      name: licenseLabel ?? 'Unknown License',
      isAuthorized: false,
    );
  }

  String _parseCcLicenseName(String path) {
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length >= 2 && segments[0] == 'licenses') {
      return 'CC ${segments[1].toUpperCase()}';
    }
    return 'Creative Commons';
  }
}
