import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/import/import_models.dart';
import 'package:campuscore_app/features/import/import_repository.dart';
import 'package:campuscore_app/features/import/import_wizard_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _header =
    'admission_number,legal_name,call_name,urdu_name,academic_year,class_label,section_label,roll_number';
const String _urduHeader =
    'داخلہ نمبر,طالب علم کا نام,عرفی نام,اردو نام,تعلیمی سال,کلاس,سیکشن,رول نمبر';
const String _spreadsheetCsv =
    '$_urduHeader\n'
    'ADM-701,محمد علی,Muhammad Ali,محمد علی,2026-2027,Grade 5,A,1\n'
    'ADM-702,Sara Khan,Sara,سارہ خان,2026-2027,Grade 5,A,2\n';

/// A small in-memory repository that validates the same required columns as
/// the server, so the wizard tests exercise analyze, preview, commit, undo and
/// re-run for real.
class _FakeImportRepository implements StudentImportRepository {
  final Map<String, String> stored = <String, String>{};
  final Map<String, List<String>> _bundleRows = <String, List<String>>{};
  final Set<String> _undoneBundles = <String>{};
  int previewCalls = 0;
  int commitCalls = 0;
  int analyzeCalls = 0;
  int undoSeq = 0;
  Map<String, String> lastMapping = <String, String>{};
  ImportPayload? lastPayload;
  String? lastUndoBundleId;

  List<String> _lines(String csv) => csv
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  _Rows _parse(String csv, Map<String, String> mapping) {
    final lines = _lines(csv);
    final headers = lines.isEmpty
        ? const <String>[]
        : lines.first.split(',').map((h) => h.trim()).toList();
    final columns = <String, int>{};
    for (final entry in mapping.entries) {
      if (entry.value == 'ignore') continue;
      final index = headers.indexOf(entry.key.trim());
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
      final cells = lines[i].split(',').map((c) => c.trim()).toList();
      total++;
      final admission = cell(cells, 'admission_number');
      final legal = cell(cells, 'legal_name');
      String? reason;
      if (admission.isEmpty) {
        reason = 'admission number is required';
      } else if (legal.isEmpty) {
        reason = 'legal name is required';
      } else if (seen.containsKey(admission)) {
        reason =
            'duplicate admission number $admission in this file (first at row ${seen[admission]})';
      }
      if (reason != null) {
        errors.add(
          ImportRowError(
            row: rowNumber,
            admissionNumber: admission,
            reason: reason,
          ),
        );
        continue;
      }
      seen[admission] = rowNumber;
      rows.add(admission);
    }
    return _Rows(rows: rows, errors: errors, total: total);
  }

  String _csvOf(ImportPayload payload) =>
      payload.isSpreadsheet ? _spreadsheetCsv : payload.csv;

  @override
  Future<ImportAnalysis> analyze(ImportPayload payload) async {
    analyzeCalls++;
    final csv = _csvOf(payload);
    final headers = importCsvHeaders(csv);
    final suggestions = suggestImportMapping(headers);
    final targets = suggestions.map((item) => item.target).toSet();
    return ImportAnalysis(
      format: payload.isSpreadsheet ? 'xlsx' : 'csv',
      headers: headers,
      suggestions: suggestions,
      missingRequired: <String>[
        if (!targets.contains('admission_number')) 'admission_number',
        if (!targets.contains('legal_name')) 'legal_name',
      ],
      mergedCells: payload.isSpreadsheet ? 2 : 0,
    );
  }

  @override
  Future<ImportReport> preview({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async {
    previewCalls++;
    lastPayload = payload;
    lastMapping = Map<String, String>.from(mapping);
    final parsed = _parse(_csvOf(payload), mapping);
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
  Future<ImportReport> commit({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async {
    commitCalls++;
    lastPayload = payload;
    lastMapping = Map<String, String>.from(mapping);
    final parsed = _parse(_csvOf(payload), mapping);
    var existing = 0;
    var imported = 0;
    final importedAdmissions = <String>[];
    for (final admission in parsed.rows) {
      if (stored.containsKey(admission)) {
        existing++;
      } else {
        stored[admission] = admission;
        importedAdmissions.add(admission);
        imported++;
      }
    }
    ImportUndoBundle? bundle;
    if (importedAdmissions.isNotEmpty) {
      undoSeq++;
      final id = 'bundle-$undoSeq';
      _bundleRows[id] = importedAdmissions;
      bundle = ImportUndoBundle(
        id: id,
        status: 'active',
        importedRows: imported,
        createdBy: 'registrar-1',
        createdAt: '2027-06-01T09:00:00Z',
      );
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
      undoBundle: bundle,
    );
  }

  @override
  Future<ImportUndoBundle> undo({required String bundleId}) async {
    lastUndoBundleId = bundleId;
    final rows = _bundleRows[bundleId];
    if (rows == null) {
      throw const ImportRepositoryException(
        'not_found',
        'The undo bundle was not found.',
      );
    }
    if (_undoneBundles.contains(bundleId)) {
      throw const ImportRepositoryException(
        'bundle_already_undone',
        'The undo bundle was already undone.',
      );
    }
    _undoneBundles.add(bundleId);
    for (final admission in rows) {
      stored.remove(admission);
    }
    return ImportUndoBundle(
      id: bundleId,
      status: 'undone',
      importedRows: rows.length,
      removedRows: rows.length,
      undoneBy: 'registrar-1',
      undoneAt: '2027-06-01T09:05:00Z',
    );
  }
}

class _Rows {
  const _Rows({required this.rows, required this.errors, required this.total});

  final List<String> rows;
  final List<ImportRowError> errors;
  final int total;
}

const String _csv =
    '$_header\n'
    'ADM-1,Legal One,Call One,,2026-2027,Grade 5,A,1\n'
    'ADM-2,,Call Two,,2026-2027,Grade 5,A,2\n'
    'ADM-3,Legal Three,Call Three,,2026-2027,Grade 5,A,3\n'
    'ADM-1,Duplicate One,,,2026-2027,Grade 5,A,4\n';

Widget _wrap(Widget child) => MaterialApp(
  theme: CampusCoreTheme.light(),
  home: Scaffold(body: child),
);

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 3200);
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
  testWidgets(
    'preview is a dry run, suggests mappings and lists bad rows with reasons',
    (tester) async {
      final repository = await _pumpWizard(tester);
      final commit = tester.widget<FilledButton>(
        find.byKey(const Key('import-commit')),
      );
      expect(commit.onPressed, isNull);

      await tester.enterText(find.byKey(const Key('import-csv')), _csv);
      await tester.tap(find.byKey(const Key('import-read-columns')));
      await tester.pumpAndSettle();
      expect(repository.analyzeCalls, 1);
      expect(
        find.byKey(const Key('import-header-admission_number')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('import-header-legal_name')), findsOneWidget);
      expect(
        find.byKey(const Key('import-suggestion-admission_number')),
        findsOneWidget,
      );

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
    },
  );

  testWidgets('commit imports valid rows and a re-run creates no duplicates', (
    tester,
  ) async {
    final repository = await _pumpWizard(tester);
    await tester.enterText(find.byKey(const Key('import-csv')), _csv);
    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('import-commit')));
    await tester.pumpAndSettle();

    expect(repository.commitCalls, 1);
    expect(repository.stored.keys, unorderedEquals(<String>['ADM-1', 'ADM-3']));
    expect(find.text('Import result'), findsOneWidget);
    expect(find.byKey(const Key('import-undo-bundle')), findsOneWidget);
    expect(find.byKey(const Key('import-undo')), findsOneWidget);
    expect(find.byKey(const Key('import-error-row-3')), findsOneWidget);
    expect(find.byKey(const Key('import-error-row-5')), findsOneWidget);

    await tester.tap(find.byKey(const Key('import-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-nothing-new')), findsOneWidget);

    await tester.tap(find.byKey(const Key('import-commit')));
    await tester.pumpAndSettle();

    expect(repository.commitCalls, 2);
    expect(repository.stored.length, 2);
    expect(
      find.textContaining('The re-run created no duplicates.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a merged Urdu spreadsheet is previewed, committed with an undo bundle and undone',
    (tester) async {
      final repository = await _pumpWizard(tester);
      final dir = Directory.systemTemp.createTempSync('campuscore-import-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}legacy.xlsx')
        ..writeAsBytesSync(<int>[80, 75, 3, 4]);
      await tester.enterText(
        find.byKey(const Key('import-xlsx-path')),
        file.path,
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('import-load-xlsx')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(repository.analyzeCalls, 1);
      expect(find.byKey(const Key('import-header-داخلہ نمبر')), findsOneWidget);
      expect(
        find.byKey(const Key('import-suggestion-داخلہ نمبر')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('import-suggestion-داخلہ نمبر')))
            .data,
        contains('Admission number'),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('import-merged-cells'))).data,
        contains('2 merged cells handled'),
      );

      await tester.tap(find.byKey(const Key('import-preview')));
      await tester.pumpAndSettle();
      expect(repository.previewCalls, 1);
      expect(repository.commitCalls, 0);
      expect(repository.stored, isEmpty);
      expect(repository.lastPayload?.isSpreadsheet, isTrue);
      expect(repository.lastMapping['داخلہ نمبر'], 'admission_number');
      expect(repository.lastMapping['طالب علم کا نام'], 'legal_name');

      await tester.tap(find.byKey(const Key('import-commit')));
      await tester.pumpAndSettle();
      expect(repository.commitCalls, 1);
      expect(
        repository.stored.keys,
        unorderedEquals(<String>['ADM-701', 'ADM-702']),
      );
      expect(find.byKey(const Key('import-undo-bundle')), findsOneWidget);
      expect(find.byKey(const Key('import-undo')), findsOneWidget);

      await tester.tap(find.byKey(const Key('import-undo')));
      await tester.pumpAndSettle();
      expect(repository.lastUndoBundleId, 'bundle-1');
      expect(repository.stored, isEmpty);
      expect(find.byKey(const Key('import-undo-done')), findsOneWidget);
      expect(find.byKey(const Key('import-undo')), findsNothing);
    },
  );

  testWidgets(
    'a CSV without the required mapped columns is refused before any request',
    (tester) async {
      final repository = await _pumpWizard(tester);
      await tester.enterText(
        find.byKey(const Key('import-csv')),
        'X1,X2\nADM-1,Legal One\n',
      );
      await tester.tap(find.byKey(const Key('import-preview')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import-error')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('import-error'))).data,
        contains('Map admission number and legal name'),
      );
      expect(repository.previewCalls, 0);
      expect(repository.commitCalls, 0);
    },
  );

  testWidgets(
    'editing the CSV clears the old columns, report and spreadsheet source',
    (tester) async {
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
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('import-commit')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'the import route opens from the shell and the directory for a writer',
    (tester) async {
      _tallWindow(tester);
      final repository = _FakeImportRepository();
      await tester.pumpWidget(
        CampusCoreApp(
          initialLocation: '/students/import',
          roles: const {TenantRole.registrar},
          importRepository: repository,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import-csv')), findsOneWidget);

      await tester.pumpWidget(
        CampusCoreApp(
          key: UniqueKey(),
          initialLocation: '/students',
          roles: const {TenantRole.registrar},
          importRepository: repository,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('student-directory-import')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import-csv')), findsOneWidget);
    },
  );

  testWidgets('a role without students.write cannot open the import route', (
    tester,
  ) async {
    _tallWindow(tester);
    await tester.pumpWidget(
      CampusCoreApp(
        initialLocation: '/students/import',
        roles: const {TenantRole.teacher},
        importRepository: _FakeImportRepository(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('import-csv')), findsNothing);
  });

  test('HTTP repository sends CSV or spreadsheet, mapping and undo bundle and keeps the server error code', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? auth;
    String? path;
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
        {
          'row': 3,
          'admissionNumber': 'ADM-2',
          'reason': 'legal name is required',
        },
      ],
    };
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      path = request.uri.path;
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
    final report = await repository.preview(
      payload: const ImportPayload.csv(_csv),
      mapping: const {
        'admission_number': 'admission_number',
        'legal_name': 'legal_name',
      },
    );
    expect(auth, 'Bearer token-1');
    expect(path, '/v1/imports/students/preview');
    expect(received?['branchId'], 'branch-1');
    expect(received?['csv'], _csv);
    expect(received?.containsKey('spreadsheetBase64'), isFalse);
    expect((received?['mapping'] as Map)['legal_name'], 'legal_name');
    expect(report.dryRun, isTrue);
    expect(report.failedRows, 2);
    expect(report.errors.single.row, 3);

    reply = <String, Object?>{
      'format': 'xlsx',
      'headers': ['داخلہ نمبر', 'طالب علم کا نام'],
      'suggestions': [
        {
          'source': 'داخلہ نمبر',
          'target': 'admission_number',
          'confidence': 'medium',
        },
        {
          'source': 'طالب علم کا نام',
          'target': 'legal_name',
          'confidence': 'medium',
        },
      ],
      'missingRequired': <String>[],
      'mergedCells': 2,
    };
    final analysis = await repository.analyze(
      const ImportPayload.spreadsheet('UEsDBA=='),
    );
    expect(path, '/v1/imports/students/analyze');
    expect(received?['spreadsheetBase64'], 'UEsDBA==');
    expect(received?.containsKey('csv'), isFalse);
    expect(analysis.format, 'xlsx');
    expect(analysis.mergedCells, 2);
    expect(analysis.suggestions.first.target, 'admission_number');

    reply = <String, Object?>{
      'dryRun': false,
      'totalRows': 2,
      'validRows': 2,
      'newRows': 2,
      'existingRows': 0,
      'importedRows': 2,
      'failedRows': 0,
      'chunks': 1,
      'errors': <Object?>[],
      'undoBundle': {
        'id': 'bundle-1',
        'status': 'active',
        'importedRows': 2,
        'createdBy': 'registrar-1',
      },
    };
    final committed = await repository.commit(
      payload: const ImportPayload.spreadsheet('UEsDBA=='),
      mapping: const {
        'داخلہ نمبر': 'admission_number',
        'طالب علم کا نام': 'legal_name',
      },
    );
    expect(path, '/v1/imports/students/commit');
    expect(committed.undoBundle?.id, 'bundle-1');
    expect(committed.undoBundle?.active, isTrue);

    reply = <String, Object?>{
      'id': 'bundle-1',
      'status': 'undone',
      'importedRows': 2,
      'removedRows': 2,
      'undoneBy': 'registrar-1',
    };
    final undone = await repository.undo(bundleId: 'bundle-1');
    expect(path, '/v1/imports/students/undo');
    expect(received?['bundleId'], 'bundle-1');
    expect(undone.status, 'undone');
    expect(undone.removedRows, 2);
    expect(undone.active, isFalse);

    status = 403;
    reply = <String, Object?>{
      'code': 'branch_scope',
      'detail': 'The token is not valid for this branch.',
    };
    await expectLater(
      repository.commit(
        payload: const ImportPayload.csv(_csv),
        mapping: const {},
      ),
      throwsA(
        isA<ImportRepositoryException>()
            .having((error) => error.code, 'code', 'branch_scope')
            .having(
              (error) => error.message,
              'message',
              contains('not valid for this branch'),
            ),
      ),
    );
  });

  test(
    'CSV header reader handles quotes, BOM and Urdu/English alias suggestions',
    () {
      expect(importCsvHeaders('\ufeff"Adm #","Student Name"\n1,2'), [
        'Adm #',
        'Student Name',
      ]);
      expect(
        defaultImportMapping(['Admission No', 'Student Name', 'Preferred']),
        {
          'Admission No': 'admission_number',
          'Student Name': 'legal_name',
          'Preferred': 'call_name',
        },
      );
      final urdu = defaultImportMapping([
        'داخلہ نمبر',
        'طالب علم کا نام',
        'عرفی نام',
        'رول نمبر',
      ]);
      expect(urdu, {
        'داخلہ نمبر': 'admission_number',
        'طالب علم کا نام': 'legal_name',
        'عرفی نام': 'call_name',
        'رول نمبر': 'roll_number',
      });
      final suggestions = suggestImportMapping([
        'داخلہ نمبر',
        'طالب علم کا نام',
      ]);
      expect(suggestions.every((item) => item.confidence == 'medium'), isTrue);
    },
  );
}
