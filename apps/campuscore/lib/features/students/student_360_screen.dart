import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'student_models.dart';
import 'student_repository.dart';

/// Student 360 and family record (DAY-01).
///
/// Shows the three names apart, the class, section and roll number, the guardian
/// rights matrix, and the identity review history. Name changes are requested
/// for review, and a conflict from another device is shown instead of merged.
class Student360Screen extends StatefulWidget {
  const Student360Screen({
    super.key,
    required this.repository,
    required this.studentId,
    required this.actorId,
    this.canWrite = false,
    this.initialRule = DisplayNameRule.legal,
  });

  final StudentRepository repository;
  final String studentId;
  final String actorId;

  /// True only when the signed-in role holds students.write. Read-only roles
  /// see the record and its history, never the write or decision controls.
  final bool canWrite;
  final DisplayNameRule initialRule;

  @override
  State<Student360Screen> createState() => _Student360ScreenState();
}

class _Student360Data {
  const _Student360Data(this.student, this.reviews);

  final StudentRecord student;
  final List<IdentityChangeRequest> reviews;
}

class _Student360ScreenState extends State<Student360Screen> {
  late Future<_Student360Data> _future = _load();
  late DisplayNameRule _rule = widget.initialRule;
  String? _error;
  String? _conflict;
  bool _busy = false;

  Future<_Student360Data> _load() async {
    final student = await widget.repository.loadStudent(widget.studentId);
    final reviews = await widget.repository.listIdentityChanges(widget.studentId);
    return _Student360Data(student, reviews);
  }

  void _refresh() {
    setState(() {
      _error = null;
      _conflict = null;
      _future = _load();
    });
  }

  Future<void> _requestChange(StudentRecord student) async {
    final input = await showDialog<_ChangeInput>(
      context: context,
      builder: (context) => const _IdentityChangeDialog(),
    );
    if (input == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _conflict = null;
    });
    try {
      await widget.repository.requestIdentityChange(
        studentId: student.id,
        baseRevision: student.profileRevision,
        legalName: input.legalName,
        callName: input.callName,
        urduName: input.urduName,
        reason: input.reason,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _future = _load();
      });
    } on StudentConflictException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _conflict = error.message;
      });
    } on StudentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The change request was not saved. Try again.';
      });
    }
  }

  Future<void> _decide(IdentityChangeRequest review, bool approve) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => _DecisionDialog(approve: approve),
    );
    if (reason == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _conflict = null;
    });
    try {
      await widget.repository.decideIdentityChange(
        studentId: review.studentId,
        requestId: review.id,
        approve: approve,
        reason: reason,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _future = _load();
      });
    } on StudentConflictException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _conflict = error.message;
      });
    } on StudentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The decision was not saved. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Student360Data>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(key: Key('student-loading')));
        }
        if (snapshot.hasError) {
          final loadError = snapshot.error;
          return CampusCoreEmptyState(
            key: const Key('student-error'),
            title: 'The student record did not load',
            description: loadError is StudentRepositoryException
                ? loadError.message
                : 'Check the connection and try again.',
            icon: Icons.error_outline,
            action: FilledButton(
              key: const Key('student-retry'),
              onPressed: _refresh,
              child: const Text('Try again'),
            ),
          );
        }
        final data = snapshot.data!;
        final theme = Theme.of(context);
        final student = data.student;
        return ListView(
          padding: const EdgeInsets.all(CampusCoreSpacing.x6),
          children: [
            CampusCorePageHeader(
              title: 'Student 360',
              subtitle: 'Admission ${student.admissionNumber} · revision ${student.profileRevision}',
              actions: [
                if (widget.canWrite)
                  FilledButton.icon(
                    key: const Key('student-request-change'),
                    onPressed: _busy ? null : () => _requestChange(student),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Request identity change'),
                  ),
              ],
            ),
            if (!widget.canWrite) ...[
              Text(
                'Read-only: your role can view this record but cannot change it.',
                key: const Key('student-read-only'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
            ],
            if (_conflict != null) ...[
              Container(
                key: const Key('student-conflict'),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: CampusCoreSpacing.x4),
                padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                decoration: BoxDecoration(
                  color: CampusCoreSemantic.of(context).dangerBg,
                  borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_conflict!, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: CampusCoreSpacing.x2),
                    OutlinedButton(
                      key: const Key('student-conflict-refresh'),
                      onPressed: _busy ? null : _refresh,
                      child: const Text('Refresh record'),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              Text(
                _error!,
                key: const Key('student-form-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
            ],
            Card(
              key: const Key('student-name-card'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Names', style: theme.textTheme.titleMedium),
                    const SizedBox(height: CampusCoreSpacing.x3),
                    Wrap(
                      spacing: CampusCoreSpacing.x2,
                      children: [
                        for (final rule in DisplayNameRule.values)
                          ChoiceChip(
                            key: Key('student-display-${rule.name}'),
                            label: Text('Show ${rule.name}'),
                            selected: _rule == rule,
                            onSelected: (_) => setState(() => _rule = rule),
                          ),
                      ],
                    ),
                    const SizedBox(height: CampusCoreSpacing.x3),
                    Text('Printed as', style: theme.textTheme.labelMedium),
                    Text(
                      student.displayName(_rule),
                      key: const Key('student-display-name'),
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: CampusCoreSpacing.x3),
                    _NameRow(
                      label: 'Legal name',
                      value: student.legalName,
                      valueKey: const Key('student-legal-name'),
                    ),
                    _NameRow(label: 'Call name', value: student.callName, valueKey: const Key('student-call-name')),
                    _NameRow(label: 'Urdu name', value: student.urduName, valueKey: const Key('student-urdu-name')),
                  ],
                ),
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            Card(
              key: const Key('student-placement-card'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Class, section and roll', style: theme.textTheme.titleMedium),
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text(
                      [
                        if (student.academicYear.isNotEmpty) student.academicYear,
                        if (student.classLabel.isNotEmpty) student.classLabel,
                        if (student.sectionLabel.isNotEmpty) 'Section ${student.sectionLabel}',
                        if (student.rollNumber.isNotEmpty) 'Roll ${student.rollNumber}',
                      ].join(' · '),
                      key: const Key('student-placement'),
                      style: theme.textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x5),
            Text('Guardians and rights', style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            if (student.guardians.isEmpty)
              const Text('No guardian is linked yet.', key: Key('student-no-guardians'))
            else
              for (final guardian in student.guardians) _GuardianCard(guardian: guardian),
            const SizedBox(height: CampusCoreSpacing.x5),
            Text('Identity reviews', style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            if (data.reviews.isEmpty)
              const Text('No identity change has been requested.', key: Key('student-no-reviews'))
            else
              for (final review in data.reviews)
                _ReviewCard(
                  review: review,
                  actorId: widget.actorId,
                  canWrite: widget.canWrite,
                  busy: _busy,
                  onApprove: () => _decide(review, true),
                  onReject: () => _decide(review, false),
                ),
          ],
        );
      },
    );
  }
}

class _NameRow extends StatelessWidget {
  const _NameRow({required this.label, required this.value, required this.valueKey});

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 110, child: Text(label, style: theme.textTheme.labelMedium)),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              key: valueKey,
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ],
      ),
    );
  }
}

class _GuardianCard extends StatelessWidget {
  const _GuardianCard({required this.guardian});

  final Guardian guardian;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rights = guardian.rights;
    final flags = <(String, String, bool)>[
      ('fees', 'Fees', rights.fees),
      ('results', 'Results', rights.results),
      ('pickup', 'Pickup', rights.pickup),
      ('emergency', 'Emergency call', rights.emergencyCall),
      ('custody', 'Custody', rights.custody),
      ('medical', 'Medical', rights.medical),
      ('consent', 'Consent', rights.consent),
    ];
    return Card(
      key: Key('student-guardian-${guardian.id}'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${guardian.displayName}${guardian.isPrimary ? ' · primary' : ''}',
              style: theme.textTheme.titleSmall,
            ),
            Text(
              [
                guardian.relationship,
                if (guardian.phoneE164.isNotEmpty) guardian.phoneE164,
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              children: [
                for (final flag in flags)
                  Chip(
                    key: Key('guardian-right-${flag.$1}-${guardian.id}'),
                    label: Text('${flag.$2}: ${flag.$3 ? 'yes' : 'no'}'),
                  ),
              ],
            ),
            if (rights.notes.trim().isNotEmpty)
              Text(rights.notes, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.review,
    required this.actorId,
    required this.canWrite,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final IdentityChangeRequest review;
  final String actorId;
  final bool canWrite;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actor = actorId.trim();
    final requestedByActor = actor.isNotEmpty && review.requestedBy == actor;
    final waitingForOther = review.isPending && requestedByActor;
    final canDecide = canWrite && review.isPending && actor.isNotEmpty && !requestedByActor;
    return Card(
      key: Key('student-review-${review.id}'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(review.state.name, style: theme.textTheme.titleSmall),
                const SizedBox(width: CampusCoreSpacing.x2),
                Text('revision ${review.baseRevision}', style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x1),
            for (final line in review.proposedSummary) Text(line, style: theme.textTheme.bodyMedium),
            if (review.reason.isNotEmpty)
              Text('Reason: ${review.reason}', style: theme.textTheme.bodySmall),
            if (review.isPending && waitingForOther)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  'Another person must review this change.',
                  key: Key('student-review-waiting-${review.id}'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (review.isPending && !canDecide && !waitingForOther)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  'A signed-in staff member with write access must decide this change.',
                  key: Key('student-review-no-action-${review.id}'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (canDecide) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Wrap(
                spacing: CampusCoreSpacing.x2,
                children: [
                  FilledButton(
                    key: Key('student-review-approve-${review.id}'),
                    onPressed: busy ? null : onApprove,
                    child: const Text('Approve'),
                  ),
                  OutlinedButton(
                    key: Key('student-review-reject-${review.id}'),
                    onPressed: busy ? null : onReject,
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChangeInput {
  const _ChangeInput({
    this.legalName,
    this.callName,
    this.urduName,
    required this.reason,
  });

  final String? legalName;
  final String? callName;
  final String? urduName;
  final String reason;
}

class _IdentityChangeDialog extends StatefulWidget {
  const _IdentityChangeDialog();

  @override
  State<_IdentityChangeDialog> createState() => _IdentityChangeDialogState();
}

class _IdentityChangeDialogState extends State<_IdentityChangeDialog> {
  final TextEditingController _legal = TextEditingController();
  final TextEditingController _call = TextEditingController();
  final TextEditingController _urdu = TextEditingController();
  final TextEditingController _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _legal.dispose();
    _call.dispose();
    _urdu.dispose();
    _reason.dispose();
    super.dispose();
  }

  String? _value(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  void _submit() {
    final legal = _value(_legal);
    final call = _value(_call);
    final urdu = _value(_urdu);
    if (legal == null && call == null && urdu == null) {
      setState(() => _error = 'Enter at least one name to change.');
      return;
    }
    final reason = _reason.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'A review needs a short reason.');
      return;
    }
    Navigator.of(context).pop(_ChangeInput(
      legalName: legal,
      callName: call,
      urduName: urdu,
      reason: reason,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Request identity change'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'The record changes only after a second person approves the request.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            TextField(
              key: const Key('student-change-legal'),
              controller: _legal,
              decoration: const InputDecoration(labelText: 'New legal name (optional)'),
            ),
            TextField(
              key: const Key('student-change-call'),
              controller: _call,
              decoration: const InputDecoration(labelText: 'New call name (optional)'),
            ),
            TextField(
              key: const Key('student-change-urdu'),
              controller: _urdu,
              decoration: const InputDecoration(labelText: 'New Urdu name (optional)'),
            ),
            TextField(
              key: const Key('student-change-reason'),
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            if (_error != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                _error!,
                key: const Key('student-change-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('student-change-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('student-change-confirm'),
          onPressed: _submit,
          child: const Text('Send for review'),
        ),
      ],
    );
  }
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({required this.approve});

  final bool approve;

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final TextEditingController _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final reason = _reason.text.trim();
    if (!widget.approve && reason.isEmpty) {
      setState(() => _error = 'A rejection needs a short reason.');
      return;
    }
    Navigator.of(context).pop(reason);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.approve ? 'Approve identity change' : 'Reject identity change'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('student-decision-reason'),
              controller: _reason,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.approve ? 'Note (optional)' : 'Reason',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(_error!, key: const Key('student-decision-error')),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('student-decision-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('student-decision-confirm'),
          onPressed: _submit,
          child: Text(widget.approve ? 'Approve' : 'Reject'),
        ),
      ],
    );
  }
}
