import 'package:material_ui/material_ui.dart';

import 'academics_models.dart';
import 'academics_repository.dart';

/// Bulk report card generation form (E-04). Teachers enter one class and term,
/// then add students and their subject lines. The batch is queued with one
/// operation id, so repeated offline taps reuse the queued batch.
class ReportBatchScreen extends StatefulWidget {
  const ReportBatchScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final AcademicsRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<ReportBatchScreen> createState() => _ReportBatchScreenState();
}

class _SubjectForm {
  final name = TextEditingController();
  final maxMarks = TextEditingController(text: '10000');
  final marks = TextEditingController();
  final reason = TextEditingController();
  String status = 'present';

  void dispose() {
    name.dispose();
    maxMarks.dispose();
    marks.dispose();
    reason.dispose();
  }
}

class _StudentForm {
  final id = TextEditingController();
  final name = TextEditingController();
  final roll = TextEditingController();
  final attendancePresent = TextEditingController(text: '0');
  final attendanceTotal = TextEditingController(text: '0');
  final remarks = TextEditingController();
  final subjects = <_SubjectForm>[_SubjectForm()];

  void dispose() {
    id.dispose();
    name.dispose();
    roll.dispose();
    attendancePresent.dispose();
    attendanceTotal.dispose();
    remarks.dispose();
    for (final subject in subjects) {
      subject.dispose();
    }
  }
}

class _ReportBatchScreenState extends State<ReportBatchScreen> {
  final _term = TextEditingController();
  final _classLabel = TextEditingController();
  final _students = <_StudentForm>[_StudentForm()];
  String _template = 'en';
  String? _operationId;
  String? _notice;
  bool _busy = false;

  @override
  void dispose() {
    _term.dispose();
    _classLabel.dispose();
    for (final student in _students) {
      student.dispose();
    }
    super.dispose();
  }

  bool _urdu(BuildContext context) =>
      widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  void _addStudent() {
    setState(() => _students.add(_StudentForm()));
  }

  void _removeStudent(int index) {
    if (_students.length == 1) return;
    final removed = _students.removeAt(index);
    removed.dispose();
    setState(() {});
  }

  int? _parseInt(TextEditingController controller) => int.tryParse(controller.text.trim());

  Future<void> _generate() async {
    if (!widget.canWrite || _busy) return;
    final term = _term.text.trim();
    final classLabel = _classLabel.text.trim();
    if (term.isEmpty || classLabel.isEmpty) {
      setState(() => _notice = _t(context, 'Term and class are required.', 'مدت اور کلاس لازمی ہیں۔'));
      return;
    }
    final students = <StudentReportInput>[];
    for (var i = 0; i < _students.length; i++) {
      final student = _students[i];
      final id = student.id.text.trim();
      final name = student.name.text.trim();
      if (id.isEmpty || name.isEmpty) {
        setState(() => _notice = _t(context, 'Each student needs an id and name.', 'ہر طالب علم کا آئی ڈی اور نام لازمی ہے۔'));
        return;
      }
      final present = _parseInt(student.attendancePresent) ?? 0;
      final total = _parseInt(student.attendanceTotal) ?? 0;
      if (present < 0 || total < 0 || present > total) {
        setState(() => _notice = _t(context, 'Attendance values are invalid.', 'حاضری کی قدریں درست نہیں۔'));
        return;
      }
      final subjects = <SubjectInput>[];
      for (final subject in student.subjects) {
        final subjectName = subject.name.text.trim();
        if (subjectName.isEmpty) {
          setState(() => _notice = _t(context, 'Each subject needs a name.', 'ہر مضمون کا نام لازمی ہے۔'));
          return;
        }
        if (subject.status != 'present') {
          if (subject.reason.text.trim().isEmpty) {
            setState(() => _notice = _t(context, 'An exempt or absent subject needs a reason.', 'مستثنیٰ یا غیر حاضر مضمون کی وجہ لازمی ہے۔'));
            return;
          }
          subjects.add(SubjectInput(
            name: subjectName,
            status: subject.status,
            reason: subject.reason.text.trim(),
          ));
          continue;
        }
        final maxMarks = _parseInt(subject.maxMarks);
        final marks = _parseInt(subject.marks);
        if (maxMarks == null || maxMarks <= 0 || marks == null || marks < 0 || marks > maxMarks) {
          setState(() => _notice = _t(context, 'Enter valid marks x100 for every subject (for example 8500 = 85.00).', 'ہر مضمون کے لیے درست نمبر x100 درج کریں (مثلاً 8500 = 85.00)۔'));
          return;
        }
        subjects.add(SubjectInput(name: subjectName, maxMarksX100: maxMarks, marksX100: marks));
      }
      students.add(StudentReportInput(
        studentId: id,
        studentName: name,
        rollNumber: student.roll.text.trim(),
        attendancePresent: present,
        attendanceTotal: total,
        remarks: student.remarks.text.trim(),
        subjects: subjects,
      ));
    }
    final operationId = _operationId ??= newAcademicsOperationId();
    final input = ReportCardBatchInput(
      term: term,
      classLabel: classLabel,
      template: _template,
      operationId: operationId,
      students: students,
    );
    setState(() => _busy = true);
    final result = await widget.repository.queueReportCards(input);
    if (!mounted) return;
    final stillQueued = widget.repository
        .pending()
        .reportCards
        .any((item) => item.operationId == operationId);
    setState(() {
      _busy = false;
      if (stillQueued) {
        _notice = _t(context, 'Saved offline. The report card batch will generate when the server is reachable.', 'آف لائن محفوظ ہو گیا۔ سرور دستیاب ہونے پر رپورٹ کارڈ بنیں گے۔');
      } else {
        _operationId = null;
        _notice = result.lastError == null
            ? _t(context, 'Report cards generated.', 'رپورٹ کارڈ تیار ہو گئے۔')
            : result.lastError;
      }
    });
    if (!stillQueued && result.lastError == null && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final theme = Theme.of(context);
    final content = Scaffold(
      appBar: AppBar(title: Text(_t(context, 'New report card batch', 'نیا رپورٹ کارڈ بیچ'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.canWrite)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_t(context, 'Read only: your role cannot generate report cards.', 'صرف مطالعہ: آپ کا کردار رپورٹ کارڈ نہیں بنا سکتا۔')),
              ),
            TextField(
              key: const Key('academics-batch-term'),
              controller: _term,
              decoration: InputDecoration(labelText: _t(context, 'Term', 'مدت')),
            ),
            TextField(
              key: const Key('academics-batch-class'),
              controller: _classLabel,
              decoration: InputDecoration(labelText: _t(context, 'Class', 'کلاس')),
            ),
            DropdownButtonFormField<String>(
              key: const Key('academics-batch-template'),
              initialValue: _template,
              decoration: InputDecoration(labelText: _t(context, 'Template', 'سانچہ')),
              items: [
                DropdownMenuItem<String>(value: 'en', child: Text(_t(context, 'English', 'انگریزی'))),
                DropdownMenuItem<String>(value: 'ur', child: Text(_t(context, 'Urdu', 'اردو'))),
              ],
              onChanged: widget.canWrite ? (value) => setState(() => _template = value ?? 'en') : null,
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _students.length; i++) _buildStudent(context, theme, i),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const Key('academics-batch-add-student'),
              onPressed: widget.canWrite && !_busy ? _addStudent : null,
              icon: const Icon(Icons.person_add_outlined),
              label: Text(_t(context, 'Add student', 'طالب علم شامل کریں')),
            ),
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!, key: const Key('academics-batch-notice')),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('academics-batch-generate'),
              onPressed: widget.canWrite && !_busy ? _generate : null,
              icon: const Icon(Icons.assignment_outlined),
              label: Text(_t(context, 'Generate report cards', 'رپورٹ کارڈ بنائیں')),
            ),
          ],
        ),
      ),
    );
    return Directionality(
      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
      child: content,
    );
  }

  Widget _buildStudent(BuildContext context, ThemeData theme, int studentIndex) {
    final student = _students[studentIndex];
    return Card(
      key: Key('academics-batch-student-$studentIndex'),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_t(context, 'Student', 'طالب علم')} ${studentIndex + 1}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (_students.length > 1)
                  IconButton(
                    key: Key('academics-batch-remove-student-$studentIndex'),
                    tooltip: _t(context, 'Remove student', 'طالب علم ہٹائیں'),
                    onPressed: widget.canWrite && !_busy ? () => _removeStudent(studentIndex) : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
              ],
            ),
            TextField(
              key: Key('academics-batch-student-$studentIndex-id'),
              controller: student.id,
              decoration: InputDecoration(labelText: _t(context, 'Student id', 'طالب علم آئی ڈی')),
            ),
            TextField(
              key: Key('academics-batch-student-$studentIndex-name'),
              controller: student.name,
              decoration: InputDecoration(labelText: _t(context, 'Student name', 'طالب علم کا نام')),
            ),
            TextField(
              key: Key('academics-batch-student-$studentIndex-roll'),
              controller: student.roll,
              decoration: InputDecoration(labelText: _t(context, 'Roll number', 'رول نمبر')),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('academics-batch-student-$studentIndex-att-present'),
                    controller: student.attendancePresent,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: _t(context, 'Present days', 'حاضر دن')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: Key('academics-batch-student-$studentIndex-att-total'),
                    controller: student.attendanceTotal,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: _t(context, 'Total days', 'کل دن')),
                  ),
                ),
              ],
            ),
            TextField(
              key: Key('academics-batch-student-$studentIndex-remarks'),
              controller: student.remarks,
              decoration: InputDecoration(labelText: _t(context, 'Remarks', 'تبصرے')),
            ),
            const SizedBox(height: 6),
            for (var j = 0; j < student.subjects.length; j++)
              _buildSubject(context, studentIndex, j, student.subjects[j]),
            OutlinedButton.icon(
              key: Key('academics-batch-add-subject-$studentIndex'),
              onPressed: widget.canWrite && !_busy
                  ? () => setState(() => student.subjects.add(_SubjectForm()))
                  : null,
              icon: const Icon(Icons.add_outlined, size: 18),
              label: Text(_t(context, 'Add subject', 'مضمون شامل کریں')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubject(BuildContext context, int studentIndex, int subjectIndex, _SubjectForm subject) {
    final prefix = 'academics-batch-subject-$studentIndex-$subjectIndex';
    return Container(
      key: Key(prefix),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          TextField(
            key: Key('$prefix-name'),
            controller: subject.name,
            decoration: InputDecoration(labelText: _t(context, 'Subject', 'مضمون')),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: Key('$prefix-max'),
                  controller: subject.maxMarks,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: _t(context, 'Max x100', 'زیادہ سے زیادہ x100')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: Key('$prefix-marks'),
                  controller: subject.marks,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: _t(context, 'Marks x100', 'نمبر x100')),
                ),
              ),
            ],
          ),
          DropdownButtonFormField<String>(
            key: Key('$prefix-status'),
            initialValue: subject.status,
            decoration: InputDecoration(labelText: _t(context, 'Status', 'حالت')),
            items: [
              DropdownMenuItem<String>(value: 'present', child: Text(_t(context, 'Present', 'حاضر'))),
              DropdownMenuItem<String>(value: 'exempt', child: Text(_t(context, 'Exempt', 'مستثنیٰ'))),
              DropdownMenuItem<String>(value: 'absent', child: Text(_t(context, 'Absent', 'غیر حاضر'))),
            ],
            onChanged: widget.canWrite
                ? (value) => setState(() => subject.status = value ?? 'present')
                : null,
          ),
          if (subject.status != 'present')
            TextField(
              key: Key('$prefix-reason'),
              controller: subject.reason,
              decoration: InputDecoration(labelText: _t(context, 'Approved reason', 'منظور شدہ وجہ')),
            ),
        ],
      ),
    );
  }
}
