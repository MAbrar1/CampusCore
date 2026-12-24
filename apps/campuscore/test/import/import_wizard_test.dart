import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/import/import_models.dart';
import 'package:campuscore_app/features/import/import_repository.dart';
import 'package:campuscore_app/features/import/import_wizard_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _header =
    'admission_number,legal_name,call_name,urdu_name,academic_year,class_label,section_label,roll_number';

/// A small in-memory repository that validates the same required columns as
/// the server, so the wizard tests exercise preview, commit and re-run for real.
class _FakeImportRepository implements StudentImportRepository {
  final Map<String, String> stored = <String, String>{};
  int previewCalls = 0;
  int commitCalls = 0;
  Map<String, String> lastMapping = <String, String>{};

  _Rows _parse(String csv, Map<String, String> mapping) {
    final lines = csv
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final headers = lines.isEmpty ? const <String>[] : lines.first.split(',');
    final columns = <String, int>{};
    for (final entry in mapping.entries) {
      if (entry.value == 'ignore') continue;
      final index = headers.indexOf(entry.key);
      if (index >= 0) columns[entry.value] = index;
    }
    String cell(List<String> cells, String field) {
      final index = columns[field];
      if (index == null || index >= cells.length) return '';
      return cells[index].trim();
    }

    final rows = <String>[];
    final errors = <ImportRowError>[];
    final seen = <String, int>{};
    var total = 0;
    for (var i = 1; i < lines.length; i++) {
      final rowNumber = i + 1;
      final cells = lines[i].split(',');
      total++;
      final admission = cell(cells, 'admission_number');
      final legal = cell(cells, 'legal_name');
      String? reason;
      if (admission.isEmpty) {
        reason = 'admission number is required';
      } else if (legal.isEmpty) {
        reason = 'legal name is required';
      } else if (seen.containsKey(admission)) {
        reason = 'duplicate admission number $admission in this file (first at row ${seen[admission]})';
      }
      if (reason != null) {
        errors.add(ImportRowError(row: rowNumber, admissionNumber: admission, reason: reason));
        continue;
      }
      seen[admission] = rowNumber;
      rows.add(admission);
    }
    return _Rows(rows: rows, errors: errors, total: total);
  }

  @override
  Future<ImportReport> previewCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async {
    previewCalls++;
    lastMapping = Map<String, String>.from(mapping);
    final parsed = _parse(csv, mapping);
    var existing = 0;
    var fresh = 0;
    for (final admission in parsed.rows) {
      if (stored.containsKey(admission)) {
        existing++;
      } else {
        fresh++;
      }
    }
    return ImportReport(
      dryRun: true,
      totalRows: parsed.total,
      validRows: parsed.rows.length,
      newRows: fresh,
      existingRows: existing,
      importedRows: 0,
      failedRows: parsed.errors.length,
      chunks: 0,
      errors: parsed.errors,
    );
  }

  @override
  Future<ImportReport> commitCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async {
    commitCalls++;
    lastMapping = Map<String, String>.from(mapping);
    final parsed = _parse(csv, mapping);
    var existing = 0;
    var imported = 0;
    for (final admission in parsed.rows) {
      if (stored.containsKey(admission)) {
        existing++;
      } else {
        stored[admission] = admission;
        imported++;
      }
    }
    return ImportReport(
      dryRun: false,
      totalRows: parsed.total,
      validRows: parsed.rows.length,
      newRows: imported,
      existingRows: existing,
      importedRows: imported,
      failedRows: parsed.errors.length,
      chunks: imported == 0 ? 0 : 1,
      errors: parsed.errors,
    );
  }
}

class _Rows {
  const _Rows({required this.rows, required this.errors, required this.total});

  final List<String> rows;
  final List<ImportRowError> errors;
  final int total;
}

const String _csv = '$_header\n'
    'ADM-1,Legal One,Call One,,2026-2027,Grade 5,A,1\n'
    'ADM-2,,Call Two,,2026-2027,Grade 5,A,2\n'
    'ADM-3,Legal Three,Call Three,,2026-2027,Grade 5,A,3\n'
    'ADM-1,Duplicate One,,,2026-2027,Grade 5,A,4\n';

Widget _wrap(Widget child) => MaterialApp(
      theme: CampusCoreTheme.light(),
      home: Scaffold(body: child),
    );

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<_FakeImportRepository> _pumpWizard(WidgetTester tester) async {
  _tallWindow(tester);
  final repository = _FakeImportRepository();
  await tester.pumpWidget(_wrap(ImportWizardScreen(repository: repository)));
  await tester.pumpAndSettle();
  return repository;
}

void main() {
  testWidgets('preview is a dry run and lists bad rows with row numbers and reasons', (tester) async {
    final repository = await _pumpWizard(tester);
    final commit = tester.widget<FilledButton>(find.byKey(const Key('import-commit')));
    expect(commit.onPressed, isNull);

    await tester.enterText(find.byKey(const Key('import-csv')), _csv);
    await tester.tap(find.byKey(const Key('import-read-columns')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-header-admission_number')), findsOneWidget);
    expect(find.byKey(const Key('import-header-legal_name')), findsOneWidget);

    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();

    expect(repository.previewCalls, 1);
    expect(repository.commitCalls, 0);
    expect(repository.stored, isEmpty);
    expect(repository.lastMapping['admission_number'], 'admission_number');
    expect(repository.lastMapping['legal_name'], 'legal_name');
    expect(find.byKey(const Key('import-report')), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.byKey(const Key('import-error-row-3')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('import-error-row-3'))).data,
      contains('legal name is required'),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('import-error-row-5'))).data,
      contains('duplicate admission number ADM-1'),
    );
    expect(find.text('Imported'), findsOneWidget);
  });

  testWidgets('commit imports valid rows and a re-run creates no duplicates', (tester) async {
    final repository = await _pumpWizard(tester);
    await tester.enterText(find.byKey(const Key('import-csv')), _csv);
    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('import-commit')));
    await tester.pumpAndSettle();

    expect(repository.commitCalls, 1);
    expect(repository.stored.keys, unorderedEquals(<String>['ADM-1', 'ADM-3']));
    expect(find.text('Import result'), findsOneWidget);
    expect(find.byKey(const Key('import-error-row-3')), findsOneWidget);
    expect(find.byKey(const Key('import-error-row-5')), findsOneWidget);

    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-nothing-new')), findsOneWidget);

    await tester.tap(find.byKey(const Key('import-commit')));
    await tester.pumpAndSettle();

    expect(repository.commitCalls, 2);
    expect(repository.stored.length, 2);
    expect(find.textContaining('The re-run created no duplicates.'), findsOneWidget);
  });

  testWidgets('a CSV without the required mapped columns is refused before any request', (tester) async {
    final repository = await _pumpWizard(tester);
    await tester.enterText(find.byKey(const Key('import-csv')), 'Adm #,Student Name\nADM-1,Legal One\n');
    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('import-error')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('import-error'))).data,
      contains('Map admission number and legal name'),
    );
    expect(repository.previewCalls, 0);
    expect(repository.commitCalls, 0);
  });

  testWidgets('editing the CSV clears the old columns and report', (tester) async {
    await _pumpWizard(tester);
    await tester.enterText(find.byKey(const Key('import-csv')), _csv);
    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-header-legal_name')), findsOneWidget);
    expect(find.byKey(const Key('import-report')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('import-csv')), '$_csv\n');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-header-legal_name')), findsNothing);
    expect(find.byKey(const Key('import-report')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-commit'))).onPressed, isNull);
  });

  testWidgets('the import route opens from the shell and the directory for a writer', (tester) async {
    _tallWindow(tester);
    final repository = _FakeImportRepository();
    await tester.pumpWidget(CampusCoreApp(
      initialLocation: '/students/import',
      roles: const {TenantRole.registrar},
      importRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-csv')), findsOneWidget);

    await tester.pumpWidget(CampusCoreApp(
      key: UniqueKey(),
      initialLocation: '/students',
      roles: const {TenantRole.registrar},
      importRepository: repository,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('student-directory-import')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-csv')), findsOneWidget);
  });

  testWidgets('a role without students.write cannot open the import route', (tester) async {
    _tallWindow(tester);
    await tester.pumpWidget(CampusCoreApp(
      initialLocation: '/students/import',
      roles: const {TenantRole.teacher},
      importRepository: _FakeImportRepository(),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('import-csv')), findsNothing);
  });

  test('HTTP repository sends the branch, CSV and mapping and keeps the server error code', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? auth;
    Map<String, Object?>? received;
    var status = 200;
    var reply = <String, Object?>{
      'dryRun': true,
      'totalRows': 4,
      'validRows': 2,
      'newRows': 2,
      'existingRows': 0,
      'importedRows': 0,
      'failedRows': 2,
      'chunks': 0,
      'errors': [
        {'row': 3, 'admissionNumber': 'ADM-2', 'reason': 'legal name is required'},
      ],
    };
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      received = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });

    final repository = HttpStudentImportRepository(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );
    final report = await repository.previewCsv(
      csv: _csv,
      mapping: const {'admission_number': 'admission_number', 'legal_name': 'legal_name'},
    );
    expect(auth, 'Bearer token-1');
    expect(received?['branchId'], 'branch-1');
    expect(received?['csv'], _csv);
    expect((received?['mapping'] as Map)['legal_name'], 'legal_name');
    expect(report.dryRun, isTrue);
    expect(report.failedRows, 2);
    expect(report.errors.single.row, 3);

    status = 403;
    reply = <String, Object?>{'code': 'branch_scope', 'detail': 'The token is not valid for this branch.'};
    await expectLater(
      repository.commitCsv(csv: _csv, mapping: const {}),
      throwsA(
        isA<ImportRepositoryException>()
            .having((error) => error.code, 'code', 'branch_scope')
            .having((error) => error.message, 'message', contains('not valid for this branch')),
      ),
    );
  });

  test('CSV header reader handles quotes, BOM and alias suggestions', () {
    expect(importCsvHeaders('\ufeff"Adm #","Student Name"\n1,2'), ['Adm #', 'Student Name']);
    expect(defaultImportMapping(['Admission No', 'Student Name', 'Preferred']), {
      'Admission No': 'admission_number',
      'Student Name': 'legal_name',
      'Preferred': 'call_name',
    });
  });
}
