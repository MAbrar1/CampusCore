import 'package:material_ui/material_ui.dart';

import 'principal_models.dart';
import 'principal_repository.dart';

/// Principal and owner dashboards (FAM-15: P-01, P-03, P-06, P-07).
///
/// Shows dashboard figures with freshness, definitions and source tables, the
/// principal daily console, the early-risk radar and anomaly alerts. Every
/// figure says when it was refreshed and is marked stale or cached when it is
/// not live. Changes queue offline under a stable operation id and replay on
/// retry. Risks and anomaly reviews are append-only on the server.
class PrincipalScreen extends StatefulWidget {
  const PrincipalScreen({super.key, required this.repository, this.canWrite = true, this.forceUrdu});

  final PrincipalRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<PrincipalScreen> createState() => _PrincipalScreenState();
}

class _PrincipalScreenState extends State<PrincipalScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _actionError;
  bool _conflict = false;
  bool _cached = false;
  int _pendingCount = 0;
  String? _openMetric;
  bool _ownerCall = false;
  PrincipalOverview _overview = const PrincipalOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'mKey', 'mLabel', 'mValue', 'mUnit', 'mDate', 'mDefinition', 'mSources',
    'aClass', 'aReason',
    'rCategory', 'rTitle', 'rReason', 'rAction', 'rScore', 'rFactors', 'rSubjectType', 'rSubjectId',
    'resId', 'resNote',
    'anKind', 'anObserved', 'anBaseline', 'anThreshold', 'anSubject', 'anDetail',
    'rvId', 'rvDecision', 'rvNote',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final today = '${now.year}-${two(now.month)}-${two(now.day)}';
    final defaults = <String, String>{
      'mUnit': 'percent', 'mDate': today,
      'rCategory': 'repeated_absence', 'rSubjectType': 'student', 'rScore': '50',
      'anKind': 'unusual_cash', 'anThreshold': '20',
      'rvDecision': 'acknowledged',
    };
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: defaults[name] ?? ''),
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
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
      });
    } on PrincipalRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline and no saved snapshot is available. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ اسنیپ شاٹ موجود نہیں۔ دوبارہ کوشش کریں۔')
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
        _error = _t(context, 'Dashboard figures did not load. Check the connection and try again.', 'ڈیش بورڈ کے اعداد لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔');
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
    PrincipalFlushResult result;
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
        _notice = _t(context, 'Queued dashboard changes synced.', 'قطار میں موجود ڈیش بورڈ تبدیلیاں مطابقت پذیر ہو گئیں۔');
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
    final dashError = error is PrincipalRepositoryException ? error : null;
    setState(() {
      if (dashError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = dashError?.message ?? _t(context, 'The dashboard action failed. Try again.', 'ڈیش بورڈ کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = dashError?.isRuleConflict ?? false;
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

  String _valueLabel(BuildContext context, PrincipalMetric metric) {
    switch (metric.unit) {
      case 'percent':
        return '${metric.value}%';
      case 'minor_units':
        return '${metric.value} ${_t(context, 'minor units', 'چھوٹی اکائیاں')}';
      default:
        return '${metric.value}';
    }
  }

  Widget _metricsSection(BuildContext context) {
    return _section(_t(context, 'Live dashboard', 'لائیو ڈیش بورڈ'), <Widget>[
      if (_overview.metrics.isEmpty) Text(_t(context, 'No dashboard metrics recorded yet.', 'ابھی کوئی ڈیش بورڈ اعداد درج نہیں۔')),
      Text(
        _overview.healthBasis.isEmpty
            ? _t(context, 'School health score: no basis figures yet.', 'اسکول ہیلتھ اسکور: ابھی بنیادی اعداد نہیں۔')
            : _t(
                context,
                'School health score: ${_overview.healthScore} / 100 (basis: ${_overview.healthBasis.join(', ')})',
                'اسکول ہیلتھ اسکور: ${_overview.healthScore} / 100 (بنیاد: ${_overview.healthBasis.join(', ')})',
              ),
        key: const Key('principal-health'),
      ),
      const SizedBox(height: 8),
      for (final metric in _overview.metrics)
        Card(
          key: Key('principal-metric-card-${metric.key}'),
          child: InkWell(
            key: Key('principal-metric-${metric.key}'),
            onTap: () => setState(() => _openMetric = _openMetric == metric.key ? null : metric.key),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(child: Text('${metric.label} (${metric.key})')),
                      Text(_valueLabel(context, metric), key: Key('principal-metric-value-${metric.key}')),
                      const SizedBox(width: 8),
                      Text(
                        metric.stale ? _t(context, 'Stale – not live', 'پرانی – براہ راست نہیں') : _t(context, 'Fresh', 'تازہ'),
                        key: Key('principal-metric-freshness-${metric.key}'),
                      ),
                    ],
                  ),
                  Text('${_t(context, 'Last refresh', 'آخری تازگی')}: ${metric.refreshedAt}${metric.periodDate.isNotEmpty ? ' · ${metric.periodDate}' : ''}'),
                  if (_openMetric == metric.key) ...<Widget>[
                    const SizedBox(height: 6),
                    Text('${_t(context, 'Definition', 'تعریف')}: ${metric.definition}'),
                    Text('${_t(context, 'Source tables', 'ماخذ ٹیبلز')}: ${metric.sourceTables.join(', ')}'),
                  ],
                ],
              ),
            ),
          ),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record metric snapshot', 'میٹرک اسنیپ شاٹ درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-m-key', 'mKey', _t(context, 'Metric key', 'میٹرک کلید'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-m-label', 'mLabel', _t(context, 'Label', 'لیبل'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-m-value', 'mValue', _t(context, 'Value', 'قیمت'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('principal-m-unit', 'mUnit', _t(context, 'Unit (percent/count/minor_units)', 'اکائی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-m-date', 'mDate', _t(context, 'Period date (YYYY-MM-DD)', 'مدت تاریخ'))),
        ]),
        _field('principal-m-definition', 'mDefinition', _t(context, 'Definition (numerator, denominator, exclusions)', 'تعریف')),
        _field('principal-m-sources', 'mSources', _t(context, 'Source tables (comma separated)', 'ماخذ ٹیبلز (کوما سے الگ)')),
        FilledButton(
          key: const Key('principal-metric-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-metric');
                      await widget.repository.recordMetric(
                        operationId: op,
                        key: _ctl('mKey').text.trim(),
                        label: _ctl('mLabel').text.trim(),
                        value: int.tryParse(_ctl('mValue').text.trim()) ?? 0,
                        unit: _ctl('mUnit').text.trim(),
                        periodDate: _ctl('mDate').text.trim(),
                        definition: _ctl('mDefinition').text.trim(),
                        sourceTables: _ctl('mSources').text.split(','),
                      );
                      _ops.remove('principal-metric');
                    },
                    'Metric snapshot recorded.',
                    'میٹرک اسنیپ شاٹ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Record metric', 'میٹرک درج کریں')),
        ),
      ],
    ]);
  }

  Widget _consoleSection(BuildContext context) {
    return _section(_t(context, 'Principal console today', 'آج کا پرنسپل کنسول'), <Widget>[
      if (_overview.attentionClasses.isEmpty) Text(_t(context, 'No classes need attention right now.', 'اس وقت کسی کلاس پر توجہ درکار نہیں۔')),
      for (final item in _overview.attentionClasses)
        Text('· ${item.className}: ${item.reason} (${item.by})', key: Key('principal-attention-${item.id}')),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add a class that needs attention', 'توجہ طلب کلاس شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-a-class', 'aClass', _t(context, 'Class name', 'کلاس کا نام'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-a-reason', 'aReason', _t(context, 'Reason', 'وجہ'))),
        ]),
        FilledButton(
          key: const Key('principal-attention-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-attention');
                      await widget.repository.addAttention(
                        operationId: op,
                        className: _ctl('aClass').text.trim(),
                        reason: _ctl('aReason').text.trim(),
                      );
                      _ops.remove('principal-attention');
                    },
                    'Class added to the console.',
                    'کلاس کنسول میں شامل ہو گئی۔',
                  ),
          child: Text(_t(context, 'Add class', 'کلاس شامل کریں')),
        ),
      ],
    ]);
  }

  Widget _riskCard(BuildContext context, PrincipalRisk risk, {bool callList = false}) {
    return Card(
      key: Key('${callList ? 'principal-call' : 'principal-risk'}-${risk.id}'),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('${risk.title} · ${risk.category} · ${_t(context, 'score', 'اسکور')} ${risk.score} · ${risk.status}'),
            Text(risk.reason),
            Text('${_t(context, 'Suggested action', 'تجویز کردہ کارروائی')}: ${risk.suggestedAction}'),
            if (risk.factors.isNotEmpty) Text('${_t(context, 'Factors', 'عوامل')}: ${risk.factors.join('; ')}'),
            for (final event in risk.events) Text('· ${event.decision}: ${event.note} (${event.by})'),
          ],
        ),
      ),
    );
  }

  Widget _riskSection(BuildContext context) {
    return _section(_t(context, 'Early-risk radar', 'ابتدائی خطرے کا ریڈار'), <Widget>[
      if (_overview.risks.isEmpty) Text(_t(context, 'No early risks recorded today.', 'آج کوئی ابتدائی خطرہ درج نہیں۔')),
      if (_overview.ownerCallList.isNotEmpty) ...<Widget>[
        Text(_t(context, 'Owner ten-call list (top 10 by score)', 'مالک کی دس کالوں کی فہرست (اسکور کے مطابق پہلی 10)'), style: Theme.of(context).textTheme.titleSmall),
        for (final risk in _overview.ownerCallList) _riskCard(context, risk, callList: true),
        const Divider(),
      ],
      for (final risk in _overview.risks) _riskCard(context, risk),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Raise a risk item', 'خطرے کا آئٹم درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-r-category', 'rCategory', _t(context, 'Category', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-r-title', 'rTitle', _t(context, 'Title', 'عنوان'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-r-score', 'rScore', _t(context, 'Score 0-100', 'اسکور 0-100'))),
        ]),
        _field('principal-r-reason', 'rReason', _t(context, 'Reason', 'وجہ')),
        _field('principal-r-action', 'rAction', _t(context, 'Suggested action', 'تجویز کردہ کارروائی')),
        _field('principal-r-factors', 'rFactors', _t(context, 'Factors (comma separated)', 'عوامل (کوما سے الگ)')),
        Row(children: <Widget>[
          Expanded(child: _field('principal-r-subject-type', 'rSubjectType', _t(context, 'Subject type (optional)', 'فریق قسم'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-r-subject-id', 'rSubjectId', _t(context, 'Subject id (optional)', 'فریق آئی ڈی'))),
        ]),
        _check('principal-r-owner-call', _t(context, 'Add to the owner ten-call list', 'مالک کی دس کالوں کی فہرست میں شامل کریں'), _ownerCall, (v) => _ownerCall = v),
        FilledButton(
          key: const Key('principal-risk-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-risk');
                      await widget.repository.createRisk(
                        operationId: op,
                        category: _ctl('rCategory').text.trim(),
                        title: _ctl('rTitle').text.trim(),
                        reason: _ctl('rReason').text.trim(),
                        suggestedAction: _ctl('rAction').text.trim(),
                        score: int.tryParse(_ctl('rScore').text.trim()) ?? 0,
                        factors: _ctl('rFactors').text.split(','),
                        subjectType: _ctl('rSubjectType').text.trim(),
                        subjectId: _ctl('rSubjectId').text.trim(),
                        ownerCall: _ownerCall,
                      );
                      _ops.remove('principal-risk');
                      _ownerCall = false;
                    },
                    'Risk item added.',
                    'خطرے کا آئٹم شامل ہو گیا۔',
                  ),
          child: Text(_t(context, 'Raise risk', 'خطرہ درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Resolve a risk item', 'خطرے کا آئٹم حل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-resolve-id', 'resId', _t(context, 'Risk id', 'خطرے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-resolve-note', 'resNote', _t(context, 'Resolution note', 'حل کا نوٹ'))),
        ]),
        FilledButton(
          key: const Key('principal-risk-resolve-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-resolve');
                      await widget.repository.resolveRisk(
                        operationId: op,
                        riskId: _ctl('resId').text.trim(),
                        note: _ctl('resNote').text.trim(),
                      );
                      _ops.remove('principal-resolve');
                    },
                    'Risk item resolved.',
                    'خطرے کا آئٹم حل ہو گیا۔',
                  ),
          child: Text(_t(context, 'Resolve risk', 'خطرہ حل کریں')),
        ),
      ],
    ]);
  }

  Widget _anomalySection(BuildContext context) {
    return _section(_t(context, 'Anomaly alerts', 'بے ضابطگی کے انتباہات'), <Widget>[
      if (_overview.anomalies.isEmpty) Text(_t(context, 'No anomaly alerts raised.', 'کوئی انتباہ نہیں اٹھا۔')),
      for (final anomaly in _overview.anomalies)
        Card(
          key: Key('principal-anomaly-${anomaly.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${anomaly.kind} · ${_t(context, 'score', 'اسکور')} ${anomaly.score} · ${anomaly.status}'),
                Text(anomaly.explanation),
                if (anomaly.subjectRef.isNotEmpty) Text('${_t(context, 'Reference', 'حوالہ')}: ${anomaly.subjectRef}'),
                for (final review in anomaly.reviews) Text('· ${review.decision}: ${review.note} (${review.by})'),
              ],
            ),
          ),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Check a figure against its baseline', 'اعداد کا بنیادی تعداد سے موازنہ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-an-kind', 'anKind', _t(context, 'Kind', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-an-observed', 'anObserved', _t(context, 'Observed', 'مشاہدہ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-an-baseline', 'anBaseline', _t(context, 'Baseline', 'بنیاد'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-an-threshold', 'anThreshold', _t(context, 'Threshold %', 'حد %'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('principal-an-subject', 'anSubject', _t(context, 'Reference (optional)', 'حوالہ (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('principal-an-detail', 'anDetail', _t(context, 'Detail (optional)', 'تفصیل (اختیاری)'))),
        ]),
        FilledButton(
          key: const Key('principal-anomaly-detect-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-anomaly');
                      await widget.repository.detectAnomaly(
                        operationId: op,
                        kind: _ctl('anKind').text.trim(),
                        observed: int.tryParse(_ctl('anObserved').text.trim()) ?? 0,
                        baseline: int.tryParse(_ctl('anBaseline').text.trim()) ?? 0,
                        thresholdPercent: int.tryParse(_ctl('anThreshold').text.trim()) ?? 0,
                        subjectRef: _ctl('anSubject').text.trim(),
                        detail: _ctl('anDetail').text.trim(),
                      );
                      _ops.remove('principal-anomaly');
                    },
                    'Anomaly alert raised.',
                    'بے ضابطگی کا انتباہ اٹھ گیا۔',
                  ),
          child: Text(_t(context, 'Run check', 'جانچ چلائیں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Review an alert', 'انتباہ کا جائزہ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('principal-review-id', 'rvId', _t(context, 'Alert id', 'انتباہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('principal-review-decision', 'rvDecision', _t(context, 'Decision (acknowledged/dismissed)', 'فیصلہ'))),
        ]),
        _field('principal-review-note', 'rvNote', _t(context, 'Review note', 'جائزے کا نوٹ')),
        FilledButton(
          key: const Key('principal-anomaly-review-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('principal-review');
                      await widget.repository.reviewAnomaly(
                        operationId: op,
                        anomalyId: _ctl('rvId').text.trim(),
                        decision: _ctl('rvDecision').text.trim(),
                        note: _ctl('rvNote').text.trim(),
                      );
                      _ops.remove('principal-review');
                    },
                    'Alert review saved.',
                    'انتباہ کا جائزہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save review', 'جائزہ محفوظ کریں')),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _t(context, 'Principal dashboard', 'پرنسپل ڈیش بورڈ'),
                  key: const Key('principal-title'),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              OutlinedButton(
                key: const Key('principal-sync'),
                onPressed: _busy || _loading ? null : _sync,
                child: Text('${_t(context, 'Sync', 'مطابقت')} ($_pendingCount)'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_pendingCount > 0)
            _banner(
              'principal-pending',
              _t(
                context,
                '$_pendingCount change(s) queued offline. Retry uses the same operation id.',
                '$_pendingCount تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرتی ہے۔',
              ),
            ),
          if (_cached && !_loading && _error == null)
            _banner(
              'principal-cached',
              _t(
                context,
                'Showing the saved offline snapshot${_overview.generatedAt.isEmpty ? '' : ' from ${_overview.generatedAt}'}. It is not live.',
                'محفوظ آف لائن اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں۔',
              ),
            ),
          if (!widget.canWrite && !_loading && _error == null)
            _banner(
              'principal-read-only',
              _t(context, 'Read-only: your role can view the dashboard but not change it.', 'صرف پڑھنے کی اجازت: آپ کا کردار ڈیش بورڈ دیکھ سکتا ہے، بدل نہیں سکتا۔'),
            ),
          if (_overview.staleMetrics > 0 && !_loading && _error == null)
            _banner(
              'principal-stale',
              _t(
                context,
                '${_overview.staleMetrics} figure(s) are stale. Refresh the source before you rely on them.',
                '${_overview.staleMetrics} اعداد پرانے ہیں۔ بھروسے سے پہلے ماخذ تازہ کریں۔',
              ),
            ),
          if (_actionError != null) _banner('principal-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'principal-conflict',
              _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'),
              error: true,
            ),
          if (_notice != null) _banner('principal-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('principal-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('principal-retry'),
                      onPressed: _busy ? null : () => _load(),
                      child: Text(_t(context, 'Retry', 'دوبارہ کوشش')),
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
                    _metricsSection(context),
                    _consoleSection(context),
                    _riskSection(context),
                    _anomalySection(context),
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
}
