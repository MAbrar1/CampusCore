import 'package:material_ui/material_ui.dart';

import '../ai/ai_repository.dart';
import 'copilot_models.dart';

/// AI copilot chat (FAM-23: R-11, R-12, R-25).
///
/// Asks plain-language questions over approved metrics, shows the answer card
/// with its plan, sources and fallback level, and keeps saved threads. The
/// screen works read-only without the AI permission and shows plain screens
/// when AI is off or offline. It never executes an action or posts data.
class CopilotScreen extends StatefulWidget {
  const CopilotScreen({super.key, required this.repository, this.canAsk = true, this.forceUrdu});

  final AiRepository repository;
  final bool canAsk;
  final bool? forceUrdu;

  @override
  State<CopilotScreen> createState() => _CopilotScreenState();
}

class _CopilotScreenState extends State<CopilotScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _fallback = 'local';
  List<CopilotThread> _threads = const <CopilotThread>[];
  CopilotThread? _current;
  final TextEditingController _question = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadThreads();
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _fallbackLabel(BuildContext context) {
    switch (_fallback) {
      case 'off':
        return _t(context, 'AI is off · plain screens', 'اے آئی بند ہے · سادہ اسکرینیں');
      case 'plain':
        return _t(context, 'Offline · plain screens', 'آف لائن · سادہ اسکرینیں');
      case 'cloud':
        return _t(context, 'Fallback: cloud model', 'فال بیک: کلاؤڈ ماڈل');
      case 'none':
        return _t(context, 'No provider · plain screens', 'کوئی فراہم کنندہ نہیں · سادہ اسکرینیں');
      default:
        return _t(context, 'Fallback: local rules', 'فال بیک: مقامی قواعد');
    }
  }

  String _errorText(BuildContext context, AiRepositoryException error) {
    if (error.isOffline) return _t(context, 'This device cannot reach the server. Plain screens still work.', 'یہ ڈیوائس سرور تک نہیں پہنچ سکتی۔ سادہ اسکرینیں پھر بھی کام کرتی ہیں۔');
    if (error.code == 'ai_disabled') return _t(context, 'AI is switched off for this school. Screens work without AI.', 'اس اسکول میں اے آئی بند ہے۔ اسکرینیں اے آئی کے بغیر کام کرتی ہیں۔');
    return error.message;
  }

  Future<void> _loadThreads() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final threads = await widget.repository.loadCopilotThreads();
      if (!mounted) return;
      setState(() {
        _threads = threads;
        _loading = false;
        if (widget.repository.copilotServedFromCache) _fallback = 'plain';
      });
    } on AiRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _errorText(context, error);
        if (error.isOffline) _fallback = 'plain';
      });
    }
  }

  Future<void> _openThread(String threadId) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final thread = await widget.repository.loadCopilotThread(threadId);
      if (!mounted) return;
      setState(() => _current = thread);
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
    });
  }

  Future<void> _ask() async {
    if (!widget.canAsk || _busy) return;
    final question = _question.text.trim();
    if (question.isEmpty) {
      setState(() => _error = _t(context, 'Type a question first.', 'پہلے سوال لکھیں۔'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.askCopilot(threadId: _current?.id ?? '', question: question);
      if (!mounted) return;
      setState(() {
        _current = result.thread;
        _fallback = result.answer.fallback;
        _question.clear();
      });
      await _loadThreads();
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

  Widget _answerCard(BuildContext context, CopilotAnswer answer, Key key) {
    final theme = Theme.of(context);
    final filters = answer.filters.entries.map((entry) => '${entry.key}=${entry.value}').join(', ');
    return Card(
      key: key,
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${answer.metric} · ${answer.confidence}%', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Container(
              key: Key('$key-plan'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_t(context, 'Plan card', 'پلان کارڈ'), style: theme.textTheme.labelLarge),
                  if (filters.isNotEmpty) Text(filters),
                  if (answer.sources.isNotEmpty) Text('${_t(context, 'Sources', 'ذرائع')}: ${answer.sources.join(', ')}'),
                  for (final line in answer.why) Text('• $line'),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (answer.columns.isNotEmpty)
              SingleChildScrollView(
                key: Key('$key-rows'),
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [for (final column in answer.columns) DataColumn(label: Text(column))],
                  rows: [
                    for (final row in answer.rows)
                      DataRow(cells: [for (var i = 0; i < answer.columns.length; i++) DataCell(Text(i < row.length ? '${row[i] ?? ''}' : ''))]),
                  ],
                ),
              ),
            if (answer.rowCount == 0) Text(_t(context, 'No records matched. The copilot does not guess.', 'کوئی ریکارڈ نہیں ملا۔ کوپائلٹ اندازہ نہیں لگاتا۔')),
            const SizedBox(height: 4),
            Text('${_t(context, 'Rows', 'قطاریں')}: ${answer.rowCount}'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(child: Text(_t(context, 'AI Copilot', 'اے آئی کوپائلٹ'), style: theme.textTheme.headlineSmall)),
            Container(
              key: const Key('copilot_fallback'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(16)),
              child: Text(_fallbackLabel(context)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Ask about students, attendance or fee totals. Answers come from approved metrics and your own branch scope.', 'طلبہ، حاضری یا فیس جمع کے بارے میں پوچھیں۔ جوابات منظور شدہ میٹرکس اور آپ کی اپنی برانچ کے دائرے سے آتے ہیں۔')),
        if (!widget.canAsk) ...[
          const SizedBox(height: 8),
          Text(_t(context, 'You can read saved threads but cannot ask questions with your role.', 'آپ محفوظ شدہ تھریڈ پڑھ سکتے ہیں لیکن اپنے کردار سے سوال نہیں پوچھ سکتے۔'), key: const Key('copilot_read_only')),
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
              onPressed: _busy ? null : _loadThreads,
              icon: const Icon(Icons.refresh),
              label: Text(_t(context, 'Refresh', 'تازہ کریں')),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, key: const Key('copilot_error'), style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 12),
        Text(_t(context, 'Saved threads', 'محفوظ تھریڈ'), style: theme.textTheme.titleSmall),
        if (_loading) const LinearProgressIndicator(),
        if (!_loading && _threads.isEmpty) Text(_t(context, 'No saved threads yet.', 'ابھی کوئی محفوظ تھریڈ نہیں۔')),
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
          maxLength: 2000,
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
          Text(_current!.title.isEmpty ? _t(context, 'Current thread', 'موجودہ تھریڈ') : _current!.title, style: theme.textTheme.titleMedium),
          for (var i = 0; i < _current!.messages.length; i++)
            if (_current!.messages[i].role == 'user')
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Card(
                  key: Key('copilot_question_$i'),
                  color: theme.colorScheme.primaryContainer,
                  child: Padding(padding: const EdgeInsets.all(10), child: Text(_current!.messages[i].text)),
                ),
              )
            else if (_current!.messages[i].answer != null)
              _answerCard(context, _current!.messages[i].answer!, Key('copilot_answer_$i')),
        ],
      ],
    );
  }
}
