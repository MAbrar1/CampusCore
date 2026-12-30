/// Supported operating-system policy and capability gate for FAM-25 (AP-11).
///
/// The floors in [OsSupportPolicy.minimumVersions] mirror
/// `docs/engineering/SUPPORTED_OS.md` and the pinned Flutter 3.50 toolchain:
/// Windows 10/11 x64 comes from the product spec; Android API 24 (7.0),
/// iOS 15.0 and macOS 12.0 come from the Flutter 3.50 templates. They are
/// toolchain floors, not a product-approved commitment.
///
/// This file is pure Dart. Callers pass device facts explicitly until a later
/// FAM-25 slice adds the runtime detector and shell wiring.
library;

/// Operating systems that CampusCore client apps can support.
enum SupportedOs { windows, macOS, android, iOS }

/// A numeric operating-system version with up to three parts.
class OsVersion implements Comparable<OsVersion> {
  const OsVersion(this.major, [this.minor = 0, this.patch = 0])
    : assert(major >= 0 && minor >= 0 && patch >= 0);

  final int major;
  final int minor;
  final int patch;

  static final RegExp _pattern = RegExp(
    r'^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?$',
  );

  /// Parses versions such as `10.0.19045`, `15.0`, `v12` or `7`.
  ///
  /// Returns null for labels, extra parts or other non-numeric text. The
  /// platform detector must extract a numeric version before calling the gate.
  static OsVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    return OsVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2) ?? '0'),
      int.parse(match.group(3) ?? '0'),
    );
  }

  @override
  int compareTo(OsVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool isBelow(OsVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OsVersion &&
          other.major == major &&
          other.minor == minor &&
          other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);
}

/// Facts about the current device that the capability gate needs.
///
/// [os] is null when the platform is not a supported CampusCore client (for
/// example web, Linux desktop or an unknown platform). [version] is the
/// operating-system version, not the app version.
class DeviceOs {
  const DeviceOs({
    this.os,
    this.version = const OsVersion(0),
    this.is64Bit = true,
    this.hasBiometricHardware = false,
  });

  final SupportedOs? os;
  final OsVersion version;
  final bool is64Bit;
  final bool hasBiometricHardware;
}

/// FAM-25 features that the runtime gate can check.
///
/// Packaging, uninstall and store listing are release controls, not runtime
/// feature gates. Performance budgets are measured on target hardware.
enum PlatformFeature {
  about,
  settingsProfile,
  crashReporting,
  deepLinks,
  notificationPreferences,
  biometricAppLock,
}

/// Why a feature is not available on this device.
enum FeatureLimit {
  unsupportedOperatingSystem,
  unsupportedArchitecture,
  operatingSystemTooOld,
  hardwareMissing,
}

/// Minimum operating systems and the capability gate rules.
class OsSupportPolicy {
  const OsSupportPolicy();

  /// Windows 10 and Windows 11 x64. Windows 11 reports version 10.0.x.
  static const OsVersion windowsFloor = OsVersion(10, 0);

  /// Flutter 3.50 macOS template deployment target.
  static const OsVersion macOsFloor = OsVersion(12, 0);

  /// Flutter 3.50 default Android `minSdkVersion` 24 (Android 7.0).
  static const OsVersion androidFloor = OsVersion(7, 0);

  /// Flutter 3.50 iOS template deployment target.
  static const OsVersion iosFloor = OsVersion(15, 0);

  static const Map<SupportedOs, OsVersion> minimumVersions =
      <SupportedOs, OsVersion>{
        SupportedOs.windows: windowsFloor,
        SupportedOs.macOS: macOsFloor,
        SupportedOs.android: androidFloor,
        SupportedOs.iOS: iosFloor,
      };

  /// Returns null when [feature] is available on [device], or the first limit
  /// that refuses it:
  /// 1. unknown or unsupported platform,
  /// 2. 32-bit architecture,
  /// 3. version below the platform floor,
  /// 4. biometric feature without biometric hardware.
  FeatureLimit? check(DeviceOs device, PlatformFeature feature) {
    final os = device.os;
    final floor = os == null ? null : minimumVersions[os];
    if (floor == null) return FeatureLimit.unsupportedOperatingSystem;
    if (!device.is64Bit) return FeatureLimit.unsupportedArchitecture;
    if (device.version.isBelow(floor)) {
      return FeatureLimit.operatingSystemTooOld;
    }
    if (feature == PlatformFeature.biometricAppLock &&
        !device.hasBiometricHardware) {
      return FeatureLimit.hardwareMissing;
    }
    return null;
  }
}
