import 'package:material_ui/material_ui.dart';

import '../../platform/settings_profile_panel.dart';
import '../ai/ai_repository.dart';
import 'copilot_models.dart';

/// AI copilot chat (FAM-23: R-11, R-12, R-13, R-14, R-25).
///
/// Uses the governed `/v1/copilot` routes: answers come from approved metrics
/// within the caller's branch and role scope, one prepared action plan waits
/// for the asker's own approval, and every refusal or abstention is shown as
/// such. The screen keeps saved threads and stays read-only without `ai.use`.
class CopilotScreen extends StatefulWidget {
  const CopilotScreen({
    super.key,
    required this.repository,
    this.canAsk = true,
    this.canManage = false,
    this.forceUrdu,
  });

  final AiRepository repository;
  final bool canAsk;
  final bool canManage;
  final bool? forceUrdu;

  @override
  State<CopilotScreen> createState() => _CopilotScreenState();
}

class _CopilotScreenState extends State<CopilotScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _fallback = 'search';
  CopilotOverview? _overview;
  List<CopilotThread> _threads = const <CopilotThread>[];
  CopilotThreadView? _current;
  final TextEditingController _question = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  bool _urdu(BuildContext context) =>
      widget.forceUrdu ??
      (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) =>
      _urdu(context) ? ur : en;

  String _fallbackLabel(BuildContext context) {
    switch (_fallback) {
      case 'off':
        return _t(
          context,
          'AI is off · plain screens',
          'اے آئی بند ہے · سادہ اسکرینیں',
        );
      case 'plain':
        return _t(
          context,
          'Offline · plain screens',
          'آف لائن · سادہ اسکرینیں',
        );
      case 'cloud':
        return _t(context, 'Fallback: cloud model', 'فال بیک: کلاؤڈ ماڈل');
      case 'local':
        return _t(context, 'Fallback: local rules', 'فال بیک: مقامی قواعد');
      default:
        return _t(
          context,
          'Fallback: search helpers',
          'فال بیک: تلاش کے مددگار',
        );
    }
  }

  String _errorText(BuildContext context, AiRepositoryException error) {
    if (error.isOffline) {
      return _t(
        context,
        'This device cannot reach the server. Plain screens still work.',
        'یہ ڈیوائس سرور تک نہیں پہنچ سکتی۔ سادہ اسکرینیں پھر بھی کام کرتی ہیں۔',
      );
    }
    if (error.code == 'ai_disabled') {
      return _t(
        context,
        'AI is switched off for this school. Screens work without AI.',
        'اس اسکول میں اے آئی بند ہے۔ اسکرینیں اے آئی کے بغیر کام کرتی ہیں۔',
      );
    }
    return error.message;
  }

  Future<void> _loadOverview({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final overview = await widget.repository.loadCopilotOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _threads = overview.threads;
        _fallback = overview.killSwitch ? 'off' : overview.fallback;
        if (widget.repository.copilotServedFromCache) _fallback = 'plain';
        _loading = false;
        _error = null;
      });
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _errorText(context, error);
        if (error.code == 'ai_disabled') _fallback = 'off';
        if (error.isOffline) _fallback = 'plain';
      });
    }
  }

  Future<void> _openThread(String threadId) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await widget.repository.loadCopilotThread(threadId);
      if (!mounted) return;
      setState(() => _current = view);
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorText(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _newChat() {
    setState(() {
      _current = null;
      _error = null;
      _question.clear();
    });
  }

  Future<void> _ask() async {
    if (!widget.canAsk || _busy) return;
    final question = _question.text.trim();
    if (question.isEmpty) {
      setState(
        () =>
            _error = _t(context, 'Type a question first.', 'پہلے سوال لکھیں۔'),
      );
      return;
    }
    await _send(question, '');
  }

  Future<void> _runSkill(CopilotSkill skill) async {
    if (!widget.canAsk || _busy) return;
    _question.text = skill.prompt;
    await _send(skill.prompt, skill.key);
  }

  Future<void> _send(String question, String skillKey) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.askCopilot(
        question: question,
        threadId: _current?.thread.id ?? '',
        skill: skillKey,
      );
      if (!mounted) return;
      final answer = result.answer;
      final assistant = CopilotMessage(
        id: answer.id.isEmpty ? 'assistant' : answer.id,
        threadId: result.threadId,
        role: 'assistant',
        language: answer.language,
        text: answer.text,
        answer: answer,
      );
      final previous =
          (_current != null && _current!.thread.id == result.threadId)
          ? _current!.messages
          : const <CopilotMessage>[];
      final title =
          (_current != null &&
              _current!.thread.id == result.threadId &&
              _current!.thread.title.isNotEmpty)
          ? _current!.thread.title
          : (question.length > 80 ? question.substring(0, 80) : question);
      setState(() {
        _current = CopilotThreadView(
          thread: CopilotThread(id: result.threadId, title: title),
          messages: <CopilotMessage>[
            ...previous,
            result.userMessage,
            assistant,
          ],
        );
        _fallback = (_overview?.killSwitch ?? false) ? 'off' : answer.fallback;
        _question.clear();
      });
      await _loadOverview(quiet: true);
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(context, error);
        if (error.code == 'ai_disabled') _fallback = 'off';
        if (error.isOffline) _fallback = 'plain';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _replacePlan(CopilotActionPlan updated) {
    final current = _current;
    if (current == null) return;
    final messages = <CopilotMessage>[];
    for (final message in current.messages) {
      final answer = message.answer;
      if (answer != null && answer.actionPlan?.id == updated.id) {
        messages.add(
          CopilotMessage(
            id: message.id,
            threadId: message.threadId,
            role: message.role,
            language: message.language,
            text: message.text,
            answer: answer.copyWithActionPlan(updated),
            createdAt: message.createdAt,
          ),
        );
      } else {
        messages.add(message);
      }
    }
    setState(() {
      _current = CopilotThreadView(thread: current.thread, messages: messages);
    });
  }

  Future<void> _decide(CopilotActionPlan plan, String decision) async {
    if (!widget.canAsk || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await widget.repository.decidePlan(
        planId: plan.id,
        decision: decision,
      );
      if (!mounted) return;
      _replacePlan(updated);
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorText(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo(CopilotActionPlan plan) async {
    if (!widget.canAsk || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await widget.repository.undoPlan(plan.id);
      if (!mounted) return;
      _replacePlan(updated);
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorText(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleSkill(CopilotSkill skill, bool enabled) async {
    if (!widget.canManage || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.saveSkill(skill.copyWith(enabled: enabled));
      await _loadOverview(quiet: true);
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorText(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _planCard(BuildContext context, CopilotActionPlan plan) {
    final theme = Theme.of(context);
    final targets = plan.targets
        .take(5)
        .map((target) => target.name)
        .where((name) => name.isNotEmpty)
        .join(', ');
    return Card(
      key: Key('copilot_plan_${plan.id}'),
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(plan.title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(plan.summary),
            const SizedBox(height: 4),
            Text(
              '${_t(context, 'Targets', 'ہدف')}: ${plan.targetCount} · ${plan.status}',
            ),
            if (targets.isNotEmpty) Text(targets),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (plan.status == 'prepared') ...[
                  FilledButton(
                    key: Key('copilot_plan_approve_${plan.id}'),
                    onPressed: widget.canAsk && !_busy
                        ? () => _decide(plan, 'approve')
                        : null,
                    child: Text(_t(context, 'Approve', 'منظور کریں')),
                  ),
                  OutlinedButton(
                    key: Key('copilot_plan_reject_${plan.id}'),
                    onPressed: widget.canAsk && !_busy
                        ? () => _decide(plan, 'reject')
                        : null,
                    child: Text(_t(context, 'Reject', 'رد کریں')),
                  ),
                ],
                if (plan.status == 'executed')
                  OutlinedButton(
                    key: Key('copilot_plan_undo_${plan.id}'),
                    onPressed: widget.canAsk && !_busy
                        ? () => _undo(plan)
                        : null,
                    child: Text(_t(context, 'Undo', 'واپس کریں')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _answerCard(
    BuildContext context,
    CopilotAnswer answer,
    String keyName,
  ) {
    final theme = Theme.of(context);
    final table = answer.table;
    final tableLimit = SettingsProfileStoreScope.controllerOf(context)
        ?.tableRows;
    final visibleRows = table == null
        ? const <List<String>>[]
        : tableLimit == null
        ? table.rows
        : table.rows.take(tableLimit).toList();
    final rowsTruncated =
        table != null &&
        (table.truncated || visibleRows.length < table.rows.length);
    final sources = <String>[
      for (final source in answer.sources) '${source.kind}: ${source.ref}',
    ];
    final headerText = answer.metric.isNotEmpty
        ? '${answer.metric} · ${answer.confidence}%'
        : answer.refused
        ? _t(context, 'Refused', 'رد کر دیا گیا')
        : answer.abstained
        ? _t(context, 'No answer', 'کوئی جواب نہیں')
        : _t(context, 'Answer', 'جواب');
    return Card(
      key: Key(keyName),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(headerText, style: theme.textTheme.titleMedium),
            if (answer.queryPlan.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                key: Key('$keyName-plan'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t(context, 'Plan card', 'پلان کارڈ'),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(answer.queryPlan),
                    if (sources.isNotEmpty)
                      Text(
                        '${_t(context, 'Sources', 'ذرائع')}: ${sources.join(', ')}',
                      ),
                  ],
                ),
              ),
            ],
            if (answer.text.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(answer.text, key: Key('$keyName-text')),
            ],
            if (table != null && table.columns.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                key: Key('$keyName-rows'),
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    for (final column in table.columns)
                      DataColumn(label: Text(column)),
                  ],
                  rows: [
                    for (final row in visibleRows)
                      DataRow(
                        cells: [
                          for (var i = 0; i < table.columns.length; i++)
                            DataCell(Text(i < row.length ? row[i] : '')),
                        ],
                      ),
                  ],
                ),
              ),
              if (rowsTruncated)
                Text(
                  _t(
                    context,
                    'Showing the first rows only.',
                    'صرف پہلی قطاریں دکھائی گئی ہیں۔',
                  ),
                ),
            ],
            if (answer.actionPlan != null)
              _planCard(context, answer.actionPlan!),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overview = _overview;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _t(context, 'AI Copilot', 'اے آئی کوپائلٹ'),
                style: theme.textTheme.headlineSmall,
              ),
            ),
            Container(
              key: const Key('copilot_fallback'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(_fallbackLabel(context)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _t(
            context,
            'Ask about students, attendance, fee dues or admissions. Answers use approved metrics and your own branch scope. Prepared actions wait for your approval.',
            'طلبہ، حاضری، فیس واجبات یا داخلے کے بارے میں پوچھیں۔ جوابات منظور شدہ میٹرکس اور آپ کی اپنی برانچ کے دائرے سے آتے ہیں۔ تیار کردہ کارروائیاں آپ کی منظوری کا انتظار کرتی ہیں۔',
          ),
        ),
        if (overview != null &&
            (overview.killSwitch || overview.budgetExceeded)) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key('copilot_notice'),
            padding: const EdgeInsets.all(8),
            color: theme.colorScheme.tertiaryContainer,
            child: Text(
              overview.killSwitch
                  ? _t(
                      context,
                      'AI is switched off for this school. Plain screens and local rules still work.',
                      'اس اسکول میں اے آئی بند ہے۔ سادہ اسکرینیں اور مقامی قواعد پھر بھی کام کرتے ہیں۔',
                    )
                  : _t(
                      context,
                      'The AI budget cap is reached. Rules and search helpers still work.',
                      'اے آئی بجٹ کی حد پوری ہو گئی ہے۔ قواعد اور تلاش کے مددگار پھر بھی کام کرتے ہیں۔',
                    ),
            ),
          ),
        ],
        if (!widget.canAsk) ...[
          const SizedBox(height: 8),
          Text(
            _t(
              context,
              'You can read saved threads but cannot ask questions or decide plans with your role.',
              'آپ محفوظ شدہ تھریڈ پڑھ سکتے ہیں لیکن اپنے کردار سے سوال یا منصوبے کا فیصلہ نہیں کر سکتے۔',
            ),
            key: const Key('copilot_read_only'),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            ElevatedButton.icon(
              key: const Key('copilot_new'),
              onPressed: _busy ? null : _newChat,
              icon: const Icon(Icons.add_comment_outlined),
              label: Text(_t(context, 'New chat', 'نئی چیٹ')),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const Key('copilot_refresh'),
              onPressed: _busy ? null : () => _loadOverview(),
              icon: const Icon(Icons.refresh),
              label: Text(_t(context, 'Refresh', 'تازہ کریں')),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const Key('copilot_error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
        if (overview != null && overview.skills.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _t(context, 'Skills', 'مہارتیں'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final skill in overview.skills)
                ActionChip(
                  key: Key('copilot_skill_${skill.key}'),
                  label: Text(skill.name),
                  onPressed: widget.canAsk && !_busy
                      ? () => _runSkill(skill)
                      : null,
                ),
            ],
          ),
        ],
        if (widget.canManage &&
            overview != null &&
            overview.manageSkills.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _t(context, 'Manage skills', 'مہارتوں کا انتظام'),
            style: theme.textTheme.titleSmall,
          ),
          for (final skill in overview.manageSkills)
            SwitchListTile(
              key: Key('copilot_skill_toggle_${skill.key}'),
              contentPadding: EdgeInsets.zero,
              title: Text(skill.name),
              subtitle: Text(skill.key),
              value: skill.enabled,
              onChanged: _busy ? null : (value) => _toggleSkill(skill, value),
            ),
        ],
        const SizedBox(height: 12),
        Text(
          _t(context, 'Saved threads', 'محفوظ تھریڈ'),
          style: theme.textTheme.titleSmall,
        ),
        if (_loading) const LinearProgressIndicator(),
        if (!_loading && _threads.isEmpty)
          Text(
            _t(context, 'No saved threads yet.', 'ابھی کوئی محفوظ تھریڈ نہیں۔'),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final thread in _threads)
              ActionChip(
                key: Key('copilot_thread_${thread.id}'),
                label: Text(thread.title.isEmpty ? thread.id : thread.title),
                onPressed: _busy ? null : () => _openThread(thread.id),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('copilot_question'),
          controller: _question,
          enabled: widget.canAsk && !_busy,
          maxLength: 1000,
          onSubmitted: (_) => _ask(),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: _t(context, 'Ask a question', 'سوال پوچھیں'),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            key: const Key('copilot_ask'),
            onPressed: widget.canAsk && !_busy ? _ask : null,
            icon: const Icon(Icons.send),
            label: Text(_t(context, 'Ask', 'پوچھیں')),
          ),
        ),
        if (_current != null) ...[
          const SizedBox(height: 12),
          Text(
            _current!.thread.title.isEmpty
                ? _t(context, 'Current thread', 'موجودہ تھریڈ')
                : _current!.thread.title,
            style: theme.textTheme.titleMedium,
          ),
          for (var i = 0; i < _current!.messages.length; i++)
            if (_current!.messages[i].role == 'user')
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Card(
                  key: Key('copilot_question_$i'),
                  color: theme.colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(_current!.messages[i].text),
                  ),
                ),
              )
            else if (_current!.messages[i].answer != null)
              _answerCard(
                context,
                _current!.messages[i].answer!,
                'copilot_answer_$i',
              )
            else if (_current!.messages[i].text.isNotEmpty)
              Card(
                key: Key('copilot_answer_$i'),
                margin: const EdgeInsets.only(top: 12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_current!.messages[i].text),
                ),
              ),
        ],
      ],
    );
  }
}
