import 'package:package_info_plus/package_info_plus.dart';

import 'semantic_version.dart';

/// Abstraction for reading the currently installed application version.
abstract interface class AppVersionReader {
  Future<SemanticVersion> readInstalledVersion();
}

/// Reads the installed semantic version from platform metadata via
/// `package_info_plus` (Android `versionName` / Windows `VS_VERSION_INFO`).
class PackageInfoAppVersionReader implements AppVersionReader {
  const PackageInfoAppVersionReader();

  @override
  Future<SemanticVersion> readInstalledVersion() async {
    final info = await PackageInfo.fromPlatform();
    final parsed = SemanticVersion.tryParse(info.version);
    if (parsed == null) {
      throw StateError(
        'Installed application version "${info.version}" is not valid SemVer.',
      );
    }
    return parsed;
  }
}
