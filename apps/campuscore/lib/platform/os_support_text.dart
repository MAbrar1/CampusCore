import 'package:campuscore_l10n/campuscore_l10n.dart';

import 'os_support.dart';

/// Localized AP-11 notice text for widgets. The English helpers in
/// `os_support.dart` stay pure Dart for parsers and tests; every screen passes
/// `AppLocalizations` so English and Urdu users see the same fallback.
String localizedFeatureLimitMessage(
  AppLocalizations l10n,
  FeatureLimit limit,
) => switch (limit) {
  FeatureLimit.unsupportedOperatingSystem => l10n.osLimitUnsupportedOs,
  FeatureLimit.unsupportedArchitecture => l10n.osLimitUnsupportedArch,
  FeatureLimit.operatingSystemTooOld => l10n.osLimitTooOld,
  FeatureLimit.hardwareMissing => l10n.osLimitHardwareMissing,
};

String localizedFeatureTitle(
  AppLocalizations l10n,
  PlatformFeature feature,
) => switch (feature) {
  PlatformFeature.about => l10n.osAboutTitle,
  PlatformFeature.settingsProfile => l10n.osSettingsProfileTitle,
  PlatformFeature.crashReporting => l10n.osCrashReportingTitle,
  PlatformFeature.deepLinks => l10n.osDeepLinksTitle,
  PlatformFeature.notificationPreferences =>
    l10n.osNotificationPreferencesTitle,
  PlatformFeature.biometricAppLock => l10n.osBiometricAppLockTitle,
};

String localizedFeatureBody(AppLocalizations l10n, PlatformFeature feature) =>
    switch (feature) {
      PlatformFeature.about => l10n.osAboutBody,
      PlatformFeature.settingsProfile => l10n.osSettingsProfileBody,
      PlatformFeature.crashReporting => l10n.osCrashReportingBody,
      PlatformFeature.deepLinks => l10n.osDeepLinksBody,
      PlatformFeature.notificationPreferences =>
        l10n.osNotificationPreferencesBody,
      PlatformFeature.biometricAppLock => l10n.osBiometricAppLockBody,
    };

String localizedFeatureUnavailableMessage(
  AppLocalizations l10n,
  PlatformFeature feature,
  FeatureLimit limit,
) =>
    '${localizedFeatureLimitMessage(l10n, limit)} '
    '${localizedFeatureBody(l10n, feature)}';

/// Detailed limit message used by the About gate dialog.
String localizedAboutNoticeMessage(
  AppLocalizations l10n,
  FeatureLimit limit,
) => switch (limit) {
  FeatureLimit.unsupportedOperatingSystem =>
    l10n.osAboutNoticeUnsupportedOs,
  FeatureLimit.unsupportedArchitecture =>
    l10n.osAboutNoticeUnsupportedArch,
  FeatureLimit.operatingSystemTooOld => l10n.osAboutNoticeTooOld,
  FeatureLimit.hardwareMissing => l10n.osAboutNoticeHardwareMissing,
};

String localizedFeatureAlternative(
  AppLocalizations l10n,
  PlatformFeature feature,
) => switch (feature) {
  PlatformFeature.about => l10n.osAboutAlternative,
  PlatformFeature.settingsProfile => l10n.osSettingsProfileAlternative,
  PlatformFeature.crashReporting => l10n.osCrashReportingAlternative,
  PlatformFeature.deepLinks => l10n.osDeepLinksAlternative,
  PlatformFeature.notificationPreferences =>
    l10n.osNotificationPreferencesAlternative,
  PlatformFeature.biometricAppLock => l10n.osBiometricAppLockAlternative,
};
