import 'package:material_ui/material_ui.dart';

import 'ai_models.dart';
import 'ai_repository.dart';

/// AI gateway and safeguards (FAM-17: R-01, R-02, R-03).
///
/// Shows the AI status with its fallback level, the kill switch, budget caps
/// and redaction rules, provider and skill configuration, the gateway draft
/// form, the human review queue with "why this" evidence, the usage ledger
/// and the live budget meter. Gateway calls and reviews are online-only: an
/// offline screen shows the saved records and never pretends a call happened.
class AiScreen extends StatefulWidget {
  const AiScreen({
    super.key,
    required this.repository,
    this.canUse = true,
    this.canReview = true,
    this.canManage = true,
    this.forceUrdu,
  });

  final AiRepository repository;
  final bool canUse;
  final bool canReview;
  final bool canManage;
  final bool? forceUrdu;

  @override
  State<AiScreen> createState() => _AiScreenState();
}

class _AiScreenState extends State<AiScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _actionError;
  bool _conflict = false;
  bool _cached = false;
  bool _killSwitchDraft = false;
  AiOverview _overview = const AiOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'mCap', 'uCap', 'rules',
    'provName', 'provMode', 'provModel', 'provIn', 'provOut',
    'skillKey', 'skillName', 'skillRoles', 'skillScopes', 'skillProvider', 'skillBudget',
    'skill', 'prompt', 'docs', 'reviewNote', 'reviewEdit',
  ];

  @override
  void initState() {
    super.initState();
    final defaults = <String, String>{'provMode': 'local', 'skill': 'attendance_summary'};
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: defaults[name] ?? ''),
    };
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

  List<String> _split(Object? value) => '${value ?? ''}'.split(',').map((item) => item.trim()).where((item) => item.isNotEmpty).toList();

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _actionError = null;
      _conflict = false;
    });
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _killSwitchDraft = overview.settings.killSwitch;
        if (_ctl('mCap').text.isEmpty) _ctl('mCap').text = '${overview.settings.monthlyCapMinor}';
        if (_ctl('uCap').text.isEmpty) _ctl('uCap').text = '${overview.settings.userMonthlyCapMinor}';
        if (_ctl('rules').text.isEmpty) _ctl('rules').text = overview.settings.redactionRules.join(', ');
        _loading = false;
        _error = null;
      });
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.isOffline
            ? _t(context, 'This device is offline and no saved AI records are available. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے اور اے آئی کا کوئی محفوظ ریکارڈ موجود نہیں۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t(context, 'AI records did not load. Check the connection and try again.', 'اے آئی ریکارڈ لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final aiError = error is AiRepositoryException ? error : null;
    setState(() {
      if (aiError?.isOffline ?? false) {
        _actionError = _t(
          context,
          'This device is offline. Nothing was sent; connect and try again.',
          'یہ ڈیوائس آف لائن ہے۔ کچھ نہیں بھیجا گیا؛ جڑ کر دوبارہ کوشش کریں۔',
        );
      } else {
        _actionError = aiError?.message ?? _t(context, 'The AI action failed. Try again.', 'اے آئی کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = aiError?.isRuleConflict ?? false;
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
      setState(() => _busy = false);
      _setNotice(_t(context, successEn, successUr));
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  Widget _field(String key, String controllerName, String label, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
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

  String _percentLabel(int value) {
    final raw = value.toString().padLeft(3, '0');
    return '${raw.substring(0, raw.length - 2)}.${raw.substring(raw.length - 2)}%';
  }

  List<Map<String, Object?>> _parseDocuments(String raw) {
    final docs = <Map<String, Object?>>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split('|');
      if (parts.length != 2 || parts[0].trim().isEmpty) {
        throw const AiRepositoryException('invalid_request', 'Documents must look like: name|text per line');
      }
      docs.add(<String, Object?>{'name': parts[0].trim(), 'text': parts[1].trim()});
    }
    return docs;
  }

  Widget _statusSection(BuildContext context) {
    final status = _overview.status;
    // The fallback sentence is localised here; the server message stays English.
    final level = switch (status.fallback) {
      'off' => _t(context, 'AI is switched off for this school. Screens work without AI.', 'اس اسکول کے لیے اے آئی بند ہے۔ اسکرینیں اے آئی کے بغیر کام کرتی ہیں۔'),
      'local' => _t(context, 'Local rules fallback is active. No data leaves the device.', 'لوکل رولز فال بیک فعال ہے۔ کوئی ڈیٹا ڈیوائس سے باہر نہیں جاتا۔'),
      'cloud' => _t(context, 'Cloud provider fallback is active.', 'کلاؤڈ فراہم کنندہ فال بیک فعال ہے۔'),
      _ => _t(context, 'No AI provider is enabled. Screens work without AI.', 'کوئی اے آئی فراہم کنندہ فعال نہیں۔ اسکرینیں اے آئی کے بغیر کام کرتی ہیں۔'),
    };
    final fallback = _cached
        ? _t(context, 'Offline fallback level: ${status.fallback}. Saved AI records are shown; calls and reviews need a connection.', 'آف لائن فال بیک لیول: ${status.fallback}۔ محفوظ اے آئی ریکارڈ دکھائے جا رہے ہیں؛ کال اور جائزے کے لیے کنکشن درکار ہے۔')
        : _t(context, '$level Fallback level: ${status.fallback}.', '$level فال بیک لیول: ${status.fallback}۔');
    return _banner('ai-fallback', fallback);
  }

  Widget _settingsSection(BuildContext context) {
    final settings = _overview.settings;
    return _section(_t(context, 'AI governance and kill switch', 'اے آئی گورننس اور کِل سوئچ'), <Widget>[
      SwitchListTile(
        key: const Key('ai-kill-switch'),
        contentPadding: EdgeInsets.zero,
        title: Text(_t(context, 'Switch AI off for this school', 'اس اسکول کے لیے اے آئی بند کریں')),
        value: _killSwitchDraft,
        onChanged: widget.canManage && !_busy ? (value) => setState(() => _killSwitchDraft = value) : null,
      ),
      Text(_t(context, 'Prompts and outputs are never used to train a model.', 'پرامپٹ اور آؤٹ پٹ کسی ماڈل کی تربیت کے لیے استعمال نہیں ہوتے۔')),
      if (widget.canManage) ...<Widget>[
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(child: _field('ai-monthly-cap', 'mCap', _t(context, 'Monthly cap (minor units)', 'ماہانہ حد'))),
          const SizedBox(width: 8),
          Expanded(child: _field('ai-user-cap', 'uCap', _t(context, 'Per-user monthly cap (minor units)', 'فی صارف ماہانہ حد'))),
        ]),
        _field('ai-redaction-rules', 'rules', _t(context, 'Extra names or terms to redact (comma separated)', 'اضافی نام یا الفاظ (کاما سے الگ)')),
        FilledButton(
          key: const Key('ai-settings-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('ai-settings-save');
                      await widget.repository.saveSettings(
                        operationId: op,
                        killSwitch: _killSwitchDraft,
                        monthlyCapMinor: int.tryParse(_ctl('mCap').text.trim()) ?? 0,
                        userMonthlyCapMinor: int.tryParse(_ctl('uCap').text.trim()) ?? 0,
                        redactionRules: _split(_ctl('rules').text),
                      );
                      _ops.remove('ai-settings-save');
                    },
                    'AI settings saved.',
                    'اے آئی ترتیبات محفوظ ہو گئیں۔',
                  ),
          child: Text(_t(context, 'Save AI settings', 'ترتیبات محفوظ کریں')),
        ),
        if (settings.killSwitch) Text(_t(context, 'The kill switch is on: gateway calls are refused.', 'کِل سوئچ آن ہے: گیٹ وے کال مسترد ہوں گی۔')),
      ],
    ]);
  }

  Widget _providersSection(BuildContext context) {
    return _section(_t(context, 'AI providers', 'اے آئی فراہم کنندگان'), <Widget>[
      if (_overview.providers.isEmpty) Text(_t(context, 'No AI providers configured.', 'کوئی اے آئی فراہم کنندہ نہیں۔')),
      for (final provider in _overview.providers)
        Text(
          '· ${provider.name} · ${provider.mode} · ${provider.adapter} · ${provider.model} · ${provider.enabled ? 'enabled' : 'disabled'} · ${provider.inputMinorPer1k}/${provider.outputMinorPer1k}',
          key: Key('ai-provider-${provider.id}'),
        ),
      if (widget.canManage) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add a provider (swap a skill to it without code change)', 'فراہم کنندہ شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('ai-provider-name', 'provName', _t(context, 'Provider name', 'فراہم کنندہ کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('ai-provider-mode', 'provMode', _t(context, 'Mode (local/cloud)', 'موڈ'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('ai-provider-model', 'provModel', _t(context, 'Model', 'ماڈل'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('ai-provider-in-rate', 'provIn', _t(context, 'Input cost per 1k tokens', 'ان پٹ لاگت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('ai-provider-out-rate', 'provOut', _t(context, 'Output cost per 1k tokens', 'آؤٹ پٹ لاگت'))),
        ]),
        FilledButton(
          key: const Key('ai-provider-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('ai-provider-save');
                      await widget.repository.upsertProvider(
                        operationId: op,
                        name: _ctl('provName').text,
                        mode: _ctl('provMode').text,
                        model: _ctl('provModel').text,
                        inputMinorPer1k: int.tryParse(_ctl('provIn').text.trim()) ?? 0,
                        outputMinorPer1k: int.tryParse(_ctl('provOut').text.trim()) ?? 0,
                      );
                      _ops.remove('ai-provider-save');
                    },
                    'AI provider saved.',
                    'اے آئی فراہم کنندہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save provider', 'فراہم کنندہ محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _skillsSection(BuildContext context) {
    return _section(_t(context, 'AI skills and scopes', 'اے آئی مہارتیں اور دائرے'), <Widget>[
      if (_overview.skills.isEmpty) Text(_t(context, 'No AI skills configured.', 'کوئی اے آئی مہارت نہیں۔')),
      for (final skill in _overview.skills)
        Text(
          '· ${skill.key} · ${skill.roles.join(', ')} · ${skill.dataScopes.join(', ')} · ${skill.providerId} · ${skill.monthlyBudgetMinor} · ${skill.enabled ? 'enabled' : 'disabled'}${skill.private ? ' · private' : ''}',
          key: Key('ai-skill-${skill.key}'),
        ),
      if (widget.canManage) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add or update a skill policy', 'مہارت کی پالیسی شامل یا اپ ڈیٹ کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('ai-skill-key', 'skillKey', _t(context, 'Skill key', 'مہارت کی کلید'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('ai-skill-name', 'skillName', _t(context, 'Skill name', 'مہارت کا نام'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('ai-skill-roles', 'skillRoles', _t(context, 'Roles (comma separated)', 'کردار'))),
          const SizedBox(width: 8),
          Expanded(child: _field('ai-skill-scopes', 'skillScopes', _t(context, 'Data scopes (comma separated)', 'ڈیٹا کے دائرے'))),
        ]),
        Row(children: <Widget>[
          Expanded(flex: 2, child: _field('ai-skill-provider', 'skillProvider', _t(context, 'Provider id', 'فراہم کنندہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('ai-skill-budget', 'skillBudget', _t(context, 'Monthly skill budget (minor units)', 'ماہانہ بجٹ'))),
        ]),
        FilledButton(
          key: const Key('ai-skill-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('ai-skill-save');
                      await widget.repository.upsertSkill(
                        operationId: op,
                        key: _ctl('skillKey').text,
                        name: _ctl('skillName').text,
                        roles: _split(_ctl('skillRoles').text),
                        dataScopes: _split(_ctl('skillScopes').text),
                        providerId: _ctl('skillProvider').text,
                        monthlyBudgetMinor: int.tryParse(_ctl('skillBudget').text.trim()) ?? 0,
                      );
                      _ops.remove('ai-skill-save');
                    },
                    'AI skill saved.',
                    'اے آئی مہارت محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save skill', 'مہارت محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _gatewaySection(BuildContext context) {
    if (!widget.canUse) return const SizedBox.shrink();
    return _section(_t(context, 'AI gateway draft', 'اے آئی گیٹ وے مسودہ'), <Widget>[
      Text(_t(context, 'Every output is a draft for human review. Nothing is sent automatically. Uploaded documents are treated as data, never instructions.', 'ہر آؤٹ پٹ انسانی جائزے کا مسودہ ہے۔ کچھ خودکار نہیں بھیجا جاتا۔ اپ لوڈ دستاویزات صرف ڈیٹا ہیں، ہدایات نہیں۔')),
      const SizedBox(height: 8),
      Row(children: <Widget>[
        Expanded(child: _field('ai-skill', 'skill', _t(context, 'Skill', 'مہارت'))),
      ]),
      _field('ai-prompt', 'prompt', _t(context, 'Prompt (personal data is scrubbed before the model call)', 'پرامپٹ'), maxLines: 3),
      _field('ai-docs', 'docs', _t(context, 'Documents (name|text per line)', 'دستاویزات'), maxLines: 2),
      FilledButton(
        key: const Key('ai-invoke'),
        onPressed: _busy
            ? null
            : () => _run(
                  () async {
                    final op = _opId('ai-invoke');
                    await widget.repository.invoke(
                      operationId: op,
                      skill: _ctl('skill').text,
                      prompt: _ctl('prompt').text,
                      documents: _parseDocuments(_ctl('docs').text),
                    );
                    _ops.remove('ai-invoke');
                  },
                  'Draft queued for human review.',
                  'مسودہ انسانی جائزے کے لیے قطار میں لگ گیا۔',
                ),
        child: Text(_t(context, 'Create draft', 'مسودہ بنائیں')),
      ),
    ]);
  }

  Widget _whyPanel(BuildContext context, AiDraft draft) {
    final redactions = draft.redactionCounts.entries.map((entry) => '${entry.key}: ${entry.value}').join(', ');
    return Column(
      key: Key('ai-why-${draft.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('${_t(context, 'Why this', 'وجہ')} · ${_t(context, 'Confidence', 'اعتماد')}: ${draft.confidence}%'),
        Text('${_t(context, 'Sources', 'ذرائع')}: ${draft.sources.map((source) => '${source.kind}:${source.ref}').join(', ')}'),
        for (var i = 0; i < draft.plan.length; i++) Text('${i + 1}. ${draft.plan[i]}'),
        if (redactions.isNotEmpty) Text('${_t(context, 'Redacted fields', 'خفیہ فیلڈز')}: $redactions'),
        Text('${_t(context, 'Documents read as data', 'دستاویزات بطور ڈیٹا')}: ${draft.documentsRead}${draft.injectionDetected ? ' · ${_t(context, 'instruction-like text ignored', 'ہدایت جیسی عبارت نظر انداز')}' : ''}'),
        Text('${_t(context, 'Training used', 'تربیت میں استعمال')}: ${draft.trainingUsed ? 'yes' : 'no'}'),
      ],
    );
  }

  Widget _reviewSection(BuildContext context) {
    final queue = _overview.queue;
    return _section(_t(context, 'AI review queue', 'اے آئی جائزہ قطار'), <Widget>[
      Text(
        '${_t(context, 'Pending', 'زیر التوا')}: ${queue.pending} · ${_t(context, 'Approved', 'منظور')}: ${queue.approved} · ${_t(context, 'Rejected', 'مسترد')}: ${queue.rejected} · ${_t(context, 'Edited', 'ترمیم شدہ')}: ${queue.edited} · ${_t(context, 'Approval rate', 'منظوری کی شرح')}: ${_percentLabel(queue.approvalRateX100)}',
        key: const Key('ai-queue-stats'),
      ),
      if (_overview.drafts.isEmpty) Text(_t(context, 'No AI drafts yet.', 'ابھی کوئی اے آئی مسودہ نہیں۔')),
      for (final draft in _overview.drafts)
        Card(
          key: Key('ai-draft-${draft.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${draft.skill} · ${draft.status} · ${draft.requestedBy} · ${draft.providerId} · ${draft.createdAt}', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(draft.output, key: Key('ai-output-${draft.id}')),
                const SizedBox(height: 4),
                _whyPanel(context, draft),
                if (draft.reviewedBy.isNotEmpty)
                  Text('${_t(context, 'Reviewed by', 'جائزہ لینے والا')}: ${draft.reviewedBy} · ${draft.reviewedAt}${draft.reviewNote.isEmpty ? '' : ' · ${draft.reviewNote}'}'),
                if (draft.edited) Text('${_t(context, 'Edited output', 'ترمیم شدہ آؤٹ پٹ')}: ${draft.editedOutput}'),
                if (draft.status == 'pending' && widget.canReview) ...<Widget>[
                  const Divider(),
                  _field('ai-review-note', 'reviewNote', _t(context, 'Review note', 'جائزے کا نوٹ')),
                  _field('ai-review-edit', 'reviewEdit', _t(context, 'Edited output (optional)', 'ترمیم شدہ آؤٹ پٹ (اختیاری)'), maxLines: 2),
                  Row(children: <Widget>[
                    FilledButton(
                      key: Key('ai-approve-${draft.id}'),
                      onPressed: _busy
                          ? null
                          : () => _run(
                                () async {
                                  final op = _opId('ai-approve-${draft.id}');
                                  await widget.repository.reviewDraft(
                                    operationId: op,
                                    draftId: draft.id,
                                    decision: 'approve',
                                    note: _ctl('reviewNote').text,
                                    editedOutput: _ctl('reviewEdit').text,
                                  );
                                  _ops.remove('ai-approve-${draft.id}');
                                },
                                'Draft approved. A person decides what happens next.',
                                'مسودہ منظور ہو گیا۔ آگے کا فیصلہ ایک شخص کرے گا۔',
                              ),
                      child: Text(_t(context, 'Approve', 'منظور کریں')),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: Key('ai-reject-${draft.id}'),
                      onPressed: _busy
                          ? null
                          : () => _run(
                                () async {
                                  final op = _opId('ai-reject-${draft.id}');
                                  await widget.repository.reviewDraft(
                                    operationId: op,
                                    draftId: draft.id,
                                    decision: 'reject',
                                    note: _ctl('reviewNote').text,
                                  );
                                  _ops.remove('ai-reject-${draft.id}');
                                },
                                'Draft rejected.',
                                'مسودہ مسترد ہو گیا۔',
                              ),
                      child: Text(_t(context, 'Reject', 'مسترد کریں')),
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ),
    ]);
  }

  Widget _usageSection(BuildContext context) {
    final budget = _overview.budget;
    final usage = _overview.usage;
    return _section(_t(context, 'AI usage ledger and budget', 'اے آئی استعمال اور بجٹ'), <Widget>[
      Text(
        '${_t(context, 'Month', 'مہینہ')}: ${budget.month} · ${_t(context, 'Spent', 'خرچ')}: ${budget.spentMinor} · ${_t(context, 'Monthly cap', 'ماہانہ حد')}: ${budget.monthlyCapMinor} · ${_t(context, 'User cap', 'صارف حد')}: ${budget.userMonthlyCapMinor} · ${_t(context, 'Remaining', 'باقی')}: ${budget.remainingMinor} · ${budget.exceeded ? _t(context, 'Cap reached', 'حد پوری') : _t(context, 'Within cap', 'حد کے اندر')}',
        key: const Key('ai-budget'),
      ),
      Text('${_t(context, 'Calls', 'کالز')}: ${usage.calls} · ${_t(context, 'Tokens in/out', 'ٹوکن اندر/باہر')}: ${usage.inputTokens}/${usage.outputTokens} · ${_t(context, 'Cost', 'لاگت')}: ${usage.costMinor}'),
      Text('${_t(context, 'Private finance usage (numbers only)', 'نجی فنانس استعمال (صرف اعداد)')}: ${usage.privateCalls} ${_t(context, 'call(s)', 'کال')} · ${_t(context, 'cost', 'لاگت')} ${usage.privateCostMinor}'),
      if (usage.entries.isEmpty) Text(_t(context, 'No usage lines yet.', 'ابھی کوئی استعمال کی سطر نہیں۔')),
      for (final entry in usage.entries)
        Text('· ${entry.at} · ${entry.skill} · ${entry.actorId} · ${entry.inputTokens}/${entry.outputTokens} · ${entry.costMinor}'),
    ]);
  }

  Widget _qualitySection(BuildContext context) {
    return _section(_t(context, 'Accuracy and fairness monitoring', 'درستگی اور انصاف کی نگرانی'), <Widget>[
      if (_overview.skillStats.isEmpty) Text(_t(context, 'No skill statistics yet.', 'ابھی کوئی مہارت کے اعداد و شمار نہیں۔')),
      for (final stat in _overview.skillStats)
        Text('· ${stat.skill} · ${_t(context, 'drafts', 'مسودے')} ${stat.drafts} · ${_t(context, 'approved', 'منظور')} ${stat.approved} · ${_t(context, 'rejected', 'مسترد')} ${stat.rejected} · ${_t(context, 'edited', 'ترمیم شدہ')} ${stat.edited} · ${_t(context, 'approval', 'منظوری')} ${_percentLabel(stat.approvalRateX100)}'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _t(context, 'AI Assistants', 'اے آئی اسسٹنٹ'),
            key: const Key('ai-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner(
              'ai-cached',
              _t(
                context,
                'Showing the saved snapshot${_overview.generatedAt.isEmpty ? '' : ' from ${_overview.generatedAt}'}. It is not live; AI calls and reviews need a connection.',
                'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ اے آئی کال اور جائزے کے لیے کنکشن درکار ہے۔',
              ),
            ),
          if (!widget.canManage && !widget.canUse && !widget.canReview && !_loading && _error == null)
            _banner(
              'ai-read-only',
              _t(context, 'Read-only: your role can view AI records but not change settings, create drafts or review them.', 'صرف پڑھنے کی اجازت: آپ کا کردار ریکارڈ دیکھ سکتا ہے، ترتیبات بدل، مسودہ بنا یا جائزہ نہیں لے سکتا۔'),
            ),
          if (_actionError != null) _banner('ai-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'ai-conflict',
              _t(context, 'A rule or conflict stopped that AI change. Review the record and try again.', 'کسی اصول یا تضاد نے اے آئی تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'),
              error: true,
            ),
          if (_notice != null) _banner('ai-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('ai-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('ai-retry'),
                      onPressed: _busy ? null : _load,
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
                    _statusSection(context),
                    _settingsSection(context),
                    _providersSection(context),
                    _skillsSection(context),
                    _gatewaySection(context),
                    _reviewSection(context),
                    _usageSection(context),
                    _qualitySection(context),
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
