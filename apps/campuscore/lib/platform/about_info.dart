import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'about/about_models.dart';
import 'about/about_repository.dart';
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

/// Optional support and privacy URLs supplied at build time.
const String campusCoreSupportUrl = String.fromEnvironment(
  'CAMPUSCORE_SUPPORT_URL',
  defaultValue: '',
);
const String campusCorePrivacyUrl = String.fromEnvironment(
  'CAMPUSCORE_PRIVACY_URL',
  defaultValue: '',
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
///
/// The dialog works offline. It shows the build, channel, device, workspace
/// sync state, trial state, update status and support/privacy links, and can
/// copy a plain system summary. The summary has no tokens, email addresses or
/// workspace identifiers; callers pass only display strings.
class CampusCoreAboutDialog extends StatefulWidget {
  const CampusCoreAboutDialog({
    super.key,
    required this.deviceOs,
    required this.workspaceStatus,
    this.channel,
    this.trialState,
    this.updateStatus,
    this.supportUrl,
    this.privacyUrl,
    this.aboutRepository,
    this.linkLauncher,
    this.clipboardWriter,
  });

  final DeviceOs deviceOs;

  /// Localized sync state shown in the shell header; the full workspace
  /// health probe is not wired yet.
  final String workspaceStatus;

  /// Optional build channel override; defaults to [campusCoreChannel].
  final String? channel;

  /// Optional trial state supplied by the shell when available.
  final String? trialState;

  /// Optional update status supplied by the shell when available.
  final String? updateStatus;

  /// Optional support URL; shown as selectable text and in the copy summary.
  final String? supportUrl;

  /// Optional privacy policy URL; shown as selectable text and in the copy summary.
  final String? privacyUrl;

  /// AP-04 real sources. When supplied, live trial, update and health values
  /// replace the placeholder text and the links become clickable.
  final AboutInfoRepository? aboutRepository;
  final ExternalLinkLauncher? linkLauncher;
  final ClipboardWriter? clipboardWriter;

  @override
  State<CampusCoreAboutDialog> createState() => _CampusCoreAboutDialogState();
}

class _CampusCoreAboutDialogState extends State<CampusCoreAboutDialog> {
  bool _copied = false;
  String? _copyError;
  AboutInfo? _live;

  @override
  void initState() {
    super.initState();
    if (widget.aboutRepository != null) {
      unawaited(_loadLive());
    }
  }

  Future<void> _loadLive() async {
    try {
      final info = await widget.aboutRepository!.load();
      if (!mounted) return;
      setState(() => _live = info);
    } catch (_) {
      // Keep the honest placeholder values if the repository itself fails.
    }
  }

  Future<void> _openLink(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return;
    try {
      await (widget.linkLauncher ?? launchExternalUri)(uri);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not open $uri')),
      );
    }
  }

  bool _urdu(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ur';

  String _t(BuildContext context, String en, String ur) =>
      _urdu(context) ? ur : en;

  String _valueOr(String? value, String fallback) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? fallback : trimmed;
  }

  String _channelValue(BuildContext context) => _valueOr(
    widget.channel,
    _valueOr(
      _live?.build.channel ?? campusCoreChannel,
      _t(context, 'Not set', 'مقرر نہیں'),
    ),
  );

  String _deviceLabel(BuildContext context) {
    final os = widget.deviceOs.os;
    if (os == null) return _t(context, 'Not detected', 'شناخت نہیں ہوئی');
    final name = switch (os) {
      SupportedOs.windows => 'Windows',
      SupportedOs.macOS => 'macOS',
      SupportedOs.android => 'Android',
      SupportedOs.iOS => 'iOS',
    };
    final bits = widget.deviceOs.is64Bit ? '64-bit' : '32-bit';
    final version =
        '${widget.deviceOs.version.major}.${widget.deviceOs.version.minor}.${widget.deviceOs.version.patch}';
    return '$name $version · $bits';
  }

  String _summary(BuildContext context) {
    final trial = _valueOr(
      _live?.trialLabel ?? widget.trialState,
      _t(context, 'Not available', 'دستیاب نہیں'),
    );
    final update = _valueOr(
      _live?.update.label ?? widget.updateStatus,
      _t(context, 'Not checked', 'جانچا نہیں گیا'),
    );
    final support = _valueOr(
      _live?.supportUri.toString() ?? widget.supportUrl,
      _valueOr(campusCoreSupportUrl, _t(context, 'Not set', 'مقرر نہیں')),
    );
    final privacy = _valueOr(
      _live?.privacyUri.toString() ?? widget.privacyUrl,
      _valueOr(campusCorePrivacyUrl, _t(context, 'Not set', 'مقرر نہیں')),
    );
    final version = _live?.build.version ?? campusCoreVersion;
    final build = _live?.build.build ?? campusCoreBuild;
    final lines = <String>[
      'CampusCore',
      '${_t(context, 'Version', 'ورژن')}: $version ($build)',
      '${_t(context, 'Channel', 'چینل')}: ${_channelValue(context)}',
      '${_t(context, 'Device', 'ڈیوائس')}: ${_deviceLabel(context)}',
      '${_t(context, 'Workspace sync', 'ورک اسپیس ہم آہنگی')}: ${widget.workspaceStatus}',
      '${_t(context, 'Trial state', 'ٹرائل کی حالت')}: $trial',
      '${_t(context, 'Update status', 'اپ ڈیٹ کی حالت')}: $update',
      if (_live != null)
        '${_t(context, 'Workspace health', 'ورک اسپیس صحت')}: ${_live!.health.label}',
      '${_t(context, 'Support link', 'سپورٹ لنک')}: $support',
      '${_t(context, 'Privacy policy', 'پرائیویسی پالیسی')}: $privacy',
    ];
    return lines.join('\n');
  }

  Future<void> _copySummary() async {
    try {
      final text = _summary(context);
      final writer = widget.clipboardWriter;
      if (writer != null) {
        await writer(text);
      } else {
        await Clipboard.setData(ClipboardData(text: text));
      }
      if (!mounted) return;
      setState(() {
        _copied = true;
        _copyError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _copied = false;
        _copyError = _t(
          context,
          'Could not copy the system summary.',
          'سسٹم خلاصہ کاپی نہیں ہو سکا۔',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final limit = const OsSupportPolicy().check(
      widget.deviceOs,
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
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t(context, 'Close', 'بند کریں')),
          ),
        ],
      );
    }

    final trial = _valueOr(
      _live?.trialLabel ?? widget.trialState,
      _t(context, 'Not available', 'دستیاب نہیں'),
    );
    final update = _valueOr(
      _live?.update.label ?? widget.updateStatus,
      _t(context, 'Not checked', 'جانچا نہیں گیا'),
    );
    final support = _valueOr(
      _live?.supportUri.toString() ?? widget.supportUrl,
      _valueOr(campusCoreSupportUrl, _t(context, 'Not set', 'مقرر نہیں')),
    );
    final privacy = _valueOr(
      _live?.privacyUri.toString() ?? widget.privacyUrl,
      _valueOr(campusCorePrivacyUrl, _t(context, 'Not set', 'مقرر نہیں')),
    );
    final supportSet = support != _t(context, 'Not set', 'مقرر نہیں');
    final privacySet = privacy != _t(context, 'Not set', 'مقرر نہیں');
    final version = _live?.build.version ?? campusCoreVersion;
    final build = _live?.build.build ?? campusCoreBuild;
    final theme = Theme.of(context);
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
              value: '$version (build $build)',
              valueKey: const Key('cc-about-version'),
            ),
            _InfoRow(
              label: _t(context, 'Channel', 'چینل'),
              value: _channelValue(context),
              valueKey: const Key('cc-about-channel'),
            ),
            _InfoRow(
              label: _t(context, 'Device', 'ڈیوائس'),
              value: _deviceLabel(context),
              valueKey: const Key('cc-about-device'),
            ),
            _InfoRow(
              label: _t(context, 'Workspace sync', 'ورک اسپیس ہم آہنگی'),
              value: widget.workspaceStatus,
              valueKey: const Key('cc-about-workspace'),
            ),
            _InfoRow(
              label: _t(context, 'Trial state', 'ٹرائل کی حالت'),
              value: trial,
              valueKey: const Key('cc-about-trial'),
            ),
            _InfoRow(
              label: _t(context, 'Update status', 'اپ ڈیٹ کی حالت'),
              value: update,
              valueKey: const Key('cc-about-update'),
            ),
            if (_live != null)
              _InfoRow(
                label: _t(context, 'Workspace health', 'ورک اسپیس صحت'),
                value: _live!.health.label,
                valueKey: const Key('cc-about-health'),
              ),
            _InfoRow(
              label: _t(context, 'Support link', 'سپورٹ لنک'),
              value: support,
              valueKey: const Key('cc-about-support'),
              selectable: supportSet,
              actionKey: supportSet ? const Key('cc-about-support-link') : null,
              onTap: supportSet ? () => _openLink(support) : null,
            ),
            _InfoRow(
              label: _t(context, 'Privacy policy', 'پرائیویسی پالیسی'),
              value: privacy,
              valueKey: const Key('cc-about-privacy'),
              selectable: privacySet,
              actionKey: privacySet ? const Key('cc-about-privacy-link') : null,
              onTap: privacySet ? () => _openLink(privacy) : null,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                OutlinedButton(
                  key: const Key('cc-about-licences'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => showLicensePage(
                    context: context,
                    applicationName: 'CampusCore',
                    applicationVersion: '$campusCoreVersion+$campusCoreBuild',
                  ),
                  child: Text(
                    _t(context, 'Open-source licences', 'اوپن سورس لائسنس'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('cc-about-copy'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _copySummary,
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  label: Text(
                    _t(context, 'Copy system summary', 'سسٹم خلاصہ کاپی کریں'),
                  ),
                ),
              ],
            ),
            if (_copied)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _t(
                      context,
                      'System summary copied.',
                      'سسٹم خلاصہ کاپی ہو گیا۔',
                    ),
                    key: const Key('cc-about-copied'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            if (_copyError != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _copyError!,
                    key: const Key('cc-about-copy-error'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cc-about-close'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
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
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.valueKey,
    this.selectable = false,
    this.actionKey,
    this.onTap,
  });

  final String label;
  final String value;
  final Key valueKey;
  final bool selectable;
  final Key? actionKey;
  final VoidCallback? onTap;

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
            child: onTap != null
                ? InkWell(
                    key: actionKey,
                    onTap: onTap,
                    child: Text(
                      value,
                      key: valueKey,
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : selectable
                ? SelectableText(
                    value,
                    key: valueKey,
                    style: theme.textTheme.bodyMedium,
                  )
                : Text(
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
