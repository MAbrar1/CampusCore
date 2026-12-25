import 'package:material_ui/material_ui.dart';

import 'lifecycle_models.dart';
import 'lifecycle_repository.dart';

String _tr(BuildContext context, String en, String ur, {bool forceUrdu = false}) {
  final urdu = forceUrdu || Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
  return urdu ? ur : en;
}

/// The lifecycle workspace (FAM-18): people states, graduation, certificates,
/// alumni donations, retention rules and owner-approved purges.
///
/// States: loading, empty, error with retry, permission denied, offline saved
/// snapshot and ready. Writes are queued offline with a stable operation id and
/// replayed in order; a rule conflict is shown as a banner, never hidden.
class LifecycleScreen extends StatefulWidget {
  const LifecycleScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
    this.canApprove = false,
    this.forceUrdu = false,
  });

  final LifecycleRepository repository;
  final bool canRead;
  final bool canWrite;
  final bool canApprove;
  final bool forceUrdu;

  @override
  State<LifecycleScreen> createState() => _LifecycleScreenState();
}

class _LifecycleScreenState extends State<LifecycleScreen> {
  final Map<String, TextEditingController> _controls = <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  final Map<String, bool> _flags = <String, bool>{'pHold': false, 'psExport': true};

  LifecycleOverview _overview = const LifecycleOverview();
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  String? _error;
  String? _actionError;
  bool _conflict = false;
  String? _notice;
  String? _dryRunText;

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

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) => _ops.putIfAbsent(
        key,
        () => '$key-${DateTime.now().microsecondsSinceEpoch}-${_controls.length}',
      );

  String _t(String en, String ur) => _tr(context, en, ur, forceUrdu: widget.forceUrdu);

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
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _loading = false;
      });
    } on LifecycleRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _refreshQuietly() async {
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
      });
    } on LifecycleRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible overview.
    }
  }

  Future<void> _perform(
    Future<LifecycleCommandResult> Function() command,
    String okEn,
    String okUr, {
    void Function(LifecycleCommandResult result)? onResult,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await command();
      if (!mounted) return;
      if (result.queued) {
        setState(() {
          _notice = _t(
            'Saved on this device. It will be sent in order when the connection returns.',
            'اس ڈیوائس پر محفوظ ہو گیا۔ کنکشن آنے پر ترتیب سے بھیجا جائے گا۔',
          );
        });
      } else {
        onResult?.call(result);
        setState(() => _notice ??= _t(okEn, okUr));
        await _refreshQuietly();
      }
    } on LifecycleRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error.message;
        _conflict = error.isRuleConflict;
        if (error.isOffline) {
          _notice = _t(
            'No connection. The change is kept in the outbox and will be sent later.',
            'کنکشن نہیں۔ تبدیلی آؤٹ باکس میں محفوظ ہے اور بعد میں بھیجی جائے گی۔',
          );
        }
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
        setState(() {
          _notice = _t(
            'Still no connection. The queued changes stay on this device.',
            'ابھی بھی کنکشن نہیں۔ قطار میں تبدیلیاں اس ڈیوائس پر محفوظ ہیں۔',
          );
        });
      } else {
        setState(() => _notice = _t('Queued changes sent.', 'قطار میں تبدیلیاں بھیج دی گئیں۔'));
        await _refreshQuietly();
      }
    } on LifecycleRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error.message;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _banner(String key, String text, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: Key(key),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Text(text),
    );
  }

  Widget _field(String key, String controllerKey, String label) {
    return TextField(
      key: Key(key),
      controller: _ctl(controllerKey),
      enabled: widget.canWrite && !_busy,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _button(String key, String label, VoidCallback? onPressed) {
    return FilledButton(
      key: Key(key),
      onPressed: widget.canWrite && !_busy ? onPressed : null,
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('lifecycle-denied'),
        child: Text(
          _t(
            'Permission denied: your role cannot view the lifecycle records.',
            'اجازت نہیں: آپ کا کردار لائف سائیکل ریکارڈ نہیں دیکھ سکتا۔',
          ),
        ),
      );
    }
    final queued = widget.repository.queuedCount;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _t('Lifecycle, graduation and alumni', 'لائف سائیکل، گریجویشن اور ایلومنی'),
            key: const Key('lifecycle-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner(
              'lifecycle-cached',
              _t(
                'Showing the saved snapshot${_overview.generatedAt.isEmpty ? '' : ' from ${_overview.generatedAt}'}. It is not live; changes are queued on this device.',
                'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ تبدیلیاں اسی ڈیوائس پر قطار میں ہیں۔',
              ),
            ),
          if (!widget.canWrite && !_loading && _error == null)
            _banner(
              'lifecycle-read-only',
              _t(
                'Read-only: your role can view lifecycle records but not change them.',
                'صرف پڑھنے کی اجازت: آپ کا کردار ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔',
              ),
            ),
          if (_actionError != null) _banner('lifecycle-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'lifecycle-conflict',
              _t(
                'A rule or conflict stopped that change. Review the record and try again.',
                'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔',
              ),
              error: true,
            ),
          if (queued > 0)
            _banner(
              'lifecycle-queued',
              _t(
                '$queued change${queued == 1 ? '' : 's'} waiting to be sent.',
                '$queued تبدیلیاں بھیجنے کے انتظار میں ہیں۔',
              ),
            ),
          if (_notice != null) _banner('lifecycle-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('lifecycle-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('lifecycle-retry'),
                      onPressed: _busy ? null : _load,
                      child: Text(_t('Retry', 'دوبارہ کوشش')),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (queued > 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          key: const Key('lifecycle-flush'),
                          onPressed: _busy ? null : _flush,
                          child: Text(_t('Send queued changes', 'قطار میں تبدیلیاں بھیجیں')),
                        ),
                      ),
                    if (_overview.isEmpty)
                      Card(
                        key: const Key('lifecycle-empty'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _t(
                              'No lifecycle records yet. Register a person to start.',
                              'ابھی کوئی لائف سائیکل ریکارڈ نہیں۔ شروع کرنے کے لیے ایک شخص درج کریں۔',
                            ),
                          ),
                        ),
                      ),
                    _settingsSection(),
                    _peopleSection(),
                    _graduationSection(),
                    _certificatesSection(),
                    _alumniSection(),
                    _retentionSection(),
                    _purgesSection(),
                  ],
                ),
              ),
            )
          else
            const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }

  Widget _settingsSection() {
    final settings = _overview.settings;
    return _section(_t('Windows', 'ونڈوز'), <Widget>[
      Text(
        _t(
          'Grace window: ${settings.graceDays} days. Undo window: ${settings.undoDays} days.',
          'گریس ونڈو: ${settings.graceDays} دن۔ انڈو ونڈو: ${settings.undoDays} دن۔',
        ),
        key: const Key('lifecycle-settings-summary'),
      ),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-set-grace', 'setGrace', _t('Grace days', 'گریس دن'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-set-undo', 'setUndo', _t('Undo days', 'انڈو دن'))),
        const SizedBox(width: 8),
        _button('lifecycle-set-save', _t('Save windows', 'ونڈوز محفوظ کریں'), () {
          final op = _opId('lifecycle-set-save');
          _perform(
            () => widget.repository.configureSettings(
              operationId: op,
              graceDays: int.tryParse(_ctl('setGrace').text.trim()) ?? settings.graceDays,
              undoDays: int.tryParse(_ctl('setUndo').text.trim()) ?? settings.undoDays,
            ),
            'Windows saved.',
            'ونڈوز محفوظ ہو گئیں۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-set-save');
          });
        }),
      ]),
    ]);
  }

  Widget _peopleSection() {
    return _section(_t('People lifecycle', 'افراد کی لائف سائیکل'), <Widget>[
      if (_overview.people.isEmpty)
        Text(_t('No people yet.', 'ابھی کوئی شخص نہیں۔')),
      for (final person in _overview.people)
        Card(
          key: Key('lifecycle-person-${person.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${person.reference} · ${person.kind} · ${person.state}'),
                Text(
                  '${_t('Cohort', 'کوہورٹ')}: ${person.cohort} · ${_t('Effective', 'مؤثر')}: ${person.effectiveDate}'
                  '${person.graceUntil.isEmpty ? '' : ' · ${_t('Grace until', 'گریس تک')}: ${person.graceUntil}'}',
                ),
                if (person.accessBanned)
                  Text(_t('Login access banned.', 'لاگ ان رسائی بند ہے۔')),
                if (person.identifierRetired)
                  Text(_t('Student identifier retired.', 'طالب علم شناخت نمبر ریٹائر ہو گیا۔')),
                if (person.parentAccessEnded)
                  Text(_t('Parent access ended.', 'والدین کی رسائی ختم ہو گئی۔')),
                if (person.duesOutstandingMinor > 0 || person.clearanceHold)
                  Text(
                    '${_t('Clearance', 'کلیئرنس')}: '
                    '${person.duesOutstandingMinor > 0 ? _t('dues pending', 'بقایا واجبات') : ''}'
                    '${person.duesOutstandingMinor > 0 && person.clearanceHold ? ', ' : ''}'
                    '${person.clearanceHold ? _t('hold', 'ہولڈ') : ''}',
                  ),
                if (person.history.isNotEmpty)
                  Text(
                    '${_t('History', 'تاریخ')}: '
                    '${person.history.map((item) => '${item.from}→${item.to} (${item.reason})').join(' | ')}',
                  ),
              ],
            ),
          ),
        ),
      const Divider(),
      Text(_t('Register person', 'شخص درج کریں'), style: Theme.of(context).textTheme.titleSmall),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-p-kind', 'pKind', _t('Kind (student/staff)', 'قسم (student/staff)'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-p-ref', 'pRef', _t('Reference', 'حوالہ'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-p-cohort', 'pCohort', _t('Cohort', 'کوہورٹ'))),
      ]),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-p-dues', 'pDues', _t('Dues outstanding (minor)', 'بقایا واجبات (معمولی'))),
        const SizedBox(width: 8),
        Expanded(
          child: CheckboxListTile(
            key: const Key('lifecycle-p-hold'),
            value: _flags['pHold'] ?? false,
            onChanged: widget.canWrite && !_busy
                ? (value) => setState(() => _flags['pHold'] = value ?? false)
                : null,
            title: Text(_t('Clearance hold', 'کلیئرنس ہولڈ')),
            dense: true,
          ),
        ),
        const SizedBox(width: 8),
        _button('lifecycle-p-save', _t('Register', 'درج کریں'), () {
          final op = _opId('lifecycle-p-save');
          _perform(
            () => widget.repository.registerPerson(
              operationId: op,
              kind: _ctl('pKind').text.trim().isEmpty ? 'student' : _ctl('pKind').text,
              reference: _ctl('pRef').text,
              cohort: _ctl('pCohort').text,
              duesOutstandingMinor: int.tryParse(_ctl('pDues').text.trim()) ?? 0,
              clearanceHold: _flags['pHold'] ?? false,
            ),
            'Person registered.',
            'شخص درج ہو گیا۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-p-save');
          });
        }),
      ]),
      const Divider(),
      Text(_t('Apply transition or undo', 'منتقلی یا انڈو کریں'), style: Theme.of(context).textTheme.titleSmall),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-t-person', 'tPerson', _t('Person id', 'شخص آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-t-state', 'tState', _t('To state', 'نئی حالت'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-t-date', 'tDate', _t('Effective date (YYYY-MM-DD)', 'مؤثر تاریخ'))),
      ]),
      Row(children: <Widget>[
        Expanded(flex: 2, child: _field('lifecycle-t-reason', 'tReason', _t('Reason', 'وجہ'))),
        const SizedBox(width: 8),
        _button('lifecycle-t-save', _t('Apply transition', 'منتقلی نافذ کریں'), () {
          final op = _opId('lifecycle-t-save');
          _perform(
            () => widget.repository.transitionPerson(
              operationId: op,
              personId: _ctl('tPerson').text,
              toState: _ctl('tState').text,
              reason: _ctl('tReason').text,
              effectiveDate: _ctl('tDate').text,
            ),
            'Transition applied. Its history entry is kept.',
            'منتقلی نافذ ہو گئی۔ تاریخ کا اندراج محفوظ ہے۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-t-save');
          });
        }),
      ]),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-u-transition', 'uTransition', _t('Transition id', 'منتقلی آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(flex: 2, child: _field('lifecycle-u-reason', 'uReason', _t('Undo reason', 'انڈو کی وجہ'))),
        const SizedBox(width: 8),
        _button('lifecycle-u-save', _t('Undo transition', 'منتقلی واپس کریں'), () {
          final op = _opId('lifecycle-u-save');
          _perform(
            () => widget.repository.undoTransition(
              operationId: op,
              personId: _ctl('tPerson').text,
              transitionId: _ctl('uTransition').text,
              reason: _ctl('uReason').text,
            ),
            'Transition undone; a correction entry was appended.',
            'منتقلی واپس ہو گئی؛ تصحیح کا اندراج شامل ہو گیا۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-u-save');
          });
        }),
      ]),
    ]);
  }

  Widget _graduationSection() {
    return _section(_t('Graduation', 'گریجویشن'), <Widget>[
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-g-cohort', 'gCohort', _t('Cohort', 'کوہورٹ'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-g-date', 'gDate', _t('Effective date (YYYY-MM-DD)', 'مؤثر تاریخ'))),
        const SizedBox(width: 8),
        _button('lifecycle-g-preview', _t('Preview dry run', 'ڈرائی رن پیش منظر'), () {
          final op = _opId('lifecycle-g-preview');
          _perform(
            () => widget.repository.previewGraduation(
              operationId: op,
              cohort: _ctl('gCohort').text,
              effectiveDate: _ctl('gDate').text,
            ),
            'Dry run saved. Nothing was changed.',
            'ڈرائی رن محفوظ ہو گیا۔ کچھ تبدیل نہیں ہوا۔',
            onResult: (result) {
              final dry = LifecycleDryRun.fromJson(result.data);
              _ctl('gDryRun').text = dry.id;
              _dryRunText = _t(
                'Dry run ${dry.id}: ${dry.ready} ready, ${dry.blocked} blocked.',
                'ڈرائی رن ${dry.id}: ${dry.ready} تیار، ${dry.blocked} رکے ہوئے۔',
              );
            },
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-g-preview');
          });
        }),
      ]),
      if (_dryRunText != null)
        Text(_dryRunText!, key: const Key('lifecycle-g-result')),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-g-dryrun', 'gDryRun', _t('Dry run id', 'ڈرائی رن آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-g-reason', 'gReason', _t('Commit reason', 'کمیٹ کی وجہ'))),
        const SizedBox(width: 8),
        _button('lifecycle-g-commit', _t('Commit graduation', 'گریجویشن مکمل کریں'), () {
          final op = _opId('lifecycle-g-commit');
          _perform(
            () => widget.repository.commitGraduation(
              operationId: op,
              dryRunId: _ctl('gDryRun').text,
              reason: _ctl('gReason').text,
            ),
            'Graduation committed. People are passed out and alumni invites were created.',
            'گریجویشن مکمل ہو گئی۔ افراد پاس آؤٹ ہوئے اور ایلومنی دعوتیں بن گئیں۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-g-commit');
          });
        }),
      ]),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-g-override-by', 'gOverrideBy', _t('Clearance override by (second person)', 'کلیئرنس اوور رائیڈ (دوسرا شخص)'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-g-override-reason', 'gOverrideReason', _t('Override reason', 'اوور رائیڈ کی وجہ'))),
      ]),
      const SizedBox(height: 8),
      if (_overview.graduationRuns.isNotEmpty)
        for (final run in _overview.graduationRuns)
          Text(
            key: Key('lifecycle-gradrun-${run.id}'),
            '${run.cohort} · ${run.status} · ${run.personIds.length} ${_t('people', 'افراد')} · '
            '${_t('undo until', 'انڈو تک')}: ${run.undoUntil}'
            '${run.clearanceOverride ? ' · ${_t('clearance override', 'کلیئرنس اوور رائیڈ')}' : ''}',
          ),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-g-undorun', 'gUndoRun', _t('Graduation run id', 'گریجویشن رن آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-g-undo-reason', 'gUndoReason', _t('Undo reason', 'انڈو کی وجہ'))),
        const SizedBox(width: 8),
        OutlinedButton(
          key: const Key('lifecycle-g-undo'),
          onPressed: widget.canWrite && !_busy
              ? () {
                  final op = _opId('lifecycle-g-undo');
                  _perform(
                    () => widget.repository.undoGraduation(
                      operationId: op,
                      runId: _ctl('gUndoRun').text,
                      reason: _ctl('gUndoReason').text,
                    ),
                    'Graduation undone inside its undo window.',
                    'گریجویشن انڈو ونڈو میں واپس کر دی گئی۔',
                  ).then((_) {
                    if (_actionError == null) _ops.remove('lifecycle-g-undo');
                  });
                }
              : null,
          child: Text(_t('Undo graduation', 'گریجویشن واپس کریں')),
        ),
      ]),
    ]);
  }

  Widget _certificatesSection() {
    return _section(_t('Certificates', 'اسناد'), <Widget>[
      if (_overview.certificates.isEmpty)
        Text(_t('No certificates issued yet.', 'ابھی کوئی سند جاری نہیں ہوئی۔')),
      for (final cert in _overview.certificates)
        Text(
          key: Key('lifecycle-cert-${cert.serial}'),
          '${cert.serial} · ${cert.personId} · ${cert.type} · ${cert.status}'
          '${cert.duplicate ? ' · ${_t('DUPLICATE', 'نقل')} (${cert.watermark})' : ''}',
        ),
      const Divider(),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-c-person', 'cPerson', _t('Person id', 'شخص آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-c-type', 'cType', _t('Type (leaving/character/graduation)', 'قسم'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-c-reason', 'cReason', _t('Reason', 'وجہ'))),
      ]),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-c-dup-by', 'cDupBy', _t('Duplicate approved by', 'نقل کی منظوری دہندہ'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-c-dup-reason', 'cDupReason', _t('Duplicate reason', 'نقل کی وجہ'))),
        const SizedBox(width: 8),
        _button('lifecycle-c-issue', _t('Issue certificate', 'سند جاری کریں'), () {
          final op = _opId('lifecycle-c-issue');
          _perform(
            () => widget.repository.issueCertificate(
              operationId: op,
              personId: _ctl('cPerson').text,
              type: _ctl('cType').text,
              reason: _ctl('cReason').text,
              duplicateApprovedBy: _ctl('cDupBy').text,
              duplicateReason: _ctl('cDupReason').text,
            ),
            'Certificate issued with a branch-unique serial.',
            'سند شاخ کے منفرد سیریل کے ساتھ جاری ہو گئی۔',
            onResult: (result) {
              final cert = LifecycleCertificate.fromJson(result.data);
              if (cert.verifyToken.isNotEmpty) {
                _notice = _t(
                  'Verify token (shown once): ${cert.verifyToken}. QR: ${cert.qrPayload}',
                  'تصدیقی ٹوکن (ایک بار دکھایا گیا): ${cert.verifyToken}۔ کیو آر: ${cert.qrPayload}',
                );
              }
            },
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-c-issue');
          });
        }),
      ]),
    ]);
  }

  Widget _alumniSection() {
    return _section(_t('Alumni and donations', 'ایلومنی اور عطیات'), <Widget>[
      if (_overview.alumni.isEmpty)
        Text(_t('No alumni records yet.', 'ابھی کوئی ایلومنی ریکارڈ نہیں۔')),
      for (final alumni in _overview.alumni)
        Text(
          key: Key('lifecycle-alumni-${alumni.id}'),
          '${alumni.reference} · ${alumni.cohort} · ${alumni.status}',
        ),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-d-alumni', 'dAlumni', _t('Alumni id', 'ایلومنی آئی ڈی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-d-amount', 'dAmount', _t('Amount (minor)', 'رقم (معمولی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-d-currency', 'dCurrency', _t('Currency', 'کرنسی'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-d-reason', 'dReason', _t('Reason', 'وجہ'))),
        const SizedBox(width: 8),
        _button('lifecycle-d-save', _t('Record donation', 'عطیہ درج کریں'), () {
          final op = _opId('lifecycle-d-save');
          _perform(
            () => widget.repository.recordDonation(
              operationId: op,
              alumniId: _ctl('dAlumni').text,
              amountMinor: int.tryParse(_ctl('dAmount').text.trim()) ?? 0,
              currency: _ctl('dCurrency').text.trim().isEmpty ? 'PKR' : _ctl('dCurrency').text,
              reason: _ctl('dReason').text,
            ),
            'Donation posted to the ledger with a receipt; fee totals exclude it.',
            'عطیہ رسید کے ساتھ کھاتے میں درج ہو گیا؛ فیس کے مجموعے میں شامل نہیں۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-d-save');
          });
        }),
      ]),
      if (_overview.donations.isNotEmpty)
        for (final donation in _overview.donations)
          Text(
            key: Key('lifecycle-donation-${donation.receiptNo}'),
            '${donation.receiptNo} · ${donation.amountMinor} ${donation.currency} · '
            '${_t('fee totals excluded', 'فیس مجموعے سے خارج')}: ${donation.feeTotalsExcluded} · '
            '${_t('journal', 'جرنل')}: ${donation.journalId}',
          ),
    ]);
  }

  Widget _retentionSection() {
    return _section(_t('Retention rules', 'برقراری کے اصول'), <Widget>[
      if (_overview.retention.isEmpty)
        Text(_t('No retention rules set yet.', 'ابھی کوئی برقراری اصول نہیں۔')),
      for (final rule in _overview.retention)
        Text('${rule.dataClass}: ${rule.retentionDays} ${_t('days', 'دن')}'),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-r-class', 'rClass', _t('Data class', 'ڈیٹا کلاس'))),
        const SizedBox(width: 8),
        Expanded(child: _field('lifecycle-r-days', 'rDays', _t('Retention days', 'برقراری کے دن'))),
        const SizedBox(width: 8),
        _button('lifecycle-r-save', _t('Save retention', 'برقراری محفوظ کریں'), () {
          final op = _opId('lifecycle-r-save');
          _perform(
            () => widget.repository.configureRetention(
              operationId: op,
              dataClass: _ctl('rClass').text.trim().isEmpty ? 'certificates' : _ctl('rClass').text,
              retentionDays: int.tryParse(_ctl('rDays').text.trim()) ?? 365,
            ),
            'Retention rule saved.',
            'برقراری اصول محفوظ ہو گیا۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-r-save');
          });
        }),
      ]),
    ]);
  }

  Widget _purgesSection() {
    return _section(_t('Retention purges', 'برقراری کی صفائی'), <Widget>[
      if (_overview.purges.isEmpty)
        Text(_t('No purge requests yet.', 'ابھی کوئی صفائی درخواست نہیں۔')),
      for (final purge in _overview.purges)
        Card(
          key: Key('lifecycle-purge-${purge.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${purge.dataClass} · ${purge.status} · ${purge.reason}'),
                Text(
                  '${_t('scheduled for', 'شیڈول')}: ${purge.scheduledFor}'
                  '${purge.exportOffered ? ' · ${_t('export offered', 'ایکسپورٹ پیشکش')}' : ''}'
                  '${purge.proofHash.isEmpty ? '' : ' · ${_t('proof', 'ثبوت')}: ${purge.proofHash}'}',
                ),
                Row(children: <Widget>[
                  if (purge.status == 'scheduled' && widget.canApprove)
                    TextButton(
                      key: Key('lifecycle-purge-approve-${purge.id}'),
                      onPressed: _busy
                          ? null
                          : () {
                              final op = _opId('lifecycle-purge-approve-${purge.id}');
                              _perform(
                                () => widget.repository.approvePurge(operationId: op, purgeId: purge.id),
                                'Purge approved by a second person.',
                                'صفائی کی منظوری دوسرے شخص نے دی۔',
                              ).then((_) {
                                if (_actionError == null) _ops.remove('lifecycle-purge-approve-${purge.id}');
                              });
                            },
                      child: Text(_t('Approve purge', 'صفائی منظور کریں')),
                    ),
                  if (purge.status == 'approved')
                    TextButton(
                      key: Key('lifecycle-purge-execute-${purge.id}'),
                      onPressed: widget.canWrite && !_busy
                          ? () {
                              final op = _opId('lifecycle-purge-execute-${purge.id}');
                              _perform(
                                () => widget.repository.executePurge(operationId: op, purgeId: purge.id),
                                'Purge executed with a recorded proof hash.',
                                'صفائی ثبوت ہیش کے ساتھ مکمل ہوئی۔',
                              ).then((_) {
                                if (_actionError == null) _ops.remove('lifecycle-purge-execute-${purge.id}');
                              });
                            }
                          : null,
                      child: Text(_t('Execute purge', 'صفائی نافذ کریں')),
                    ),
                ]),
              ],
            ),
          ),
        ),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('lifecycle-ps-class', 'psClass', _t('Data class', 'ڈیٹا کلاس'))),
        const SizedBox(width: 8),
        Expanded(flex: 2, child: _field('lifecycle-ps-reason', 'psReason', _t('Reason', 'وجہ'))),
      ]),
      Row(children: <Widget>[
        Expanded(
          child: CheckboxListTile(
            key: const Key('lifecycle-ps-export'),
            value: _flags['psExport'] ?? true,
            onChanged: widget.canWrite && !_busy
                ? (value) => setState(() => _flags['psExport'] = value ?? false)
                : null,
            title: Text(_t('Export offered before purge', 'صفائی سے پہلے ایکسپورٹ پیش کی گئی')),
            dense: true,
          ),
        ),
        const SizedBox(width: 8),
        _button('lifecycle-ps-save', _t('Schedule purge', 'صفائی شیڈول کریں'), () {
          final op = _opId('lifecycle-ps-save');
          _perform(
            () => widget.repository.schedulePurge(
              operationId: op,
              dataClass: _ctl('psClass').text.trim().isEmpty ? 'certificates' : _ctl('psClass').text,
              reason: _ctl('psReason').text,
              exportOffered: _flags['psExport'] ?? true,
            ),
            'Purge scheduled. It needs a second-person approval and runs only when due.',
            'صفائی شیڈول ہو گئی۔ اسے دوسرے شخص کی منظوری درکار ہے اور یہ مقررہ وقت پر ہی چلے گی۔',
          ).then((_) {
            if (_actionError == null) _ops.remove('lifecycle-ps-save');
          });
        }),
      ]),
    ]);
  }
}
