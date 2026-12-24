import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'attendance_models.dart';
import 'attendance_repository.dart';

/// Attendance register (DAY-03, D-01 and D-02).
///
/// Shows the derived status for each student and the full event history. A
/// mark appends a new event with a fresh operation id; the server keeps earlier
/// events and derives the latest result. An absent mark alerts guardians once
/// per student per day, including when the request is retried.
class AttendanceRegisterScreen extends StatefulWidget {
  const AttendanceRegisterScreen({
    super.key,
    required this.repository,
    required this.classGroupId,
    required this.sessionDate,
    this.sessionCode = 'morning',
    this.classLabel = '',
    this.sessionId = '',
    this.canMark = true,
  });

  final AttendanceRepository repository;
  final String classGroupId;
  final String sessionDate;
  final String sessionCode;
  final String classLabel;

  /// An existing session to load. Empty means a new roll call with no events yet.
  final String sessionId;

  /// False hides the mark controls for a role without attendance.write.
  final bool canMark;

  @override
  State<AttendanceRegisterScreen> createState() => _AttendanceRegisterScreenState();
}

class _AttendanceRegisterScreenState extends State<AttendanceRegisterScreen> {
  AttendanceRegister? _register;
  List<AttendanceRosterStudent> _roster = const <AttendanceRosterStudent>[];
  String? _error;
  String? _sessionId;
  bool _loading = true;
  bool _busy = false;
  String? _statusNote;
  final Map<String, String> _pendingOperations = <String, String>{};

  @override
  void initState() {
    super.initState();
    final id = widget.sessionId.trim();
    _sessionId = id.isEmpty ? null : id;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var roster = _roster;
      final classGroupId = widget.classGroupId.trim();
      if (classGroupId.isNotEmpty) {
        final loaded = await widget.repository.loadRoster(
          classGroupId: classGroupId,
          sessionDate: widget.sessionDate,
        );
        roster = loaded.items;
      }
      final sessionId = _sessionId;
      AttendanceRegister? register;
      if (sessionId != null && sessionId.isNotEmpty) {
        register = await widget.repository.loadRegister(sessionId);
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _roster = roster;
        _register = register ?? const AttendanceRegister(sessionId: '', rows: <AttendanceRow>[]);
      });
    } on AttendanceRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'The register did not load. Check the connection and try again.';
      });
    }
  }

  List<String> _rosterIds() {
    final seen = <String>{};
    final ids = <String>[];
    for (final student in _roster) {
      if (seen.add(student.studentId)) ids.add(student.studentId);
    }
    final extras = <String>[
      for (final row in _register?.rows ?? const <AttendanceRow>[])
        if (seen.add(row.studentId)) row.studentId,
    ]..sort();
    return <String>[...ids, ...extras];
  }

  Future<void> _markAllPresent() async {
    final rows = _register?.rows ?? const <AttendanceRow>[];
    final byStudent = <String, AttendanceRow>{for (final row in rows) row.studentId: row};
    final roster = _rosterIds();
    if (roster.isEmpty || _busy || !widget.canMark) return;
    if (widget.classGroupId.trim().isEmpty) {
      setState(() => _error = 'Open attendance from a class before marking students.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _statusNote = null;
    });
    try {
      var saved = 0;
      for (final studentId in roster) {
        if (byStudent[studentId]?.status == AttendanceStatus.present) continue;
        final operation = _pendingOperations.putIfAbsent(studentId, newAttendanceOperationId);
        await widget.repository.mark(
          classGroupId: widget.classGroupId,
          sessionDate: widget.sessionDate,
          sessionCode: widget.sessionCode,
          studentId: studentId,
          status: AttendanceStatus.present,
          operationId: operation,
        );
        _pendingOperations.remove(studentId);
        saved++;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusNote = saved == 0 ? 'Every student is already present.' : 'Saved $saved marks.';
      });
      await _load();
    } on AttendanceRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The mark did not save. The retry uses the same operation id.';
      });
    }
  }

  Future<void> _mark(String studentId, AttendanceStatus status) async {
    if (_busy || !widget.canMark) return;
    if (widget.classGroupId.trim().isEmpty) {
      setState(() => _error = 'Open attendance from a class before marking students.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _statusNote = null;
    });
    try {
      final operation = _pendingOperations.putIfAbsent(studentId, newAttendanceOperationId);
      final mark = await widget.repository.mark(
        classGroupId: widget.classGroupId,
        sessionDate: widget.sessionDate,
        sessionCode: widget.sessionCode,
        studentId: studentId,
        status: status,
        operationId: operation,
      );
      _pendingOperations.remove(studentId);
      if (mark.sessionId.isNotEmpty) _sessionId = mark.sessionId;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusNote = mark.alertSent
            ? 'Marked ${status.label}. Guardians receive one absence alert.'
            : 'Marked ${status.label}.';
      });
      await _load();
    } on AttendanceRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The mark did not save. The retry uses the same operation id.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final register = _register;
    final rows = register?.rows ?? const <AttendanceRow>[];
    final byStudent = <String, AttendanceRow>{for (final row in rows) row.studentId: row};
    final roster = _rosterIds();
    final rosterNames = <String, String>{
      for (final student in _roster) student.studentId: student.displayName,
    };
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: 'Attendance register',
          subtitle: [
            if (widget.classLabel.isNotEmpty) widget.classLabel,
            '${widget.sessionDate} · ${widget.sessionCode}',
            'Marks are events. An earlier mark stays in the history.',
          ].join(' · '),
          actions: [
            OutlinedButton.icon(
              key: const Key('attendance-refresh'),
              onPressed: _busy || _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Refresh'),
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            FilledButton.icon(
              key: const Key('attendance-all-present'),
              onPressed: _busy || !widget.canMark || roster.isEmpty ? null : _markAllPresent,
              icon: const Icon(Icons.done_all, size: 18),
              label: const Text('Mark all present'),
            ),
          ],
        ),
        if (_error != null) ...[
          Text(
            _error!,
            key: const Key('attendance-error'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
        ],
        if (_statusNote != null) ...[
          Text(
            _statusNote!,
            key: const Key('attendance-status-note'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
        ],
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(CampusCoreSpacing.x6),
              child: CircularProgressIndicator(key: Key('attendance-loading')),
            ),
          )
        else if (roster.isEmpty)
          const CampusCoreEmptyState(
            key: Key('attendance-empty'),
            title: 'No students on the roster',
            description: 'No students are enrolled in this class on this date. A mark is saved as one event.',
            icon: Icons.fact_check_outlined,
          )
        else
          for (final studentId in roster)
            _StudentCard(
              studentId: studentId,
              name: rosterNames[studentId] ?? studentId,
              row: byStudent[studentId],
              busy: _busy || !widget.canMark,
              onMark: (status) => _mark(studentId, status),
            ),
      ],
    );
  }
}

class _StudentCard extends StatelessWidget {
  const _StudentCard({
    required this.studentId,
    required this.name,
    required this.row,
    required this.busy,
    required this.onMark,
  });

  final String studentId;
  final String name;
  final AttendanceRow? row;
  final bool busy;
  final ValueChanged<AttendanceStatus> onMark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = row;
    return Card(
      key: Key('attendance-row-$studentId'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      if (name != studentId)
                        Text(studentId, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Text(
                  current == null
                      ? 'Not marked'
                      : '${current.history.length} event${current.history.length == 1 ? '' : 's'}',
                  key: Key('attendance-history-count-$studentId'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                for (final status in AttendanceStatus.values)
                  ChoiceChip(
                    key: Key('attendance-mark-$studentId-${status.wire}'),
                    label: Text(status.label),
                    selected: current?.status == status,
                    onSelected: busy ? null : (_) => onMark(status),
                  ),
              ],
            ),
            if (current != null && current.history.length > 1) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                'Earlier: ${current.history.skip(1).map((event) => '${event.status.label} at ${event.eventAt.toIso8601String()}').join(' · ')}',
                key: Key('attendance-history-$studentId'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
