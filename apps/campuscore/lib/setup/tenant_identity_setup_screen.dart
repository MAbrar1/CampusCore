import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'device_enrolment.dart';
import 'tenant_identity_store.dart';

/// First run: the school supplies its own name, logo and branches
/// (PRODUCT_SPEC §8). Nothing is fabricated or pre-filled.
///
/// A new workspace has no device identity yet, so this screen is also where the
/// operator imports the console's device record. That one write binds the
/// workspace to a tenant, branch and device, and makes the receipt numbers
/// possible. A saved identity is what the receipt letterhead prints, so this form
/// is the step that makes the fee counter's print action available. When no
/// workspace is open there is nowhere to save, so the form is absent and says why.
class TenantIdentitySetupScreen extends StatefulWidget {
  const TenantIdentitySetupScreen({
    super.key,
    this.store,
    this.enrolment,
    this.initialBlockError,
    this.onSaved,
    this.onEnrolled,
    this.onContinue,
  });

  /// Null when the workspace did not open.
  final TenantIdentityStore? store;

  /// Null when the workspace did not open. Imports the console device record.
  final DeviceEnrolmentService? enrolment;

  /// Why the start-up block request produced no block, when it did not.
  final String? initialBlockError;

  /// Called after a save, so the app can rebuild the print actions.
  final VoidCallback? onSaved;

  /// Called after a successful enrolment, so the app can open the enrolled
  /// workspace repositories. The block request runs again on that start.
  final Future<void> Function()? onEnrolled;

  /// Opens the rest of the app. Null when there is nowhere to go yet.
  final VoidCallback? onContinue;

  @override
  State<TenantIdentitySetupScreen> createState() => _TenantIdentitySetupScreenState();
}

class _TenantIdentitySetupScreenState extends State<TenantIdentitySetupScreen> {
  late final TextEditingController _name;
  late final TextEditingController _nameUr;
  late final TextEditingController _branch;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _enrolmentText;
  DeviceIdentity? _device;
  ReceiptBlockRange? _range;
  String? _blockError;
  String? _error;
  String? _enrolError;
  bool _saved = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final current = widget.store?.read();
    _name = TextEditingController(text: current?.name ?? '');
    _nameUr = TextEditingController(text: current?.nameUr ?? '');
    _branch = TextEditingController(text: current?.branchName ?? '');
    _phone = TextEditingController(text: current?.phone ?? '');
    _address = TextEditingController(text: (current?.addressLines ?? const <String>[]).join('\n'));
    _enrolmentText = TextEditingController();
    _saved = current != null;
    _device = widget.enrolment?.identity;
    _range = widget.enrolment?.blockRange();
    _blockError = widget.initialBlockError;
  }

  @override
  void dispose() {
    _name.dispose();
    _nameUr.dispose();
    _branch.dispose();
    _phone.dispose();
    _address.dispose();
    _enrolmentText.dispose();
    super.dispose();
  }

  void _save() {
    final store = widget.store;
    if (store == null || _busy) return;
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter the school name. A receipt cannot print without it.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      store.save(TenantIdentityDraft(
        name: _name.text,
        nameUr: _nameUr.text,
        branchName: _branch.text,
        phone: _phone.text,
        addressLines: _address.text.split('\n'),
      ));
    } catch (_) {
      setState(() {
        _busy = false;
        _error = 'The school identity was not saved. Try again.';
      });
      return;
    }
    setState(() {
      _busy = false;
      _saved = true;
    });
    widget.onSaved?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('School identity saved.')),
    );
    widget.onContinue?.call();
  }

  Future<void> _enrol() async {
    final service = widget.enrolment;
    if (service == null || _busy) return;
    setState(() {
      _busy = true;
      _enrolError = null;
    });
    try {
      final result = await service.enrol(_enrolmentText.text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _device = result.identity;
        _range = service.blockRange();
        _blockError = result.blockError;
      });
      final onEnrolled = widget.onEnrolled;
      if (onEnrolled != null) await onEnrolled();
    } on EnrolmentException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _enrolError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _enrolError = 'The device was not enrolled. Check the record and try again.';
      });
    }
  }

  Future<void> _getBlock() async {
    final service = widget.enrolment;
    if (service == null || _busy) return;
    setState(() {
      _busy = true;
      _blockError = null;
    });
    try {
      final result = await service.issueBlock();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _range = service.blockRange();
        _blockError = result.blockError;
      });
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(SnackBar(
        content: Text(result.hasBlock
            ? 'Receipt numbers are ready.'
            : result.blockError ?? 'No receipt numbers arrived.'),
      ));
    } on EnrolmentException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _blockError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _blockError = 'The server did not answer. Try again later.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final store = widget.store;
    final service = widget.enrolment;
    final device = _device;
    final canSaveIdentity = store != null && (service == null || device != null);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appTitle)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CampusCorePageHeader(
                    title: l10n.identitySetupTitle,
                    subtitle: l10n.identitySetupBody,
                  ),
                  if (service != null && device == null) ...[
                    _enrolmentCard(context, theme),
                    const SizedBox(height: CampusCoreSpacing.x4),
                  ],
                  if (service != null && device != null) ...[
                    _deviceCard(context, theme, device),
                    const SizedBox(height: CampusCoreSpacing.x4),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CampusCoreStatusPill(
                            label: !canSaveIdentity
                                ? (service != null ? 'Not enrolled' : l10n.offlineStatus)
                                : _saved
                                    ? 'Saved'
                                    : 'Not set',
                            tone: canSaveIdentity && _saved
                                ? CampusCoreTone.success
                                : CampusCoreTone.neutral,
                          ),
                          const SizedBox(height: CampusCoreSpacing.x4),
                          if (!canSaveIdentity) ...[
                            Text(
                              store == null
                                  ? 'This device has no open workspace, so the school '
                                      'identity cannot be saved yet. Enrol the device first.'
                                  : 'Enrol this device first. The school identity and its '
                                      'receipts belong to the tenant, branch and device in '
                                      'the enrolment record.',
                              key: const Key('setup-no-workspace'),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ] else ...[
                            Text(
                              'These details print on every receipt. You can change them later.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: CampusCoreSpacing.x4),
                            TextField(
                              key: const Key('setup-name'),
                              controller: _name,
                              enabled: !_busy,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'School name',
                                hintText: 'As registered with the school',
                              ),
                            ),
                            const SizedBox(height: CampusCoreSpacing.x3),
                            TextField(
                              key: const Key('setup-name-ur'),
                              controller: _nameUr,
                              enabled: !_busy,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'School name in Urdu (optional)',
                              ),
                            ),
                            const SizedBox(height: CampusCoreSpacing.x3),
                            TextField(
                              key: const Key('setup-branch'),
                              controller: _branch,
                              enabled: !_busy,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Branch (optional)',
                                hintText: 'Campus or branch name',
                              ),
                            ),
                            const SizedBox(height: CampusCoreSpacing.x3),
                            TextField(
                              key: const Key('setup-phone'),
                              controller: _phone,
                              enabled: !_busy,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Phone (optional)',
                              ),
                            ),
                            const SizedBox(height: CampusCoreSpacing.x3),
                            TextField(
                              key: const Key('setup-address'),
                              controller: _address,
                              enabled: !_busy,
                              minLines: 2,
                              maxLines: 4,
                              decoration: const InputDecoration(
                                labelText: 'Address (optional)',
                                hintText: 'One line per row',
                              ),
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: CampusCoreSpacing.x3),
                              Text(
                                _error!,
                                key: const Key('setup-error'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: CampusCoreSemantic.of(context).dangerFg,
                                ),
                              ),
                            ],
                            const SizedBox(height: CampusCoreSpacing.x4),
                            Wrap(
                              spacing: CampusCoreSpacing.x2,
                              runSpacing: CampusCoreSpacing.x2,
                              children: [
                                FilledButton.icon(
                                  key: const Key('setup-save'),
                                  onPressed: _busy ? null : _save,
                                  icon: const Icon(Icons.save_outlined, size: 18),
                                  label: Text(_busy ? 'Saving…' : 'Save school identity'),
                                ),
                                if (_saved && widget.onContinue != null)
                                  OutlinedButton(
                                    key: const Key('setup-continue'),
                                    onPressed: widget.onContinue,
                                    child: const Text('Open the app'),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: CampusCoreSpacing.x3),
                          Text(l10n.identitySetupNote, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Imports the console record. Only a platform operator enrols; the device
  /// never makes up a tenant, branch, device id or key fingerprint.
  Widget _enrolmentCard(BuildContext context, ThemeData theme) {
    return Card(
      key: const Key('setup-enrolment-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Enrol this device', style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              'Paste the device record from the Super Admin console. It binds this '
              'workspace to one tenant, one branch and one device, and lets the app '
              'ask the server for signed receipt numbers.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            TextField(
              key: const Key('setup-enrolment-json'),
              controller: _enrolmentText,
              enabled: !_busy,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                labelText: 'Device record (JSON)',
                hintText: '{"id": "…", "tenantId": "…", "branchId": "…", '
                    '"kind": "windows_desktop", "fingerprint": "…", '
                    '"apiBase": "https://…"}',
              ),
            ),
            if (_enrolError != null) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(
                _enrolError!,
                key: const Key('setup-enrolment-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
            ],
            const SizedBox(height: CampusCoreSpacing.x4),
            FilledButton.icon(
              key: const Key('setup-enrol'),
              onPressed: _busy ? null : _enrol,
              icon: const Icon(Icons.how_to_reg_outlined, size: 18),
              label: Text(_busy ? 'Enrolling…' : 'Enrol device'),
            ),
          ],
        ),
      ),
    );
  }

  /// Shows the enrolled device and whether it holds receipt numbers.
  Widget _deviceCard(BuildContext context, ThemeData theme, DeviceIdentity device) {
    final range = _range;
    final shortDevice = device.deviceId.length > 8
        ? device.deviceId.substring(0, 8)
        : device.deviceId;
    return Card(
      key: const Key('setup-device-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A Wrap, not a Row: at 360 px or a large text scale the pill
            // drops to the next line instead of overflowing the card.
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('This device', style: theme.textTheme.titleMedium),
                CampusCoreStatusPill(
                  label: 'Enrolled',
                  tone: CampusCoreTone.success,
                ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text('Device $shortDevice · branch ${device.branchId}',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              range != null
                  ? 'Receipt numbers ${range.label} are saved on this device.'
                  : _blockError ??
                      'No receipt number block yet. Printing starts when the server '
                          'issues one.',
              key: const Key('setup-block-status'),
              style: theme.textTheme.bodyMedium,
            ),
            if (range == null) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              OutlinedButton.icon(
                key: const Key('setup-get-block'),
                onPressed: _busy ? null : _getBlock,
                icon: const Icon(Icons.numbers_outlined, size: 18),
                label: const Text('Get receipt numbers'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
