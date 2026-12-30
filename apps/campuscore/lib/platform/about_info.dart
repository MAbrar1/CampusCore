import 'dart:ffi';
import 'dart:io';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'os_support.dart';
import 'unsupported_feature_notice.dart';

/// App metadata shown in About. Keep the defaults in step with
/// `apps/campuscore/pubspec.yaml` (`9.0.0+1`); a build can override them with
/// `--dart-define` until a package-info reader is added.
const String campusCoreVersion = String.fromEnvironment(
  'CAMPUSCORE_VERSION',
  defaultValue: '9.0.0',
);
const String campusCoreBuild = String.fromEnvironment(
  'CAMPUSCORE_BUILD',
  defaultValue: '1',
);
const String campusCoreChannel = String.fromEnvironment(
  'CAMPUSCORE_CHANNEL',
  defaultValue: 'Not set',
);

final RegExp _dottedVersion = RegExp(r'\d+(?:\.\d+)+');
final RegExp _singleVersion = RegExp(r'\d+');

/// Builds [DeviceOs] from platform facts. Kept pure so tests can cover the
/// version parsing without running on each target operating system.
DeviceOs deviceOsFromFacts({
  required SupportedOs? os,
  required String rawVersion,
  required bool is64Bit,
}) {
  if (os == null) return const DeviceOs();
  final raw =
      _dottedVersion.firstMatch(rawVersion)?.group(0) ??
      _singleVersion.firstMatch(rawVersion)?.group(0);
  final version = raw == null
      ? const OsVersion(0)
      : (OsVersion.tryParse(raw) ?? const OsVersion(0));
  return DeviceOs(os: os, version: version, is64Bit: is64Bit);
}

/// Reads the current operating system, numeric version and 64-bit ABI.
///
/// This is a basic Dart-only probe. Biometric hardware is not probed yet, so
/// app lock stays limited until a later slice adds the native check. Web and
/// Linux desktop report no supported OS and therefore show the notice.
DeviceOs detectDeviceOs() {
  final os = switch (Platform.operatingSystem) {
    'windows' => SupportedOs.windows,
    'macos' => SupportedOs.macOS,
    'android' => SupportedOs.android,
    'ios' => SupportedOs.iOS,
    _ => null,
  };
  if (os == null) return const DeviceOs();
  return deviceOsFromFacts(
    os: os,
    rawVersion: Platform.operatingSystemVersion,
    is64Bit: Abi.current().toString().contains('64'),
  );
}

/// About and system information dialog (AP-04), with the AP-11 notice when
/// the current device cannot run this feature.
class CampusCoreAboutDialog extends StatelessWidget {
  const CampusCoreAboutDialog({
    super.key,
    required this.deviceOs,
    required this.workspaceStatus,
  });

  final DeviceOs deviceOs;

  /// Localized sync state shown in the shell header; the full workspace
  /// health probe is not wired yet.
  final String workspaceStatus;

  bool _urdu(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ur';

  String _t(BuildContext context, String en, String ur) =>
      _urdu(context) ? ur : en;

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final limit = const OsSupportPolicy().check(
      deviceOs,
      PlatformFeature.about,
    );
    if (limit != null) {
      return AlertDialog(
        key: const Key('cc-about-notice-dialog'),
        title: Text(_t(context, 'About CampusCore', 'CampusCore کے بارے میں')),
        content: SingleChildScrollView(
          child: UnsupportedFeatureNotice(
            title: _t(
              context,
              'About is not available on this device',
              'اس ڈیوائس پر تعارف دستیاب نہیں',
            ),
            message: _limitMessage(limit, urdu),
            alternativeLabel: _t(
              context,
              'Contact your school administrator for help with this device.',
              'اس ڈیوائس کے لیے اپنے اسکول کے ایڈمنسٹریٹر سے رابطہ کریں۔',
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('cc-about-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t(context, 'Close', 'بند کریں')),
          ),
        ],
      );
    }

    return AlertDialog(
      key: const Key('cc-about-dialog'),
      title: Text(_t(context, 'About CampusCore', 'CampusCore کے بارے میں')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow(
              label: _t(context, 'Version', 'ورژن'),
              value: '$campusCoreVersion (build $campusCoreBuild)',
              valueKey: const Key('cc-about-version'),
            ),
            _InfoRow(
              label: _t(context, 'Channel', 'چینل'),
              value: campusCoreChannel,
              valueKey: const Key('cc-about-channel'),
            ),
            _InfoRow(
              label: _t(context, 'Device', 'ڈیوائس'),
              value: _deviceLabel(context),
              valueKey: const Key('cc-about-device'),
            ),
            _InfoRow(
              label: _t(context, 'Workspace sync', 'ورک اسپیس ہم آہنگی'),
              value: workspaceStatus,
              valueKey: const Key('cc-about-workspace'),
            ),
            _InfoRow(
              label: _t(context, 'Trial state', 'ٹرائل کی حالت'),
              value: _t(context, 'Not available', 'دستیاب نہیں'),
              valueKey: const Key('cc-about-trial'),
            ),
            _InfoRow(
              label: _t(context, 'Update status', 'اپ ڈیٹ کی حالت'),
              value: _t(context, 'Not checked', 'جانچا نہیں گیا'),
              valueKey: const Key('cc-about-update'),
            ),
            _InfoRow(
              label: _t(
                context,
                'Support and privacy links',
                'سپورٹ اور پرائیویسی لنکس',
              ),
              value: _t(context, 'Not set', 'مقرر نہیں'),
              valueKey: const Key('cc-about-links'),
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            OutlinedButton(
              key: const Key('cc-about-licences'),
              onPressed: () => showLicensePage(
                context: context,
                applicationName: 'CampusCore',
                applicationVersion: '$campusCoreVersion+$campusCoreBuild',
              ),
              child: Text(
                _t(context, 'Open-source licences', 'اوپن سورس لائسنس'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cc-about-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_t(context, 'Close', 'بند کریں')),
        ),
      ],
    );
  }

  String _limitMessage(FeatureLimit limit, bool urdu) {
    return switch (limit) {
      FeatureLimit.unsupportedOperatingSystem =>
        urdu
            ? 'یہ پلیٹ فارم CampusCore کے لیے سپورٹڈ نہیں ہے۔ Windows، Android، iOS یا macOS کی سپورٹڈ ڈیوائس استعمال کریں۔'
            : 'This platform is not a supported CampusCore client. Use a supported Windows, Android, iOS or macOS device.',
      FeatureLimit.unsupportedArchitecture =>
        urdu
            ? 'CampusCore کے لیے 64-bit ڈیوائس درکار ہے۔ یہ ڈیوائس 32-bit پلیٹ فارم بتاتی ہے۔'
            : 'CampusCore needs a 64-bit device. This device reports a 32-bit platform.',
      FeatureLimit.operatingSystemTooOld =>
        urdu
            ? 'یہ آپریٹنگ سسٹم سپورٹڈ ورژن سے پرانا ہے۔ تعارف اور سسٹم معلومات کے لیے آپریٹنگ سسٹم اپ ڈیٹ کریں۔'
            : 'This operating system is older than the supported version. Update the operating system to use About and system information.',
      FeatureLimit.hardwareMissing =>
        urdu
            ? 'اس ڈیوائس میں اس فیچر کے لیے درکار ہارڈویئر نہیں ہے۔'
            : 'This device does not have the hardware this feature needs.',
    };
  }

  String _deviceLabel(BuildContext context) {
    final os = deviceOs.os;
    if (os == null) return _t(context, 'Not detected', 'شناخت نہیں ہوئی');
    final name = switch (os) {
      SupportedOs.windows => 'Windows',
      SupportedOs.macOS => 'macOS',
      SupportedOs.android => 'Android',
      SupportedOs.iOS => 'iOS',
    };
    final bits = deviceOs.is64Bit ? '64-bit' : '32-bit';
    final version =
        '${deviceOs.version.major}.${deviceOs.version.minor}.${deviceOs.version.patch}';
    return '$name $version · $bits';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: theme.textTheme.labelMedium),
          ),
          const SizedBox(width: CampusCoreSpacing.x3),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
