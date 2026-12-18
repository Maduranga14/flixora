import 'dart:io';

/// Supported target operating systems for the current release.
enum AppPlatform {
  android,
  windows,
  unsupported,
}

/// Device form-factor abstraction.
///
/// Includes [tv] as a future extension point without coupling Phase 1
/// to Android TV-specific packages or UI implementations.
enum DeviceFormFactor {
  phone,
  tablet,
  desktop,
  tv,
}

/// Platform capability descriptor injected into UI and playback layers.
class PlatformInfo {
  const PlatformInfo({
    required this.platform,
    required this.formFactor,
    required this.supportsFullscreenToggle,
    required this.supportsHardwareAcceleration,
  });

  factory PlatformInfo.detect({double? shortestSideDp}) {
    if (Platform.isWindows) {
      return const PlatformInfo(
        platform: AppPlatform.windows,
        formFactor: DeviceFormFactor.desktop,
        supportsFullscreenToggle: true,
        supportsHardwareAcceleration: true,
      );
    }
    if (Platform.isAndroid) {
      final isTablet = shortestSideDp != null && shortestSideDp >= 600;
      return PlatformInfo(
        platform: AppPlatform.android,
        formFactor: isTablet ? DeviceFormFactor.tablet : DeviceFormFactor.phone,
        supportsFullscreenToggle: true,
        supportsHardwareAcceleration: true,
      );
    }
    return const PlatformInfo(
      platform: AppPlatform.unsupported,
      formFactor: DeviceFormFactor.desktop,
      supportsFullscreenToggle: false,
      supportsHardwareAcceleration: false,
    );
  }

  final AppPlatform platform;
  final DeviceFormFactor formFactor;
  final bool supportsFullscreenToggle;
  final bool supportsHardwareAcceleration;

  bool get isDesktop => formFactor == DeviceFormFactor.desktop;
  bool get isMobile =>
      formFactor == DeviceFormFactor.phone ||
      formFactor == DeviceFormFactor.tablet;
}
