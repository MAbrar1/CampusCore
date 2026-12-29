import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'setup_readiness_models.dart';
import 'setup_readiness_repository.dart';

/// Guided setup readiness meter screen (T-19).
///
/// States: loading, empty, error with retry, permission denied, read-only,
/// offline saved snapshot, conflict and complete. T1: step changes queue
/// offline with a stable operation id and replay in order with the same id.
class SetupReadinessScreen extends StatefulWidget {
  const SetupReadinessScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
  });

  final SetupReadinessRepository repository;
  final bool canRead;
  final bool canWrite;

  @override
  State<SetupReadinessScreen> createState() => _SetupReadinessScreenState();
}

class _SetupReadinessScreenState extends State<SetupReadinessScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  int _opSeq = 0;

  SetupMeter? _meter;
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  SetupReadinessRepositoryException? _error;
  SetupReadinessRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;
  bool _lateFeeEnabled = false;
  String _lateFeeFrequency = 'one_time';
  bool _configSeeded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  AppLocalizations get _l10n => AppLocalizations.of(context);

  String _ltr(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty || Directionality.of(context) != TextDirection.rtl) {
      return text;
    }
    return '\u2066$text\u2069';
  }

  String _auto(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty) return text;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (!rtl && !RegExp(r'[\u0600-\u06FF]').hasMatch(text)) return text;
    return '\u2068$text\u2069';
  }

  String _stepLabel(String kind) {
    final label = switch (kind.trim()) {
      'campus' => _l10n.setupStepCampus,
      'classes' => _l10n.setupStepClasses,
      'subjects' => _l10n.setupStepSubjects,
      'teachers' => _l10n.setupStepTeachers,
      'fee_plans' => _l10n.setupStepFeePlans,
      'students' => _l10n.setupStepStudents,
      'id_cards' => _l10n.setupStepIDCards,
      'attendance' => _l10n.setupStepAttendance,
      'communication' => _l10n.setupStepCommunication,
      _ => null,
    };
    return label ?? _ltr(kind);
  }

  String _stepsText(List<String> kinds) {
    final separator = Localizations.maybeLocaleOf(context)?.languageCode == 'ur'
        ? '، '
        : ', ';
    return kinds.map(_stepLabel).join(separator);
  }

  String _statusLabel(String status) {
    final label = switch (status.trim()) {
      'done' => _l10n.setupStatusDone,
      'skipped' => _l10n.setupStatusSkipped,
      _ => _l10n.setupStatusTodo,
    };
    return label;
  }

  String _errorText(SetupReadinessRepositoryException error) {
    if (error.code == 'validation') return error.message;
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.setupErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope' ||
        error.code == 'tenant_scope') {
      return _l10n.setupErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.setupErrorNotFound;
    if (error.isRuleConflict) return _l10n.setupErrorConflict;
    return _l10n.setupErrorGeneric;
  }

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) =>
      'setup-$key-${DateTime.now().microsecondsSinceEpoch}-${_opSeq++}';

  String _text(String key) => _ctl(key).text.trim();

  SetupNumberingFormat _formatFor(SetupMeter meter, String kind) {
    for (final format in meter.numbering) {
      if (format.kind == kind) return format;
    }
    for (final format in defaultSetupNumbering) {
      if (format.kind == kind) return format;
    }
    return SetupNumberingFormat(kind: kind);
  }

  void _seedConfig(SetupMeter meter, {bool force = false}) {
    if (_configSeeded && !force) return;
    _configSeeded = true;
    for (final kind in setupNumberingKinds) {
      final format = _formatFor(meter, kind);
      _ctl('numbering-$kind-pattern').text = format.pattern;
      _ctl('numbering-$kind-next').text = '${format.nextNumber}';
    }
    _lateFeeEnabled = meter.lateFee.enabled;
    _lateFeeFrequency = meter.lateFee.frequency;
    _ctl('late-fee-grace').text = '${meter.lateFee.graceDays}';
    _ctl('late-fee-amount').text = _plainRupees(meter.lateFee.amountMinor);
    _ctl('receipt-name-latin').text = meter.receiptHeader.nameLatin;
    _ctl('receipt-name-urdu').text = meter.receiptHeader.nameUrdu;
    _ctl('receipt-address').text = meter.receiptHeader.address;
    _ctl('receipt-footer').text = meter.receiptHeader.footer;
  }

  Future<void> _load() async {
    if (!widget.canRead) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final meter = await widget.repository.loadMeter();
      if (!mounted) return;
      _seedConfig(meter);
      setState(() {
        _meter = meter;
        _cached = widget.repository.servedFromCache;
        _loading = false;
      });
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _refreshQuietly({bool reseedConfig = false}) async {
    try {
      final meter = await widget.repository.loadMeter();
      if (!mounted) return;
      _seedConfig(meter, force: reseedConfig);
      setState(() {
        _meter = meter;
        _cached = widget.repository.servedFromCache;
      });
    } on SetupReadinessRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible meter.
    }
  }

  String _plainRupees(int minor) {
    final whole = minor ~/ 100;
    final paisa = minor % 100;
    return paisa == 0 ? '$whole' : '$whole.${paisa.toString().padLeft(2, '0')}';
  }

  int? _parseRupees(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final parts = text.split('.');
    if (parts.length > 2) return null;
    final whole = parts[0].isEmpty ? '0' : parts[0];
    final fraction = parts.length == 2 ? parts[1] : '';
    if (fraction.length > 2) return null;
    if (!RegExp(r'^[0-9]+$').hasMatch(whole) ||
        (fraction.isNotEmpty && !RegExp(r'^[0-9]+$').hasMatch(fraction))) {
      return null;
    }
    final rupees = int.tryParse(whole);
    if (rupees == null) return null;
    return rupees * 100 + int.parse(fraction.padRight(2, '0'));
  }

  String _frequencyLabel(String value) => switch (value.trim()) {
    'weekly' => _l10n.setupLateFeeWeekly,
    'monthly' => _l10n.setupLateFeeMonthly,
    'one_time' => _l10n.setupLateFeeOneTime,
    _ => value,
  };

  void _validationError(String message) {
    setState(() {
      _actionError = SetupReadinessRepositoryException('validation', message);
      _conflict = false;
      _notice = null;
    });
  }

  Future<void> _saveConfig() async {
    if (_busy || !widget.canWrite) return;
    final formats = <SetupNumberingFormat>[];
    for (final kind in setupNumberingKinds) {
      final pattern = _text('numbering-$kind-pattern');
      final next = int.tryParse(_text('numbering-$kind-next'));
      if (next == null || next < 1 || next > 999999999) {
        _validationError(_l10n.setupConfigInvalidNext);
        return;
      }
      if (setupNumberingExample(pattern, next).isEmpty) {
        _validationError(_l10n.setupNumberingInvalid(_ltr('{seq}')));
        return;
      }
      if (kind == 'admission' && !setupAdmissionPatternFits(pattern)) {
        _validationError(_l10n.setupAdmissionNumberTooLong);
        return;
      }
      formats.add(
        SetupNumberingFormat(
          kind: kind,
          pattern: pattern,
          nextNumber: next,
        ),
      );
    }
    final grace = int.tryParse(_text('late-fee-grace'));
    if (grace == null || grace < 0 || grace > 60) {
      _validationError(_l10n.setupConfigInvalidGrace);
      return;
    }
    final amountMinor = _parseRupees(_text('late-fee-amount'));
    if (amountMinor == null ||
        amountMinor > 1000000000 ||
        (_lateFeeEnabled && amountMinor == 0)) {
      _validationError(_l10n.setupConfigInvalidAmount);
      return;
    }
    final header = SetupReceiptHeader(
      nameLatin: _text('receipt-name-latin'),
      nameUrdu: _text('receipt-name-urdu'),
      address: _text('receipt-address'),
      footer: _text('receipt-footer'),
    );
    final lateFee = SetupLateFeeRule(
      enabled: _lateFeeEnabled,
      graceDays: grace,
      amountMinor: amountMinor,
      frequency: _lateFeeFrequency,
    );
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.saveConfig(
        operationId: _opId('config'),
        numbering: formats,
        lateFee: lateFee,
        receiptHeader: header,
      );
      if (!mounted) return;
      if (result.queued) {
        setState(() => _notice = _l10n.setupConfigNoticeOffline);
      } else {
        setState(() => _notice = _l10n.setupConfigSaved);
        await _refreshQuietly(reseedConfig: true);
      }
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setStep(SetupStep step, String status, String okMessage) async {
    if (_busy) return;
    final opKey = '${step.kind}:$status';
    final note = _text('note-${step.kind}');
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.saveStep(
        operationId: _opId(opKey),
        step: step.kind,
        status: status,
        note: note,
      );
      if (!mounted) return;
      if (result.queued) {
        setState(() => _notice = _l10n.setupNoticeOffline);
      } else {
        setState(() => _notice = okMessage);
        await _refreshQuietly();
      }
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) _notice = _l10n.setupNoticeOffline;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _flush() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.flushQueued();
      if (!mounted) return;
      if (result.queued) {
        setState(() => _notice = _l10n.setupStillOffline);
      } else {
        setState(() {
          _notice = _l10n.setupQueuedSent;
        });
        await _refreshQuietly(reseedConfig: true);
      }
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _banner(String key, String text, {bool error = false}) {
    final theme = Theme.of(context);
    return Container(
      key: Key(key),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: error
            ? theme.colorScheme.errorContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: theme.textTheme.bodySmall),
    );
  }

  Widget _meterSection(SetupMeter meter, ThemeData theme) {
    return Card(
      key: const Key('setup-meter-card'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              _l10n.setupReadinessPercent(meter.readinessPercent),
              key: const Key('setup-percent'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              key: const Key('setup-meter'),
              value: (meter.readinessPercent.clamp(0, 100)) / 100,
            ),
            const SizedBox(height: 8),
            if (meter.complete)
              Text(
                _l10n.setupComplete,
                key: const Key('setup-complete'),
                style: theme.textTheme.bodyMedium,
              )
            else
              Text(
                _l10n.setupNextStep(_stepLabel(meter.nextStep)),
                key: const Key('setup-next-step'),
                style: theme.textTheme.bodyMedium,
              ),
          ],
        ),
      ),
    );
  }

  Widget _stepCard(SetupStep step, ThemeData theme) {
    final noteKey = 'note-${step.kind}';
    return Card(
      key: Key('setup-step-${step.kind}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _stepLabel(step.kind),
                    key: Key('setup-step-label-${step.kind}'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _statusLabel(step.status),
                  key: Key('setup-status-${step.kind}'),
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            if (step.dependsOn.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                _l10n.setupDependsOn(_stepsText(step.dependsOn)),
                key: Key('setup-depends-${step.kind}'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (step.unlocks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                _l10n.setupUnlocks(_stepsText(step.unlocks)),
                key: Key('setup-unlocks-${step.kind}'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (step.note.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(_auto(step.note), style: theme.textTheme.bodySmall),
            ],
            if (step.updatedBy.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                _l10n.setupUpdatedBy(
                  _auto(step.updatedBy),
                  _ltr(step.updatedAt),
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (widget.canWrite) ...<Widget>[
              const SizedBox(height: 8),
              TextField(
                key: Key('setup-note-${step.kind}'),
                controller: _ctl(noteKey),
                enabled: !_busy,
                maxLength: 500,
                decoration: InputDecoration(labelText: _l10n.setupNote),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (!step.isResolved) ...<Widget>[
                    FilledButton(
                      key: Key('setup-done-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'done', _l10n.setupSaved),
                      child: Text(_l10n.setupMarkDone),
                    ),
                    OutlinedButton(
                      key: Key('setup-skip-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'skipped', _l10n.setupSkipped),
                      child: Text(_l10n.setupSkip),
                    ),
                  ] else
                    OutlinedButton(
                      key: Key('setup-reopen-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'todo', _l10n.setupReopened),
                      child: Text(_l10n.setupReopen),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool _hasRtlText(String value) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(value);

  TextDirection _configFieldDirection(String key, String value) {
    if (key == 'receipt-name-latin') return TextDirection.ltr;
    if (key == 'receipt-name-urdu') return TextDirection.rtl;
    return _hasRtlText(value)
        ? TextDirection.rtl
        : TextDirection.ltr;
  }

  Widget _configField(
    String key,
    String label, {
    int maxLength = 200,
  }) {
    final theme = Theme.of(context);
    final urduName = key == 'receipt-name-urdu';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        key: Key('setup-$key'),
        controller: _ctl(key),
        enabled: widget.canWrite && !_busy,
        maxLength: maxLength,
        textDirection: _configFieldDirection(key, _ctl(key).text),
        textAlign: _configFieldDirection(key, _ctl(key).text) ==
                TextDirection.ltr
            ? TextAlign.left
            : TextAlign.right,
        style: urduName
            ? theme.textTheme.bodyLarge?.copyWith(
                fontFamily: 'Noto Nastaliq Urdu',
                fontFamilyFallback: CampusCoreTypography.urduFallbacks,
                height: 1.9,
              )
            : null,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  Widget _numberingRow(String kind, ThemeData theme) {
    final label = switch (kind) {
      'admission' => _l10n.setupNumberingAdmission,
      'receipt' => _l10n.setupNumberingReceipt,
      'voucher' => _l10n.setupNumberingVoucher,
      _ => kind,
    };
    final pattern = _ctl('numbering-$kind-pattern').text;
    final next = int.tryParse(_text('numbering-$kind-next')) ?? 0;
    final example = setupNumberingExample(pattern, next);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(label, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: Key('setup-numbering-$kind-pattern'),
                  controller: _ctl('numbering-$kind-pattern'),
                  enabled: widget.canWrite && !_busy,
                  maxLength: 80,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _l10n.setupNumberingPattern,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 120,
                child: TextField(
                  key: Key('setup-numbering-$kind-next'),
                  controller: _ctl('numbering-$kind-next'),
                  enabled: widget.canWrite && !_busy,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _l10n.setupNumberingNext,
                  ),
                ),
              ),
            ],
          ),
          Text(
            example.isEmpty
                ? _l10n.setupNumberingInvalid(_ltr('{seq}'))
                : _l10n.setupNumberingExample(_ltr(example)),
            key: Key('setup-numbering-$kind-example'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _lateFeeSection(ThemeData theme) {
    final grace = int.tryParse(_text('late-fee-grace')) ?? 0;
    final amountMinor = _parseRupees(_text('late-fee-amount')) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(_l10n.setupLateFeeTitle, style: theme.textTheme.titleSmall),
        Row(
          children: <Widget>[
            Expanded(child: Text(_l10n.setupLateFeeEnabled)),
            Switch(
              key: const Key('setup-late-fee-enabled'),
              value: _lateFeeEnabled,
              onChanged: widget.canWrite && !_busy
                  ? (value) => setState(() => _lateFeeEnabled = value)
                  : null,
            ),
          ],
        ),
        if (_lateFeeEnabled) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('setup-late-fee-grace'),
                  controller: _ctl('late-fee-grace'),
                  enabled: widget.canWrite && !_busy,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _l10n.setupLateFeeGrace,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('setup-late-fee-amount'),
                  controller: _ctl('late-fee-amount'),
                  enabled: widget.canWrite && !_busy,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _l10n.setupLateFeeAmount,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('setup-late-fee-frequency'),
            initialValue: _lateFeeFrequency,
            decoration: InputDecoration(
              labelText: _l10n.setupLateFeeFrequency,
            ),
            items: <DropdownMenuItem<String>>[
              for (final value in const <String>[
                'one_time',
                'weekly',
                'monthly',
              ])
                DropdownMenuItem<String>(
                  value: value,
                  child: Text(_frequencyLabel(value)),
                ),
            ],
            onChanged: widget.canWrite && !_busy
                ? (value) {
                    if (value == null) return;
                    setState(() => _lateFeeFrequency = value);
                  }
                : null,
          ),
          const SizedBox(height: 6),
          Text(
            _l10n.setupLateFeeSummary(
              grace,
              _ltr('PKR ${_plainRupees(amountMinor)}'),
              _frequencyLabel(_lateFeeFrequency),
            ),
            key: const Key('setup-late-fee-summary'),
            style: theme.textTheme.bodySmall,
          ),
        ] else
          Text(
            _l10n.setupLateFeeDisabled,
            key: const Key('setup-late-fee-off'),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }

  Widget _receiptPreview(ThemeData theme) {
    final latin = _text('receipt-name-latin');
    final urdu = _text('receipt-name-urdu');
    final address = _text('receipt-address');
    final footer = _text('receipt-footer');
    final noName = latin.isEmpty && urdu.isEmpty;
    return Container(
      key: const Key('setup-receipt-preview'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.setupReceiptPreviewTitle,
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          if (noName)
            Text(
              _l10n.setupReceiptPreviewPlaceholder,
              key: const Key('setup-receipt-preview-name'),
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            )
          else ...<Widget>[
            if (latin.isNotEmpty)
              Text(
                _auto(latin),
                key: const Key('setup-receipt-preview-name-latin'),
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
            if (urdu.isNotEmpty)
              Text(
                urdu,
                key: const Key('setup-receipt-preview-name-urdu'),
                textDirection: TextDirection.rtl,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: 'Noto Nastaliq Urdu',
                  fontFamilyFallback: CampusCoreTypography.urduFallbacks,
                  height: 1.9,
                ),
                textAlign: TextAlign.center,
              ),
          ],
          if (address.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              _auto(address),
              key: const Key('setup-receipt-preview-address'),
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
          const Divider(height: 20),
          Text(
            _l10n.setupReceiptPreviewReceipt,
            style: theme.textTheme.labelLarge,
            textAlign: TextAlign.center,
          ),
          const Divider(height: 20),
          if (footer.isNotEmpty)
            Text(
              _auto(footer),
              key: const Key('setup-receipt-preview-footer'),
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  Widget _configSection(SetupMeter meter, ThemeData theme) {
    return Card(
      key: const Key('setup-config-card'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              _l10n.setupConfigTitle,
              key: const Key('setup-config-title'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(_l10n.setupNumberingTitle, style: theme.textTheme.titleSmall),
            Text(
              _l10n.setupNumberingHelp(_ltr('{year}'), _ltr('{seq}')),
              style: theme.textTheme.bodySmall,
            ),
            for (final kind in setupNumberingKinds)
              _numberingRow(kind, theme),
            const Divider(height: 24),
            _lateFeeSection(theme),
            const Divider(height: 24),
            Text(
              _l10n.setupReceiptHeaderTitle,
              style: theme.textTheme.titleSmall,
            ),
            _configField(
              'receipt-name-latin',
              _l10n.setupReceiptNameLatin,
            ),
            _configField('receipt-name-urdu', _l10n.setupReceiptNameUrdu),
            _configField(
              'receipt-address',
              _l10n.setupReceiptAddress,
              maxLength: 300,
            ),
            _configField(
              'receipt-footer',
              _l10n.setupReceiptFooter,
              maxLength: 300,
            ),
            _receiptPreview(theme),
            if (widget.canWrite) ...<Widget>[
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('setup-config-save'),
                onPressed: _busy ? null : _saveConfig,
                child: Text(_l10n.setupConfigSave),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('setup-denied'),
        child: Text(_l10n.setupDenied),
      );
    }
    final theme = Theme.of(context);
    final queued = widget.repository.queuedCount;
    final meter = _meter;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.setupTitle,
            key: const Key('setup-title'),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('setup-cached', _l10n.setupCached),
          if (!widget.canWrite && !_loading && _error == null)
            _banner('setup-read-only', _l10n.setupReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'setup-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner('setup-conflict', _errorText(_actionError!), error: true),
          if (queued > 0) _banner('setup-queued', _l10n.setupQueued(queued)),
          if (_notice != null) _banner('setup-notice', _notice!),
          if (queued > 0 && !_busy && !_loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('setup-flush'),
                onPressed: _flush,
                child: Text(_l10n.setupFlush),
              ),
            ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _errorText(_error!),
                      key: const Key('setup-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('setup-retry'),
                      onPressed: _load,
                      child: Text(_l10n.setupRetry),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                key: const Key('setup-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (meter != null && !meter.started)
                      Card(
                        key: const Key('setup-empty'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.setupEmpty),
                        ),
                      ),
                    if (meter != null) _meterSection(meter, theme),
                    if (meter != null) _configSection(meter, theme),
                    if (meter != null)
                      for (final step in meter.steps) _stepCard(step, theme),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
