import 'package:material_ui/material_ui.dart';

import 'copilot_models.dart';
import 'copilot_repository.dart';

/// Governed AI copilot (FAM-23: R-11, R-12, R-13, R-14, R-25).
///
/// Shows the fallback ladder badge, the ask box, saved threads, answer cards
/// with their query plan, sources and confidence, action plan cards that need
/// the asker's own approval (then undo), and the skill library manager.
/// Answers come from deterministic local rules and SQL only; with AI off or
/// offline the screen still shows saved records and the fallback badge.
class CopilotScreen extends StatefulWidget {
  const CopilotScreen({
    super.key,
    required this.repository,
    this.canUse = true,
    this.canManage = false,
    this.forceUrdu,
  });

  final CopilotRepository repository;
  final bool canUse;
  final bool canManage;
  final bool? forceUrdu;

  @override
  State<CopilotScreen> createState() => _CopilotScreenState();
}

class _CopilotScreenState extends State<CopilotScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  bool _cachedThread = false;
  String? _error;
  String? _actionError;
  String? _notice;
  bool _conflict = false;
  CopilotOverview _overview = const CopilotOverview();
  String _threadId = '';
  List<CopilotMessage> _messages = const <CopilotMessage>[];

  final Map<String, String> _ops = <String, String>{};
  final Map<String, TextEditingController> _f = <String, TextEditingController>{
    'question': TextEditingController(),
    'skillKey': TextEditingController(),
    'skillName': TextEditingController(),
    'skillPrompt': TextEditingController(text: 'Show total unpaid fees for this branch'),
    'skillRoles': TextEditingController(text: 'tenant_admin'),
    'skillMetrics': TextEditingController(text: 'fee_dues'),
  };
  bool _skillEnabled = true;

  @override
  void initState() {
    super.initState();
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

  List<String> _split(String value) => value.split(',').map((item) => item.trim()).where((item) => item.isNotEmpty).toList();

  String _fallbackLabel(BuildContext context, String level) => switch (level) {
        'cloud' => _t(context, 'Cloud model fallback', 'کلاؤڈ ماڈل فال بیک'),
        'local' => _t(context, 'Local model fallback', 'لوکل ماڈل فال بیک'),
        'search' => _t(context, 'Search fallback (no model)', 'سرچ فال بیک (کوئی ماڈل نہیں)'),
        _ => _t(context, 'Plain rules fallback (AI off)', 'سادہ رولز فال بیک (اے آئی بند)'),
      };

  String _fallbackText(BuildContext context, String level) {
    final base = _fallbackLabel(context, level);
    if (_overview.killSwitch) {
      return _t(
        context,
        '$base · Fallback level: $level. AI is switched off for this school. Screens work without AI; answers use local rules and SQL only.',
        '$base · فال بیک لیول: $level۔ اس اسکول کے لیے اے آئی بند ہے۔ اسکرینیں اے آئی کے بغیر کام کرتی ہیں؛ جواب صرف لوکل رولز اور SQL سے آتے ہیں۔',
      );
    }
    if (_overview.budgetExceeded) {
      return _t(context, '$base · AI budget cap reached. Answers use local rules and search only.', '$base · اے آئی بجٹ حد پوری ہو گئی۔ جواب صرف لوکل رولز اور سرچ سے آتے ہیں۔');
    }
    final detail = _overview.fallbackMessage.trim();
    return _t(
      context,
      '$base · Fallback level: $level.${detail.isEmpty ? '' : ' $detail'}',
      '$base · فال بیک لیول: $level۔${detail.isEmpty ? '' : ' $detail'}',
    );
  }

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
        _loading = false;
      });
    } on CopilotRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.isOffline
            ? _t(context, 'This device is offline and no saved copilot history is available. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے اور کاپائلٹ کی کوئی محفوظ تاریخ موجود نہیں۔ دوبارہ کوشش کریں۔')
            : error.isPermissionDenied
                ? _t(context, 'Your role cannot open the copilot.', 'آپ کا کردار کاپائلٹ نہیں کھول سکتا۔')
                : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t(context, 'Copilot records did not load. Check the connection and try again.', 'کاپائلٹ ریکارڈ لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _refreshOverview() async {
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
      });
    } catch (_) {
      // The action already succeeded; a refresh failure keeps the current view.
    }
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final copilotError = error is CopilotRepositoryException ? error : null;
    setState(() {
      if (copilotError?.isOffline ?? false) {
        _cached = true;
        _actionError = _t(
          context,
          'This device is offline. Nothing was sent; saved chat stays on screen. Connect and try again.',
          'یہ ڈیوائس آف لائن ہے۔ کچھ نہیں بھیجا گیا؛ محفوظ چیٹ اسکرین پر ہے۔ جڑ کر دوبارہ کوشش کریں۔',
        );
      } else {
        _actionError = copilotError?.message ?? _t(context, 'The copilot action failed. Try again.', 'کاپائلٹ کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = copilotError?.isRuleConflict ?? false;
    });
  }

  Future<void> _openThread(String threadId) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final view = await widget.repository.loadThread(threadId);
      if (!mounted) return;
      setState(() {
        _threadId = threadId;
        _messages = view.messages;
        _cachedThread = widget.repository.servedFromCache;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  void _newChat() {
    setState(() {
      _threadId = '';
      _messages = const <CopilotMessage>[];
      _cachedThread = false;
      _notice = null;
      _actionError = null;
      _conflict = false;
    });
  }

  Future<void> _ask({String? skillKey, String? questionText}) async {
    if (_busy || !widget.canUse) return;
    final question = (questionText ?? _ctl('question').text).trim();
    if (question.isEmpty) {
      setState(() => _actionError = _t(context, 'Type a question first.', 'پہلے سوال لکھیں۔'));
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.ask(
        operationId: _opId('copilot-ask'),
        threadId: _threadId,
        question: question,
        language: _urdu(context) ? 'ur' : 'en',
        skill: skillKey ?? '',
      );
      _ops.remove('copilot-ask');
      if (!mounted) return;
      final saved = widget.repository.thread(result.threadId);
      setState(() {
        _threadId = result.threadId;
        _messages = saved?.messages ?? <CopilotMessage>[..._messages, result.userMessage, CopilotMessage(id: result.answer.id, threadId: result.threadId, role: 'assistant', language: result.answer.language, text: result.answer.text, answer: result.answer)];
        _cachedThread = false;
        if (questionText == null) _ctl('question').clear();
        _busy = false;
      });
      _setNotice(_t(context, 'Answer saved with its sources. Human approval is needed before any action.', 'جواب ذرائع کے ساتھ محفوظ ہو گیا۔ کسی کارروائی سے پہلے انسانی منظوری ضروری ہے۔'));
      await _refreshOverview();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  void _applyPlan(CopilotActionPlan updated) {
    _messages = <CopilotMessage>[
      for (final message in _messages)
        if (message.answer?.actionPlan?.id == updated.id)
          CopilotMessage(
            id: message.id,
            threadId: message.threadId,
            role: message.role,
            language: message.language,
            text: message.text,
            createdAt: message.createdAt,
            answer: CopilotAnswer(
              id: message.answer!.id,
              threadId: message.answer!.threadId,
              role: message.answer!.role,
              language: message.answer!.language,
              text: message.answer!.text,
              metric: message.answer!.metric,
              queryPlan: message.answer!.queryPlan,
              table: message.answer!.table,
              sources: message.answer!.sources,
              confidence: message.answer!.confidence,
              fallback: message.answer!.fallback,
              refused: message.answer!.refused,
              refusalReason: message.answer!.refusalReason,
              abstained: message.answer!.abstained,
              rowCount: message.answer!.rowCount,
              actionPlan: updated,
            ),
          )
        else
          message,
    ];
  }

  Future<void> _runPlan(CopilotActionPlan plan, String action) async {
    if (_busy || !widget.canUse) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final key = 'copilot-$action-${plan.id}';
      final updated = action == 'undo'
          ? await widget.repository.undo(operationId: _opId(key), planId: plan.id)
          : await widget.repository.decide(operationId: _opId(key), planId: plan.id, decision: action);
      _ops.remove(key);
      if (!mounted) return;
      setState(() {
        _applyPlan(updated);
        _busy = false;
      });
      final notice = switch (action) {
        'approve' => _t(context, 'Plan approved. Reminders are queued, not sent; undo cancels the queue entries.', 'منصوبہ منظور ہو گیا۔ یاد دہانیاں قطار میں ہیں، بھیجی نہیں گئیں؛ انڈو قطار کے اندراج منسوخ کر دیتا ہے۔'),
        'reject' => _t(context, 'Plan rejected. Nothing was sent or queued.', 'منصوبہ مسترد ہو گیا۔ کچھ نہیں بھیجا یا قطار میں لگایا گیا۔'),
        _ => _t(context, 'Plan undone. Cancellation entries were added; nothing is sent.', 'منصوبہ واپس لے لیا گیا۔ منسوخی کے اندراج شامل ہو گئے؛ کچھ نہیں بھیجا جاتا۔'),
      };
      _setNotice(notice);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  Future<void> _saveSkill() async {
    if (_busy || !widget.canManage) return;
    final key = _ctl('skillKey').text.trim();
    final name = _ctl('skillName').text.trim();
    final prompt = _ctl('skillPrompt').text.trim();
    final roles = _split(_ctl('skillRoles').text);
    final metrics = _split(_ctl('skillMetrics').text);
    if (key.isEmpty || name.isEmpty || prompt.isEmpty || roles.isEmpty || metrics.isEmpty) {
      setState(() => _actionError = _t(context, 'Skill key, name, prompt, roles and metrics are required.', 'مہارت کی کلید، نام، پرامپٹ، کردار اور میٹرک ضروری ہیں۔'));
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await widget.repository.upsertSkill(
        operationId: _opId('copilot-skill-save'),
        key: key,
        name: name,
        prompt: prompt,
        roles: roles,
        metrics: metrics,
        enabled: _skillEnabled,
      );
      _ops.remove('copilot-skill-save');
      if (!mounted) return;
      setState(() => _busy = false);
      _setNotice(_t(context, 'Skill saved. It is a prompt shortcut only; data scope and permissions still apply.', 'مہارت محفوظ ہو گئی۔ یہ صرف پرامپٹ شارٹ کٹ ہے؛ ڈیٹا کا دائرہ اور اجازتیں پھر بھی لاگو ہیں۔'));
      await _refreshOverview();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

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

  Widget _fallbackBadge(BuildContext context) {
    final level = _overview.fallback;
    final label = _fallbackText(context, level);
    final text = _cached
        ? _t(context, 'Offline. Showing saved copilot records; asking, approvals and skill changes need a connection. $label', 'آف لائن۔ محفوظ کاپائلٹ ریکارڈ دکھائے جا رہے ہیں؛ سوال، منظوری اور مہارت کی تبدیلی کے لیے کنکشن درکار ہے۔ $label')
        : label;
    return _banner('copilot-fallback', text);
  }

  Widget _askSection(BuildContext context) {
    if (!widget.canUse) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              key: const Key('copilot-question'),
              controller: _ctl('question'),
              maxLines: 2,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _ask(),
              decoration: InputDecoration(
                labelText: _t(context, 'Ask about fees, attendance, students or admissions', 'فیس، حاضری، طلبہ یا داخلوں کے بارے میں پوچھیں'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: <Widget>[
              FilledButton(
                key: const Key('copilot-send'),
                onPressed: _busy ? null : () => _ask(),
                child: Text(_t(context, 'Ask', 'پوچھیں')),
              ),
              const SizedBox(width: 8),
              if (_overview.threads.isNotEmpty || _threadId.isNotEmpty)
                OutlinedButton(
                  key: const Key('copilot-new-chat'),
                  onPressed: _busy ? null : _newChat,
                  child: Text(_t(context, 'New chat', 'نئی چیٹ')),
                ),
            ]),
            if (_overview.skills.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(_t(context, 'Skill shortcuts (read-only, role and branch limited)', 'مہارت کے شارٹ کٹ (صرف پڑھنا، کردار اور برانچ کی حد)')),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                for (final skill in _overview.skills)
                  ActionChip(
                    key: Key('copilot-skill-${skill.key}'),
                    label: Text(skill.name.isEmpty ? skill.key : skill.name),
                    onPressed: _busy ? null : () => _ask(skillKey: skill.key, questionText: skill.prompt),
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _whyPanel(BuildContext context, CopilotAnswer answer) {
    final sources = answer.sources.map((source) => '${source.kind}:${source.ref}').join(', ');
    return Container(
      key: Key('copilot-why-${answer.id}'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('${_t(context, 'Why this', 'وجہ')} · ${_t(context, 'Confidence', 'اعتماد')}: ${answer.confidence}% · ${_t(context, 'Fallback', 'فال بیک')}: ${answer.fallback}'),
          if (answer.metric.isNotEmpty) Text('${_t(context, 'Metric', 'میٹرک')}: ${answer.metric} · ${_t(context, 'Rows', 'سطریں')}: ${answer.rowCount}'),
          if (answer.queryPlan.isNotEmpty) Text('${_t(context, 'Query plan', 'کوئری پلان')}: ${answer.queryPlan}'),
          Text('${_t(context, 'Sources', 'ذرائع')}: ${sources.isEmpty ? '—' : sources}'),
        ],
      ),
    );
  }

  Widget _planCard(BuildContext context, CopilotActionPlan plan) {
    final statusLabel = switch (plan.status) {
      'prepared' => _t(context, 'Waiting for your approval', 'آپ کی منظوری کا منتظر'),
      'executed' => _t(context, 'Approved · queued only', 'منظور · صرف قطار میں'),
      'rejected' => _t(context, 'Rejected · nothing sent', 'مسترد · کچھ نہیں بھیجا گیا'),
      'undone' => _t(context, 'Undone · cancelled', 'واپس · منسوخ'),
      _ => plan.status,
    };
    return Card(
      key: Key('copilot-plan-${plan.id}'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('${_t(context, 'Action plan', 'عملی منصوبہ')} · ${plan.kind}', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(plan.title),
            Text(plan.summary),
            Text('${_t(context, 'Affected records', 'متاثرہ ریکارڈ')}: ${plan.targetCount}'),
            for (final target in plan.targets.take(5))
              Text('· ${target.name}${target.dueMinor > 0 ? ' · Rs ${target.dueMinor ~/ 100}' : ''}'),
            if (plan.targetCount > plan.targets.length && plan.targets.isNotEmpty)
              Text('… +${plan.targetCount - plan.targets.length}'),
            const SizedBox(height: 6),
            Text('${_t(context, 'Status', 'حالت')}: $statusLabel', key: Key('copilot-plan-status-${plan.id}')),
            if (plan.approvedBy.isNotEmpty) Text('${_t(context, 'Approved by', 'منظور کنندہ')}: ${plan.approvedBy} · ${plan.decidedAt}'),
            if (plan.undoneAt.isNotEmpty) Text('${_t(context, 'Undone at', 'واپس لیا گیا')}: ${plan.undoneAt}'),
            if (widget.canUse && plan.status == 'prepared') ...<Widget>[
              const SizedBox(height: 6),
              Row(children: <Widget>[
                FilledButton(
                  key: Key('copilot-approve-${plan.id}'),
                  onPressed: _busy ? null : () => _runPlan(plan, 'approve'),
                  child: Text(_t(context, 'Approve and queue', 'منظور کریں اور قطار میں لگائیں')),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: Key('copilot-reject-${plan.id}'),
                  onPressed: _busy ? null : () => _runPlan(plan, 'reject'),
                  child: Text(_t(context, 'Reject', 'مسترد کریں')),
                ),
              ]),
            ],
            if (widget.canUse && plan.status == 'executed') ...<Widget>[
              const SizedBox(height: 6),
              OutlinedButton(
                key: Key('copilot-undo-${plan.id}'),
                onPressed: _busy ? null : () => _runPlan(plan, 'undo'),
                child: Text(_t(context, 'Undo', 'واپس لیں')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _messageCard(BuildContext context, CopilotMessage message) {
    if (!message.isAssistant) {
      return Container(
        key: Key('copilot-message-${message.id}'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        alignment: AlignmentDirectional.centerEnd,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(message.text),
      );
    }
    final answer = message.answer ?? CopilotAnswer(id: message.id, text: message.text, language: message.language);
    const plain = 'This answer is not available. Ask again with fewer personal details.';
    return Card(
      key: Key('copilot-message-${message.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (answer.refused)
              _banner('copilot-refusal-${answer.id}', answer.text.isEmpty ? plain : answer.text, error: true)
            else if (answer.abstained)
              _banner('copilot-abstain-${answer.id}', answer.text)
            else
              Text(answer.text, key: Key('copilot-answer-${answer.id}')),
            if (!answer.refused && answer.table != null && answer.table!.rows.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              for (final row in answer.table!.rows.take(5)) Text('· ${row.join(' · ')}'),
              if (answer.table!.truncated) Text(_t(context, 'Showing the first rows only.', 'صرف پہلی سطریں دکھائی جا رہی ہیں۔')),
            ],
            if (!answer.refused) _whyPanel(context, answer),
            if (answer.actionPlan != null) ...<Widget>[
              const SizedBox(height: 8),
              _planCard(context, answer.actionPlan!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _threadsSection(BuildContext context) {
    if (_overview.threads.isEmpty) {
      return Text(_t(context, 'No saved chats yet.', 'ابھی کوئی محفوظ چیٹ نہیں۔'), key: const Key('copilot-empty-threads'));
    }
    return Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
      for (final thread in _overview.threads)
        ChoiceChip(
          key: Key('copilot-thread-${thread.id}'),
          label: Text(thread.title.isEmpty ? thread.id : thread.title),
          selected: thread.id == _threadId,
          onSelected: _busy ? null : (_) => _openThread(thread.id),
        ),
    ]);
  }

  Widget _skillsManageSection(BuildContext context) {
    if (!widget.canManage) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(_t(context, 'Skill library (versioned, role scoped)', 'مہارت لائبریری (ورژن شدہ، کردار کی حد)'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            if (_overview.manageSkills.isNotEmpty)
              for (final skill in _overview.manageSkills)
                Text('· ${skill.key} · v${skill.version} · ${skill.roles.join(', ')} · ${skill.metrics.join(', ')} · ${skill.enabled ? 'enabled' : 'disabled'}', key: Key('copilot-manage-${skill.key}')),
            const SizedBox(height: 6),
            TextField(key: const Key('copilot-skill-key'), controller: _ctl('skillKey'), decoration: InputDecoration(labelText: _t(context, 'Skill key (for example fee_followup)', 'مہارت کی کلید'), border: const OutlineInputBorder())),
            TextField(key: const Key('copilot-skill-name'), controller: _ctl('skillName'), decoration: InputDecoration(labelText: _t(context, 'Skill name', 'مہارت کا نام'), border: const OutlineInputBorder())),
            TextField(key: const Key('copilot-skill-prompt'), controller: _ctl('skillPrompt'), maxLines: 2, decoration: InputDecoration(labelText: _t(context, 'Prompt (must map to allowed metrics)', 'پرامپٹ (اجازت شدہ میٹرک سے جڑا ہو)'), border: const OutlineInputBorder())),
            TextField(key: const Key('copilot-skill-roles'), controller: _ctl('skillRoles'), decoration: InputDecoration(labelText: _t(context, 'Roles (comma separated)', 'کردار (کاما سے الگ)'), border: const OutlineInputBorder())),
            TextField(key: const Key('copilot-skill-metrics'), controller: _ctl('skillMetrics'), decoration: InputDecoration(labelText: _t(context, 'Metrics (comma separated)', 'میٹرک (کاما سے الگ)'), border: const OutlineInputBorder())),
            SwitchListTile(
              key: const Key('copilot-skill-enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(_t(context, 'Skill enabled', 'مہارت فعال')),
              value: _skillEnabled,
              onChanged: _busy ? null : (value) => setState(() => _skillEnabled = value),
            ),
            FilledButton(
              key: const Key('copilot-skill-save'),
              onPressed: _busy ? null : _saveSkill,
              child: Text(_t(context, 'Save skill', 'مہارت محفوظ کریں')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _t(context, 'Copilot', 'کاپائلٹ'),
            key: const Key('copilot-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (!_loading && _error == null) _fallbackBadge(context),
          if (_cached && !_loading && _error == null)
            _banner(
              'copilot-cached',
              _t(context, 'Showing the saved copilot snapshot. It is not live; asking, approvals and skill changes need a connection.', 'محفوظ کاپائلٹ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ سوال، منظوری اور مہارت کی تبدیلی کے لیے کنکشن درکار ہے۔'),
            ),
          if (_cachedThread) _banner('copilot-cached-thread', _t(context, 'Offline thread: showing saved messages only.', 'آف لائن تھریڈ: صرف محفوظ پیغامات دکھائے جا رہے ہیں۔')),
          if (!widget.canUse && !_loading && _error == null)
            _banner(
              'copilot-read-only',
              _t(context, 'Read-only: your role can view the copilot, saved chats and answers but cannot ask, approve plans or manage skills.', 'صرف پڑھنے کی اجازت: آپ کا کردار کاپائلٹ، محفوظ چیٹ اور جواب دیکھ سکتا ہے، پوچھ یا منصوبے منظور نہیں کر سکتا۔'),
            ),
          if (_actionError != null) _banner('copilot-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'copilot-conflict',
              _t(context, 'A rule or conflict stopped that copilot change. Review the record and try again.', 'کسی اصول یا تضاد نے کاپائلٹ تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'),
              error: true,
            ),
          if (_notice != null) _banner('copilot-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('copilot-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('copilot-retry'),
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
                    _askSection(context),
                    const SizedBox(height: 8),
                    Text(_t(context, 'Saved chats', 'محفوظ چیٹس'), style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    _threadsSection(context),
                    const SizedBox(height: 8),
                    if (_messages.isEmpty) Text(_t(context, 'Ask a question or pick a skill shortcut. Every answer names its sources and confidence.', 'سوال پوچھیں یا مہارت کا شارٹ کٹ چنیں۔ ہر جواب اپنے ذرائع اور اعتماد بتاتا ہے۔'), key: const Key('copilot-empty')),
                    for (final message in _messages) _messageCard(context, message),
                    const SizedBox(height: 8),
                    _skillsManageSection(context),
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
