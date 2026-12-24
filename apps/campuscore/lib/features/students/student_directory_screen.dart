import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'student_models.dart';
import 'student_repository.dart';

/// Student directory for DAY-01. Search by name or admission number, then open
/// the Student 360 record. The server limits the result and enforces the branch.
class StudentDirectoryScreen extends StatefulWidget {
  const StudentDirectoryScreen({
    super.key,
    required this.repository,
    required this.onOpen,
    this.onImport,
  });

  final StudentRepository repository;
  final ValueChanged<String> onOpen;
  final VoidCallback? onImport;

  @override
  State<StudentDirectoryScreen> createState() => _StudentDirectoryScreenState();
}

class _StudentDirectoryScreenState extends State<StudentDirectoryScreen> {
  final TextEditingController _search = TextEditingController();
  late Future<List<StudentRecord>> _future = widget.repository.listStudents('')..ignore();
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    setState(() {
      _error = null;
      _future = widget.repository.listStudents(_search.text)..ignore();
    });
  }

  Future<void> _open(StudentRecord student) async {
    setState(() => _error = null);
    try {
      widget.onOpen(student.id);
    } on StudentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: 'Students',
          subtitle: 'Search by legal, call or Urdu name, or admission number. Open a record for Student 360.',
          actions: [
            if (widget.onImport != null) ...[
              OutlinedButton.icon(
                key: const Key('student-directory-import'),
                onPressed: widget.onImport,
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: const Text('Bulk import'),
              ),
              const SizedBox(width: CampusCoreSpacing.x2),
            ],
            FilledButton.icon(
              key: const Key('student-directory-search-button'),
              onPressed: _load,
              icon: const Icon(Icons.search, size: 18),
              label: const Text('Search'),
            ),
          ],
        ),
        TextField(
          key: const Key('student-directory-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _load(),
          decoration: const InputDecoration(
            labelText: 'Student name or admission number',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: CampusCoreSpacing.x2),
          Text(
            _error!,
            key: const Key('student-directory-form-error'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: CampusCoreSemantic.of(context).dangerFg,
            ),
          ),
        ],
        const SizedBox(height: CampusCoreSpacing.x4),
        FutureBuilder<List<StudentRecord>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(CampusCoreSpacing.x6),
                  child: CircularProgressIndicator(key: Key('student-directory-loading')),
                ),
              );
            }
            if (snapshot.hasError) {
              return CampusCoreEmptyState(
                key: const Key('student-directory-error'),
                title: 'The student list did not load',
                description: snapshot.error is StudentRepositoryException
                    ? (snapshot.error as StudentRepositoryException).message
                    : 'Check the connection and try again.',
                icon: Icons.error_outline,
                action: FilledButton(
                  key: const Key('student-directory-retry'),
                  onPressed: _load,
                  child: const Text('Try again'),
                ),
              );
            }
            final students = snapshot.data ?? const <StudentRecord>[];
            if (students.isEmpty) {
              return const CampusCoreEmptyState(
                key: Key('student-directory-empty'),
                title: 'No student found',
                description: 'Check the spelling or search by admission number.',
                icon: Icons.person_search_outlined,
              );
            }
            return Column(
              children: [
                for (final student in students)
                  Card(
                    child: ListTile(
                      key: Key('student-directory-${student.id}'),
                      leading: const Icon(Icons.person_outline),
                      title: Text(student.displayName(DisplayNameRule.legal)),
                      subtitle: Text(
                        [
                          'Admission ${student.admissionNumber}',
                          if (student.classLabel.isNotEmpty) student.classLabel,
                          if (student.sectionLabel.isNotEmpty) 'Section ${student.sectionLabel}',
                          if (student.rollNumber.isNotEmpty) 'Roll ${student.rollNumber}',
                        ].join(' · '),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(student),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
