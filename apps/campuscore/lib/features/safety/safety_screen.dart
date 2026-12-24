import 'package:material_ui/material_ui.dart';

import 'safety_models.dart';
import 'safety_repository.dart';

/// Restricted safety and wellbeing screen (FAM-13: N-03 incident register,
/// N-04 child-protection workflow, N-05 counsellor workspace, N-06 health room).
///
/// Each section is shown only with its own read permission and its forms only
/// with the matching write permission. Changes queue offline under a stable
/// operation id and replay on retry. Access to restricted sections is logged by
/// the server on every read.
class SafetyScreen extends StatefulWidget {
  const SafetyScreen({
    super.key,
    required this.repository,
    this.canIncidents = true,
    this.canIncidentsWrite = true,
    this.canProtection = true,
    this.canProtectionWrite = true,
    this.canCounselling = true,
    this.canCounsellingWrite = true,
    this.canHealth = true,
    this.canHealthWrite = true,
    this.forceUrdu,
  });

  final SafetyRepository repository;
  final bool canIncidents;
  final bool canIncidentsWrite;
  final bool canProtection;
  final bool canProtectionWrite;
  final bool canCounselling;
  final bool canCounsellingWrite;
  final bool canHealth;
  final bool canHealthWrite;
  final bool? forceUrdu;

  @override
  State<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends State<SafetyScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  SafetyOverview _overview = const SafetyOverview();
  bool _parentNotice = false;
  bool _healthConsentGranted = true;
  bool _visitNotify = false;
  bool _medNotify = false;

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const Map<String, String> _defaults = <String, String>{
    'incKind': 'injury',
    'incSeverity': 'low',
    'caseSeverity': 'high',
    'stepKind': 'report',
    'csRisk': 'low',
    'hrKind': 'immunisation',
    'csDate': '2027-03-10',
  };

  static const List<String> _fieldNames = <String>[
    'incTitle', 'incDescription', 'incStudent', 'incKind', 'incSeverity',
    'incFollowId', 'incFollowNote',
    'caseStudent', 'caseConcern', 'caseLead', 'caseSeverity',
    'stepCase', 'stepKind', 'stepNote', 'stepTitle',
    'csStudent', 'csDate', 'csNotes', 'csRisk', 'csReferral',
    'hcStudent', 'hcGuardian', 'hcNote',
    'hvStudent', 'hvComplaint', 'hvCare',
    'hmStudent', 'hmMedicine', 'hmDose',
    'hrStudent', 'hrKind', 'hrLabel', 'hrDue',
    'cardStudent', 'cardBlood', 'cardAllergies', 'cardContact',
    'obCondition', 'obCases', 'obNote',
  ];

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on SafetyRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Safety records did not load. Check the connection and try again.', 'حفاظتی ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    SafetyFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) {
      _ops.clear();
      await _load(silent: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued safety changes synced.', 'قطار میں موجود حفاظتی تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final safetyError = error is SafetyRepositoryException ? error : null;
    setState(() {
      if (safetyError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = safetyError?.message ?? _t(context, 'The safety action failed. Try again.', 'حفاظتی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = safetyError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  int _number(String name, {int fallback = 0}) {
    final raw = _ctl(name).text.trim();
    if (raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || value < 0) {
      throw const SafetyRepositoryException('invalid_request', 'Enter a whole number.');
    }
    return value;
  }

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _check(String key, String label, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
        key: Key(key),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (next) => setState(() => onChanged(next ?? false)),
        title: Text(label),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  Widget _incidents(BuildContext context) {
    return _section(_t(context, 'Incident register', 'واقعات کا رجسٹر'), <Widget>[
      if (_overview.incidents.isEmpty) Text(_t(context, 'No incidents recorded yet.', 'ابھی کوئی واقعہ درج نہیں۔')),
      for (final incident in _overview.incidents)
        Card(
          key: Key('safety-incident-card-${incident.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${incident.title} · ${incident.kind} · ${incident.severity} · ${incident.status}'),
                Text(incident.description),
                for (final follow in incident.followUps) Text('· ${follow.note} (${follow.status}${follow.parentNotice ? ', parent notified' : ''})'),
                if (incident.parentNotified) Text(_t(context, 'Parent notice sent', 'والدین کو اطلاع بھیج دی گئی')),
              ],
            ),
          ),
        ),
      if (widget.canIncidentsWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record incident', 'واقعہ درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-inc-title', 'incTitle', _t(context, 'Title', 'عنوان'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-inc-kind', 'incKind', _t(context, 'Kind (injury/discipline/other)', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-inc-severity', 'incSeverity', _t(context, 'Severity (low/medium/high)', 'شدت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-inc-student', 'incStudent', _t(context, 'Student id (optional)', 'طالب علم آئی ڈی (اختیاری)'))),
        ]),
        _field('safety-inc-description', 'incDescription', _t(context, 'Description', 'تفصیل')),
        FilledButton(
          key: const Key('safety-incident-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-incident');
                      await widget.repository.recordIncident(
                        operationId: op,
                        title: _ctl('incTitle').text.trim(),
                        description: _ctl('incDescription').text.trim(),
                        kind: _ctl('incKind').text.trim(),
                        severity: _ctl('incSeverity').text.trim(),
                        studentId: _ctl('incStudent').text.trim(),
                      );
                      _ops.remove('safety-incident');
                    },
                    'Incident recorded.',
                    'واقعہ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Record incident', 'واقعہ درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add follow-up', 'پیروی شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-follow-id', 'incFollowId', _t(context, 'Incident id', 'واقعہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-follow-note', 'incFollowNote', _t(context, 'Follow-up note', 'پیروی نوٹ'))),
        ]),
        _check('safety-follow-parent', _t(context, 'Send minimal parent notice', 'والدین کو مختصر اطلاع بھیجیں'), _parentNotice, (v) => _parentNotice = v),
        FilledButton(
          key: const Key('safety-followup-run'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-followup');
                      await widget.repository.addIncidentFollowUp(
                        incidentId: _ctl('incFollowId').text.trim(),
                        operationId: op,
                        note: _ctl('incFollowNote').text.trim(),
                        parentNotice: _parentNotice,
                      );
                      _ops.remove('safety-followup');
                      _parentNotice = false;
                    },
                    'Follow-up added.',
                    'پیروی شامل ہو گئی۔',
                  ),
          child: Text(_t(context, 'Add follow-up', 'پیروی شامل کریں')),
        ),
      ],
    ]);
  }

  Widget _protection(BuildContext context) {
    return _section(_t(context, 'Child-protection cases (restricted)', 'بچوں کے تحفظ کے مقدمات (محدود)'), <Widget>[
      if (_overview.protectionCases.isEmpty) Text(_t(context, 'No protection cases yet.', 'ابھی کوئی تحفظ کا مقدمہ نہیں۔')),
      for (final item in _overview.protectionCases)
        Card(
          key: Key('safety-case-card-${item.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${item.studentId} · ${item.severity} · ${item.status} · ${_t(context, 'lead', 'لیڈ')}: ${item.safeguardingLead}'),
                Text(item.concern),
                for (final step in item.steps) Text('· ${step.kind}: ${step.note}'),
                for (final evidence in item.evidence) Text('· ${_t(context, 'evidence', 'ثبوت')}: ${evidence.title}'),
              ],
            ),
          ),
        ),
      if (widget.canProtectionWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Open protection case', 'تحفظ کا مقدمہ کھولیں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-case-student', 'caseStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-case-lead', 'caseLead', _t(context, 'Safeguarding lead', 'سیف گارڈنگ لیڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-case-severity', 'caseSeverity', _t(context, 'Severity (low/medium/high)', 'شدت'))),
        ]),
        _field('safety-case-concern', 'caseConcern', _t(context, 'Concern', 'تشویش')),
        FilledButton(
          key: const Key('safety-case-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-case');
                      await widget.repository.openProtectionCase(
                        operationId: op,
                        studentId: _ctl('caseStudent').text.trim(),
                        concern: _ctl('caseConcern').text.trim(),
                        severity: _ctl('caseSeverity').text.trim(),
                        safeguardingLead: _ctl('caseLead').text.trim(),
                      );
                      _ops.remove('safety-case');
                    },
                    'Protection case opened.',
                    'تحفظ کا مقدمہ کھل گیا۔',
                  ),
          child: Text(_t(context, 'Open case', 'مقدمہ کھولیں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add case step or evidence', 'مقدمہ قدم یا ثبوت شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-step-case', 'stepCase', _t(context, 'Case id', 'مقدمہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-step-kind', 'stepKind', _t(context, 'Kind (report/contact/evidence/close)', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-step-title', 'stepTitle', _t(context, 'Evidence title (optional)', 'ثبوت کا عنوان (اختیاری)'))),
        ]),
        _field('safety-step-note', 'stepNote', _t(context, 'Note', 'نوٹ')),
        FilledButton(
          key: const Key('safety-step-run'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-step');
                      await widget.repository.addProtectionStep(
                        caseId: _ctl('stepCase').text.trim(),
                        operationId: op,
                        kind: _ctl('stepKind').text.trim(),
                        note: _ctl('stepNote').text.trim(),
                        title: _ctl('stepTitle').text.trim(),
                      );
                      _ops.remove('safety-step');
                    },
                    'Case step added.',
                    'مقدمہ کا قدم شامل ہو گیا۔',
                  ),
          child: Text(_t(context, 'Add step', 'قدم شامل کریں')),
        ),
      ],
    ]);
  }

  Widget _counselling(BuildContext context) {
    return _section(_t(context, 'Counsellor workspace (confidential)', 'کونسلر ورک اسپیس (خفیہ)'), <Widget>[
      if (_overview.counsellingSessions.isEmpty) Text(_t(context, 'No counselling sessions yet.', 'ابھی کوئی کونسلنگ سیشن نہیں۔')),
      for (final session in _overview.counsellingSessions)
        Card(
          key: Key('safety-session-card-${session.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${session.studentId} · ${session.sessionAt} · ${tRisk(context, session.riskLevel)} · ${session.counsellor}'),
                Text(session.notes),
                if (session.referral.isNotEmpty) Text('${_t(context, 'Referral', 'حوالہ')}: ${session.referral}'),
              ],
            ),
          ),
        ),
      if (widget.canCounsellingWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record session', 'سیشن درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-cs-student', 'csStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-cs-date', 'csDate', _t(context, 'Session date', 'سیشن کی تاریخ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-cs-risk', 'csRisk', _t(context, 'Risk (low/medium/high)', 'خطرہ'))),
        ]),
        _field('safety-cs-notes', 'csNotes', _t(context, 'Session notes', 'سیشن نوٹس')),
        _field('safety-cs-referral', 'csReferral', _t(context, 'Referral (optional)', 'حوالہ (اختیاری)')),
        FilledButton(
          key: const Key('safety-counselling-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-counselling');
                      await widget.repository.recordCounsellingSession(
                        operationId: op,
                        studentId: _ctl('csStudent').text.trim(),
                        sessionAt: _ctl('csDate').text.trim(),
                        notes: _ctl('csNotes').text.trim(),
                        riskLevel: _ctl('csRisk').text.trim(),
                        referral: _ctl('csReferral').text.trim(),
                      );
                      _ops.remove('safety-counselling');
                    },
                    'Counselling session recorded.',
                    'کونسلنگ سیشن درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Record session', 'سیشن درج کریں')),
        ),
      ],
    ]);
  }

  String tRisk(BuildContext context, String value) => _t(context, value, value);

  Widget _health(BuildContext context) {
    return _section(_t(context, 'Health room (consent-based)', 'ہیلتھ روم (رضامت کی بنیاد پر)'), <Widget>[
      if (_overview.healthConsents.isEmpty) Text(_t(context, 'No health consent records yet.', 'ابھی کوئی صحت کی رضامندی کا ریکارڈ نہیں۔')),
      for (final consent in _overview.healthConsents)
        Text('${consent.studentId} · ${_t(context, 'guardian', 'سرپرست')}: ${consent.guardianId} · ${consent.granted ? _t(context, 'consent given', 'رضامت دی گئی') : _t(context, 'consent withdrawn', 'رضامت واپس')}'),
      if (_overview.healthVisits.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Health visits', 'ہیلتھ روم کے وزٹ'), style: Theme.of(context).textTheme.titleSmall),
        for (final visit in _overview.healthVisits) Text('${visit.studentId} · ${visit.complaint} · ${visit.care}'),
      ],
      if (_overview.healthMedications.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Medication log', 'دوا کا ریکارڈ'), style: Theme.of(context).textTheme.titleSmall),
        for (final med in _overview.healthMedications) Text('${med.studentId} · ${med.medicine} · ${med.dose}'),
      ],
      if (_overview.healthReminders.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Immunisation and checkup reminders', 'ویکسین اور چیک اپ یاد دہانیاں'), style: Theme.of(context).textTheme.titleSmall),
        for (final reminder in _overview.healthReminders) Text('${reminder.studentId} · ${reminder.label} · ${reminder.dueAt}'),
      ],
      if (_overview.healthCards.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Emergency cards (consented students)', 'ایمرجنسی کارڈ (رضامت والے طلبہ)'), style: Theme.of(context).textTheme.titleSmall),
        for (final card in _overview.healthCards) Text('${card.studentId} · ${card.bloodGroup} · ${card.allergies} · ${card.emergencyContact}'),
      ],
      if (_overview.outbreaks.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Outbreak flags', 'وبا کے اشارے'), style: Theme.of(context).textTheme.titleSmall),
        for (final flag in _overview.outbreaks) Text('${flag.condition} · ${flag.cases} ${_t(context, 'cases', 'کیسز')}'),
      ],
      if (widget.canHealthWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Guardian consent', 'سرپرست کی رضامندی'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-hc-student', 'hcStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hc-guardian', 'hcGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hc-note', 'hcNote', _t(context, 'Note (optional)', 'نوٹ (اختیاری)'))),
        ]),
        _check('safety-hc-granted', _t(context, 'Guardian grants consent', 'سرپرست رضامندی دیتا ہے'), _healthConsentGranted, (v) => _healthConsentGranted = v),
        FilledButton(
          key: const Key('safety-consent-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-consent');
                      await widget.repository.recordHealthConsent(
                        operationId: op,
                        studentId: _ctl('hcStudent').text.trim(),
                        guardianId: _ctl('hcGuardian').text.trim(),
                        granted: _healthConsentGranted,
                        note: _ctl('hcNote').text.trim(),
                      );
                      _ops.remove('safety-consent');
                    },
                    'Health consent recorded.',
                    'صحت کی رضامندی درج ہو گئی۔',
                  ),
          child: Text(_t(context, 'Record consent', 'رضامندی درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Health visit', 'ہیلتھ روم وزٹ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-hv-student', 'hvStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hv-complaint', 'hvComplaint', _t(context, 'Complaint', 'شکایت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hv-care', 'hvCare', _t(context, 'Care given', 'کی گئی دیکھ بھال'))),
        ]),
        _check('safety-hv-notify', _t(context, 'Guardian notified', 'سرپرست کو اطلاع دی گئی'), _visitNotify, (v) => _visitNotify = v),
        FilledButton(
          key: const Key('safety-visit-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-visit');
                      await widget.repository.recordHealthVisit(
                        operationId: op,
                        studentId: _ctl('hvStudent').text.trim(),
                        complaint: _ctl('hvComplaint').text.trim(),
                        care: _ctl('hvCare').text.trim(),
                        guardianNotified: _visitNotify,
                      );
                      _ops.remove('safety-visit');
                      _visitNotify = false;
                    },
                    'Health visit logged.',
                    'ہیلتھ روم وزٹ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Log visit', 'وزٹ درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Medication at school', 'اسکول میں دوا'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-hm-student', 'hmStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hm-medicine', 'hmMedicine', _t(context, 'Medicine', 'دوا'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hm-dose', 'hmDose', _t(context, 'Dose', 'خوراک'))),
        ]),
        _check('safety-hm-notify', _t(context, 'Guardian notified', 'سرپرست کو اطلاع دی گئی'), _medNotify, (v) => _medNotify = v),
        FilledButton(
          key: const Key('safety-med-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-med');
                      await widget.repository.recordMedication(
                        operationId: op,
                        studentId: _ctl('hmStudent').text.trim(),
                        medicine: _ctl('hmMedicine').text.trim(),
                        dose: _ctl('hmDose').text.trim(),
                        guardianNotified: _medNotify,
                      );
                      _ops.remove('safety-med');
                      _medNotify = false;
                    },
                    'Medication logged.',
                    'دوا کا ریکارڈ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Log medication', 'دوا درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Immunisation and checkup reminder', 'ویکسین اور چیک اپ یاد دہانی'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-hr-student', 'hrStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hr-kind', 'hrKind', _t(context, 'Kind (immunisation/checkup)', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hr-label', 'hrLabel', _t(context, 'Label', 'عنوان'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-hr-due', 'hrDue', _t(context, 'Due date', 'تاریخ'))),
        ]),
        FilledButton(
          key: const Key('safety-reminder-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-reminder');
                      await widget.repository.addHealthReminder(
                        operationId: op,
                        studentId: _ctl('hrStudent').text.trim(),
                        kind: _ctl('hrKind').text.trim(),
                        label: _ctl('hrLabel').text.trim(),
                        dueAt: _ctl('hrDue').text.trim(),
                      );
                      _ops.remove('safety-reminder');
                    },
                    'Health reminder saved.',
                    'صحت کی یاد دہانی محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save reminder', 'یاد دہانی محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Emergency medical card', 'ایمرجنسی میڈیکل کارڈ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-card-student', 'cardStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-card-blood', 'cardBlood', _t(context, 'Blood group', 'بلڈ گروپ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-card-allergies', 'cardAllergies', _t(context, 'Allergies (optional)', 'الرجی (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-card-contact', 'cardContact', _t(context, 'Emergency contact', 'ایمرجنسی رابطہ'))),
        ]),
        FilledButton(
          key: const Key('safety-card-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-card');
                      await widget.repository.recordEmergencyCard(
                        operationId: op,
                        studentId: _ctl('cardStudent').text.trim(),
                        bloodGroup: _ctl('cardBlood').text.trim(),
                        allergies: _ctl('cardAllergies').text.trim(),
                        emergencyContact: _ctl('cardContact').text.trim(),
                      );
                      _ops.remove('safety-card');
                    },
                    'Emergency card saved.',
                    'ایمرجنسی کارڈ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save card', 'کارڈ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Outbreak flag', 'وبا کا اشارہ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('safety-ob-condition', 'obCondition', _t(context, 'Condition', 'بیماری'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-ob-cases', 'obCases', _t(context, 'Cases', 'کیسز'))),
          const SizedBox(width: 8),
          Expanded(child: _field('safety-ob-note', 'obNote', _t(context, 'Note (optional)', 'نوٹ (اختیاری)'))),
        ]),
        FilledButton(
          key: const Key('safety-outbreak-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('safety-outbreak');
                      await widget.repository.flagOutbreak(
                        operationId: op,
                        condition: _ctl('obCondition').text.trim(),
                        cases: _number('obCases', fallback: 1),
                        note: _ctl('obNote').text.trim(),
                      );
                      _ops.remove('safety-outbreak');
                    },
                    'Outbreak flag saved.',
                    'وبا کا اشارہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save outbreak flag', 'اشارہ محفوظ کریں')),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final canWriteAny = widget.canIncidentsWrite || widget.canProtectionWrite || widget.canCounsellingWrite || widget.canHealthWrite;
    final readOnly = !canWriteAny;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to safety records.', 'آپ کو حفاظتی ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('safety-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('safety-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('safety-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (widget.canIncidents) _incidents(context),
                        if (widget.canProtection) _protection(context),
                        if (widget.canCounselling) _counselling(context),
                        if (widget.canHealth) _health(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Safety and wellbeing', 'حفاظت اور بہبود'),
                      key: const Key('safety-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('safety-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (readOnly)
                _banner('safety-read-only', _t(context, 'Read-only: your role can view safety records but not change them.', 'صرف پڑھنے کے لیے: آپ کا کردار حفاظتی ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('safety-pending-banner', _t(context, '$_pendingCount safety change(s) queued offline. Retry uses the same operation id.', '$_pendingCount حفاظتی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('safety-notice', _notice!),
              if (_actionError != null) _banner('safety-action-error', _actionError!, error: true),
              if (_conflict) _banner('safety-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}
