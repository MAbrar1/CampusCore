import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/crash_report_panel.dart';
import '../../platform/os_support.dart';
import '../../platform/settings_profile.dart';
import '../../platform/settings_profile_panel.dart';
import 'branding_contrast.dart';
import 'branding_models.dart';
import 'branding_repository.dart';

/// Tenant branding studio (BRD-01).
///
/// Edits the school's Latin and Urdu names, logo reference, primary colour and
/// receipt/ID footers. The contrast note previews the same WCAG gate the server
/// runs; a low-contrast colour is refused with the ratio shown. Publishing
/// appends a version and rollback reactivates an earlier one.
///
/// Only the preview card uses the tenant colour. Platform chrome keeps the
/// CampusCore theme passed to the app.
class BrandingScreen extends StatefulWidget {
  const BrandingScreen({
    super.key,
    required this.repository,
    this.actorId = '',
    this.deviceOs,
  });

  final BrandingRepository repository;
  final String actorId;

  /// Device facts for the AP-11 gates on the settings-profile and crash-report
  /// panels. Null keeps direct widget use ungated.
  final DeviceOs? deviceOs;

  @override
  State<BrandingScreen> createState() => _BrandingScreenState();
}

class _BrandingScreenState extends State<BrandingScreen> {
  final TextEditingController _nameLatin = TextEditingController();
  final TextEditingController _nameUrdu = TextEditingController();
  final TextEditingController _logoUrl = TextEditingController();
  final TextEditingController _primaryColor = TextEditingController();
  final TextEditingController _receiptFooter = TextEditingController();
  final TextEditingController _idFooter = TextEditingController();

  List<BrandVersion> _versions = const <BrandVersion>[];
  BrandContrastReport? _report;
  String? _error;
  String? _notice;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameLatin.dispose();
    _nameUrdu.dispose();
    _logoUrl.dispose();
    _primaryColor.dispose();
    _receiptFooter.dispose();
    _idFooter.dispose();
    super.dispose();
  }

  void _applyVersion(BrandVersion? version) {
    if (version == null) return;
    _nameLatin.text = version.nameLatin;
    _nameUrdu.text = version.nameUrdu;
    _logoUrl.text = version.logoUrl;
    _primaryColor.text = version.primaryColor;
    _receiptFooter.text = version.receiptFooter;
    _idFooter.text = version.idFooter;
    _refreshContrast();
  }

  void _refreshContrast() {
    final raw = _primaryColor.text.trim();
    if (raw.isEmpty) {
      _report = null;
      return;
    }
    try {
      _report = evaluateBrandContrast(raw);
    } on FormatException {
      _report = null;
    }
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final active = await widget.repository.activeBrand();
      final versions = await widget.repository.listVersions();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _versions = versions;
        _applyVersion(active);
      });
    } on BrandingRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Branding did not load. Check the connection and try again.';
      });
    }
  }

  BrandDraft _draft() => BrandDraft(
    nameLatin: _nameLatin.text.trim(),
    nameUrdu: _nameUrdu.text.trim(),
    logoUrl: _logoUrl.text.trim(),
    primaryColor: _primaryColor.text.trim(),
    receiptFooter: _receiptFooter.text.trim(),
    idFooter: _idFooter.text.trim(),
  );

  Future<void> _publish() async {
    final draft = _draft();
    String? validation;
    if (draft.nameLatin.isEmpty) {
      validation = 'Latin school name is required.';
    } else if (draft.nameUrdu.isEmpty) {
      validation = 'Urdu school name is required.';
    } else if (draft.logoUrl.isEmpty) {
      validation = 'Logo URL or object key is required.';
    } else if (draft.primaryColor.isEmpty) {
      validation = 'Brand colour is required.';
    }
    if (validation != null) {
      setState(() {
        _error = validation;
        _notice = null;
      });
      return;
    }
    BrandContrastReport report;
    try {
      report = evaluateBrandContrast(draft.primaryColor);
    } on FormatException catch (error) {
      setState(() {
        _error = error.message;
        _notice = null;
      });
      return;
    }
    if (!report.passed) {
      setState(() {
        _report = report;
        _error = report.noteFor(normalizeHexColor(draft.primaryColor));
        _notice = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _report = report;
    });
    try {
      final published = await widget.repository.publish(
        draft,
        actor: widget.actorId,
      );
      final versions = await widget.repository.listVersions();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _versions = versions;
        _applyVersion(published);
        _notice = 'Published version ${published.version}.';
      });
    } on BrandingRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
        if (error.contrast != null) _report = error.contrast;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'The brand did not publish. Check the connection and try again.';
      });
    }
  }

  Future<void> _rollback(int version) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final rolledBack = await widget.repository.rollback(version);
      final versions = await widget.repository.listVersions();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _versions = versions;
        _applyVersion(rolledBack);
        _notice = 'Rolled back to version ${rolledBack.version}.';
      });
    } on BrandingRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The rollback did not complete. Try again.';
      });
    }
  }

  String? get _contrastNote {
    final raw = _primaryColor.text.trim();
    if (raw.isEmpty) return 'Enter a brand colour to check contrast.';
    try {
      final normalized = normalizeHexColor(raw);
      final report = _report;
      if (report == null || report.checks.isEmpty) {
        return 'Enter a brand colour to check contrast.';
      }
      return report.noteFor(normalized);
    } on FormatException catch (error) {
      return error.message;
    }
  }

  Color _previewColor(ThemeData theme) {
    final raw = _primaryColor.text.trim();
    try {
      final report = evaluateBrandContrast(raw);
      if (report.passed) return colorFromHex(raw);
    } catch (_) {
      // Fall through to platform guardrail when the draft is incomplete.
    }
    return theme.colorScheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = _contrastNote;
    final report = _report;
    final contrastOk = report?.passed ?? false;
    final previewColor = _previewColor(theme);
    final previewName = _nameLatin.text.trim().isEmpty
        ? 'Your school name'
        : _nameLatin.text.trim();
    final previewUrdu = _nameUrdu.text.trim();

    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        const CampusCorePageHeader(
          title: 'Branding studio',
          subtitle:
              'Versioned school identity with a contrast gate before publish.',
        ),
        if (_error != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Text(
                _error!,
                key: const Key('brand-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          ),
          const SizedBox(height: CampusCoreSpacing.x3),
        ],
        if (_notice != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Text(
                _notice!,
                key: const Key('brand-notice'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          const SizedBox(height: CampusCoreSpacing.x3),
        ],
        Card(
          key: const Key('brand-identity-card'),
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('School identity', style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('brand-name-latin'),
                  controller: _nameLatin,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'School name (Latin)',
                    prefixIcon: Icon(Icons.school_outlined),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('brand-name-urdu'),
                  controller: _nameUrdu,
                  onChanged: (_) => setState(() {}),
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(
                    labelText: 'School name (Urdu)',
                    prefixIcon: Icon(Icons.translate),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('brand-logo'),
                  controller: _logoUrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Logo URL or object key',
                    prefixIcon: Icon(Icons.image_outlined),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('brand-primary-color'),
                        controller: _primaryColor,
                        onChanged: (_) => setState(_refreshContrast),
                        decoration: const InputDecoration(
                          labelText: 'Brand colour (#RRGGBB)',
                          hintText: '#0B6B58',
                          prefixIcon: Icon(Icons.palette_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(width: CampusCoreSpacing.x3),
                    Container(
                      key: const Key('brand-primary-swatch'),
                      width: CampusCoreSpacing.x10,
                      height: CampusCoreSpacing.x10,
                      decoration: BoxDecoration(
                        color: previewColor,
                        borderRadius: BorderRadius.circular(
                          CampusCoreRadius.medium,
                        ),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                Text(
                  note ?? 'Enter a brand colour to check contrast.',
                  key: const Key('brand-contrast-note'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: contrastOk
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('brand-receipt-footer'),
                  controller: _receiptFooter,
                  decoration: const InputDecoration(
                    labelText: 'Receipt footer (optional)',
                    prefixIcon: Icon(Icons.receipt_long_outlined),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('brand-id-footer'),
                  controller: _idFooter,
                  decoration: const InputDecoration(
                    labelText: 'ID card footer (optional)',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    key: const Key('brand-publish'),
                    onPressed: _busy ? null : _publish,
                    icon: const Icon(Icons.publish, size: 18),
                    label: const Text('Save and publish'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x4),
        Text('Live preview', style: theme.textTheme.titleMedium),
        const SizedBox(height: CampusCoreSpacing.x2),
        Card(
          key: const Key('brand-live-preview'),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(CampusCoreSpacing.x5),
            color: previewColor,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.account_balance,
                      color: theme.colorScheme.onPrimary,
                    ),
                    const SizedBox(width: CampusCoreSpacing.x2),
                    Expanded(
                      child: Text(
                        previewName,
                        key: const Key('brand-preview-school-name'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (previewUrdu.isNotEmpty) ...[
                  const SizedBox(height: CampusCoreSpacing.x2),
                  Text(
                    previewUrdu,
                    key: const Key('brand-preview-school-name-urdu'),
                    textDirection: TextDirection.rtl,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onPrimary,
                      fontFamily: CampusCoreTypography.urdu,
                      fontFamilyFallback: CampusCoreTypography.urduFallbacks,
                      height: CampusCoreTypography.urduLineHeight,
                    ),
                  ),
                ],
                const SizedBox(height: CampusCoreSpacing.x3),
                Text(
                  _logoUrl.text.trim().isEmpty
                      ? 'Logo not set'
                      : _logoUrl.text.trim(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
                if (_receiptFooter.text.trim().isNotEmpty) ...[
                  const SizedBox(height: CampusCoreSpacing.x2),
                  Text(
                    _receiptFooter.text.trim(),
                    key: const Key('brand-preview-receipt-footer'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Text(
          'Platform navigation and console chrome stay CampusCore.',
          key: const Key('brand-platform-chrome-note'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: CampusCoreSpacing.x4),
        Text('Versions', style: theme.textTheme.titleMedium),
        const SizedBox(height: CampusCoreSpacing.x2),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x2),
            child: _versions.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                    child: Text(
                      'No versions published yet.',
                      key: const Key('brand-versions-empty'),
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                : Column(
                    children: [
                      for (final version in _versions)
                        ListTile(
                          key: Key('brand-version-${version.version}'),
                          title: Text('Version ${version.version}'),
                          subtitle: Text(
                            version.active
                                ? 'Active · ${version.nameLatin}'
                                : '${version.nameLatin} · ${version.primaryColor}',
                          ),
                          trailing: version.active
                              ? Text(
                                  'Active',
                                  key: const Key('brand-active-version'),
                                  style: theme.textTheme.labelMedium,
                                )
                              : TextButton(
                                  key: Key('brand-rollback-${version.version}'),
                                  onPressed: _busy
                                      ? null
                                      : () => _rollback(version.version),
                                  child: const Text('Roll back'),
                                ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x4),
        SettingsProfilePanel(
          key: const Key('settings-profile-panel'),
          deviceOs: widget.deviceOs,
          initialProfile: SettingsProfile(
            preferences: <String, String>{
              'locale':
                  Localizations.maybeLocaleOf(context)?.languageCode == 'ur'
                  ? 'ur'
                  : 'en',
              'themeMode': theme.brightness == Brightness.dark
                  ? 'dark'
                  : 'light',
            },
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x4),
        CrashReportPanel(
          key: const Key('crash-report-panel'),
          deviceOs: widget.deviceOs,
        ),
      ],
    );
  }
}
