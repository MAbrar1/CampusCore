import 'package:material_ui/material_ui.dart';

import 'teacher_models.dart';
import 'teacher_repository.dart';

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('teacher-reason-dialog'),
      title: const Text('Reason for the change'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Published marks stay unchanged. This change is saved as a new revision.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('teacher-reason'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Reason',
                border: const OutlineInputBorder(),
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('teacher-reason-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('teacher-reason-confirm'),
          onPressed: () {
            final value = _controller.text.trim();
            if (value.isEmpty) {
              setState(() => _error = 'Write a reason for the change.');
              return;
            }
            Navigator.of(context).pop(value);
          },
          child: const Text('Save revision'),
        ),
      ],
    );
  }
}

/// Marks entry for one class assessment. The first publish locks revision 1;
/// any later change asks for a reason and appends a new revision.
class TeacherMarksScreen extends StatefulWidget {
  const TeacherMarksScreen({
    super.key,
    required this.repository,
    required this.classGroupId,
    required this.assessmentId,
    this.actorId = 'teacher',
    this.canWrite = true,
  });

  final TeacherRepository repository;
  final String classGroupId;
  final String assessmentId;
  final String actorId;
  final bool canWrite;

  @override
  State<TeacherMarksScreen> createState() => _TeacherMarksScreenState();
}

class _TeacherMarksScreenState extends State<TeacherMarksScreen> {
  final Map<String, TextEditingController> _controllers = <String, TextEditingController>{};
  MarksSheet? _sheet;
  bool _loading = true;
  bool _saving = false;
  int _pendingCount = 0;
  String? _loadError;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
      _error = null;
    });
    try {
      final sheet = await widget.repository.loadMarks(
        classGroupId: widget.classGroupId,
        assessmentId: widget.assessmentId,
      );
      final pending = await widget.repository.pending();
      if (!mounted) return;
      if (widget.canWrite) {
        for (final student in sheet.students) {
          final existing = _controllers.remove(student.id);
          existing?.dispose();
          final value = sheet.markFor(student.id);
          _controllers[student.id] = TextEditingController(
            text: value == null ? '' : '$value',
          );
        }
      }
      setState(() {
        _sheet = sheet;
        _pendingCount = pending.length;
        _loading = false;
      });
    } on TeacherRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'The marks sheet did not load. Check the connection and try again.';
      });
    }
  }

  void _setMark(String studentId, String raw) {
    final sheet = _sheet;
    if (sheet == null) return;
    final text = raw.trim();
    final value = text.isEmpty ? null : int.tryParse(text);
    if (text.isNotEmpty && value == null) {
      setState(() => _error = 'Enter a whole-number mark.');
      return;
    }
    try {
      sheet.updateMark(studentId, value);
      setState(() => _error = null);
    } on MarksException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _publish() async {
    final sheet = _sheet;
    if (sheet == null || _saving || !widget.canWrite) return;
    if (sheet.isPublished && !sheet.hasChanges) {
      setState(() => _error = 'Change a mark before saving a new revision.');
      return;
    }
    var reason = '';
    if (sheet.isPublished) {
      final entered = await _askReason();
      if (entered == null) return;
      reason = entered;
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final revision = await widget.repository.publishMarks(
        sheet: sheet,
        actor: widget.actorId,
        reason: reason,
      );
      final pending = await widget.repository.pending();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _pendingCount = pending.length;
        _notice = pending.isEmpty
            ? 'Published revision ${revision.revision}.'
            : 'Published revision ${revision.revision}. It waits to sync.';
      });
    } on MarksException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The revision could not be saved. Try again.';
      });
    }
  }

  Future<String?> _askReason() {
    return showDialog<String>(
      context: context,
      builder: (context) => const _ReasonDialog(),
    );
  }

  Future<void> _syncNow() async {
    await widget.repository.syncPending();
    final pending = await widget.repository.pending();
    if (!mounted) return;
    setState(() {
      _pendingCount = pending.length;
      _notice = pending.isEmpty ? 'All marks are in.' : 'Some marks still wait to sync.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheet = _sheet;
    return Scaffold(
      appBar: AppBar(
        title: Text(sheet == null ? 'Marks entry' : '${sheet.title} · ${sheet.subject}'),
        actions: [
          if (_pendingCount > 0)
            TextButton(
              key: const Key('teacher-sync-now'),
              onPressed: _syncNow,
              child: Text('Sync ($_pendingCount)'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(key: Key('teacher-marks-loading')))
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!, key: const Key('teacher-marks-load-error')),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : sheet == null
                  ? const SizedBox.shrink()
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Text(
                          '${sheet.classLabel} · ${sheet.subject}',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text('Maximum marks: ${sheet.maxMarks}', style: theme.textTheme.bodySmall),
                        if (!widget.canWrite) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Read-only view. Changing marks needs marks.write.',
                            key: const Key('teacher-marks-read-only'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (_pendingCount > 0) ...[
                          const SizedBox(height: 8),
                          Container(
                            key: const Key('teacher-offline-pending'),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('$_pendingCount revision(s) saved on this device and waiting to sync.'),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _error!,
                            key: const Key('teacher-marks-error'),
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ],
                        if (_notice != null) ...[
                          const SizedBox(height: 8),
                          Text(_notice!, key: const Key('teacher-marks-notice')),
                        ],
                        const SizedBox(height: 8),
                        for (final student in sheet.students)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text('${student.rollNumber}. ${student.name}'),
                                ),
                                if (widget.canWrite)
                                  SizedBox(
                                    width: 110,
                                    child: TextField(
                                      key: Key('teacher-mark-${student.id}'),
                                      controller: _controllers[student.id],
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'Absent',
                                        border: const OutlineInputBorder(),
                                        suffixText: '/ ${sheet.maxMarks}',
                                      ),
                                      onChanged: (value) => _setMark(student.id, value),
                                    ),
                                  )
                                else
                                  Text(
                                    '${sheet.markFor(student.id) ?? 'Absent'} / ${sheet.maxMarks}',
                                    key: Key('teacher-mark-value-${student.id}'),
                                  ),
                              ],
                            ),
                          ),
                        if (widget.canWrite) ...[
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const Key('teacher-publish'),
                            onPressed: _saving ? null : _publish,
                            icon: const Icon(Icons.lock_outline),
                            label: Text(sheet.isPublished ? 'Save revision' : 'Publish marks'),
                          ),
                        ],
                        if (sheet.revisions.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Text('Revisions', style: theme.textTheme.titleMedium),
                          const SizedBox(height: 6),
                          for (final revision in sheet.revisions.toList().reversed)
                            Card(
                              key: Key('teacher-revision-${revision.revision}'),
                              child: ListTile(
                                title: Text('Revision ${revision.revision} · ${revision.publishedBy}'),
                                subtitle: Text(
                                  revision.reason.isEmpty
                                      ? 'Published ${revision.publishedAt.toIso8601String()}'
                                      : '${revision.reason} · ${revision.publishedAt.toIso8601String()}',
                                ),
                                trailing: Text(
                                  '${revision.marks.values.where((value) => value != null).length} marks',
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
    );
  }
}
