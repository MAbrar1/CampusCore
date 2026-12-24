import 'package:material_ui/material_ui.dart';

import 'teacher_marks_screen.dart';
import 'teacher_models.dart';
import 'teacher_repository.dart';

/// Teacher app today view and class list (DAY-05, I-01).
///
/// The next class, tasks and classes come from the injected server source.
/// Nothing is invented when the source is unavailable; the screen shows the
/// honest load error and a retry button.
class TeacherTodayScreen extends StatefulWidget {
  const TeacherTodayScreen({
    super.key,
    required this.repository,
    this.actorId = 'teacher',
    this.canWrite = true,
  });

  final TeacherRepository repository;
  final String actorId;
  final bool canWrite;

  @override
  State<TeacherTodayScreen> createState() => _TeacherTodayScreenState();
}

class _TeacherTodayScreenState extends State<TeacherTodayScreen> {
  TeacherDay? _day;
  List<PendingMarkSync> _pending = const <PendingMarkSync>[];
  bool _loading = true;
  String? _error;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final day = await widget.repository.loadToday();
      final pending = await widget.repository.pending();
      if (!mounted) return;
      setState(() {
        _day = day;
        _pending = pending;
        _loading = false;
      });
    } on TeacherRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'The today view did not load. Check the connection and try again.';
      });
    }
  }

  Future<void> _openMarks(TeacherPeriod period) async {
    final assessmentId = period.assessmentId;
    if (assessmentId == null || assessmentId.trim().isEmpty) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TeacherMarksScreen(
          repository: widget.repository,
          classGroupId: period.classGroupId,
          assessmentId: assessmentId,
          actorId: widget.actorId,
          canWrite: widget.canWrite,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Teacher app', key: Key('teacher-title')),
        actions: [
          if (_pending.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: Text(
                  '${_pending.length} waiting to sync',
                  key: const Key('teacher-pending-label'),
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(key: Key('teacher-loading')))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, key: const Key('teacher-load-error')),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : _buildLoaded(theme, _day!),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tabIndex,
        type: BottomNavigationBarType.fixed,
        onTap: (index) => setState(() => _tabIndex = index),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.today_outlined, key: Key('teacher-tab-today')),
            label: 'Today',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.class_outlined, key: Key('teacher-tab-classes')),
            label: 'Classes',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.edit_note_outlined, key: Key('teacher-tab-marks')),
            label: 'Marks',
          ),
        ],
      ),
    );
  }

  Widget _buildLoaded(ThemeData theme, TeacherDay day) {
    final next = day.nextPeriod;
    if (_tabIndex == 0) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(day.dateLabel, style: theme.textTheme.bodySmall),
          Text(day.teacherName, key: const Key('teacher-name'), style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Card(
            key: const Key('teacher-next-class'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: next == null
                  ? const Text('No class is scheduled for today.')
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Next class', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (next.startsAt.trim().isNotEmpty) next.startsAt,
                            next.label,
                          ].join(' · '),
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Today', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final task in day.tasks)
            Card(
              key: Key('teacher-task-${task.id}'),
              child: ListTile(
                leading: Icon(task.done ? Icons.check_circle : Icons.circle_outlined),
                title: Text(task.title),
                subtitle: Text(task.detail),
              ),
            ),
        ],
      );
    }
    if (_tabIndex == 1) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Classes', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          if (day.periods.isEmpty)
            const Text('No classes are scheduled for today.', key: Key('teacher-no-classes'))
          else
            for (final period in day.periods)
              Card(
                key: Key('teacher-class-${period.id}'),
                child: ListTile(
                  title: Text(period.label),
                  subtitle: Text(period.startsAt.trim().isEmpty ? day.dateLabel : period.startsAt),
                  trailing: period.assessmentId == null
                      ? null
                      : OutlinedButton(
                          key: Key('teacher-open-marks-${period.id}'),
                          onPressed: () => _openMarks(period),
                          child: Text(widget.canWrite ? 'Marks' : 'View'),
                        ),
                ),
              ),
        ],
      );
    }
    final assessments = day.periods
        .where((period) => (period.assessmentId ?? '').trim().isNotEmpty)
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Marks entry', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (assessments.isEmpty)
          const Text('No assessment is due today.', key: Key('teacher-no-marks'))
        else
          for (final period in assessments)
            Card(
              key: Key('teacher-assessment-${period.id}'),
              child: ListTile(
                title: Text(period.assessmentTitle ?? period.label),
                subtitle: Text(period.label),
                trailing: OutlinedButton(
                  key: Key('teacher-marks-open-${period.id}'),
                  onPressed: () => _openMarks(period),
                  child: const Text('Open'),
                ),
              ),
            ),
      ],
    );
  }
}
