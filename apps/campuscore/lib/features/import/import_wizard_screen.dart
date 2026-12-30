import 'dart:convert';
import 'dart:io';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'import_models.dart';
import 'import_repository.dart';

/// Bulk student import wizard (DAY-02, B-05 and Z-01).
///
/// Analyze a CSV or merged-cell XLSX spreadsheet, review the mapping
/// suggestions, preview the dry run, read row-level errors, then commit the
/// valid rows. Nothing is written until the user confirms. A commit returns an
/// undo bundle that reverses exactly the rows it wrote. A re-run skips existing
/// admission numbers, so it makes no duplicates. The server owns parsing,
/// validation and permissions.
class ImportWizardScreen extends StatefulWidget {
  const ImportWizardScreen({super.key, required this.repository});

  final StudentImportRepository repository;

  @override
  State<ImportWizardScreen> createState() => _ImportWizardScreenState();
}

class _ImportWizardScreenState extends State<ImportWizardScreen> {
  final TextEditingController _csv = TextEditingController();
  final TextEditingController _xlsxPath = TextEditingController();
  List<String> _headers = const <String>[];
  Map<String, String> _mapping = <String, String>{};
  Map<String, ImportSuggestion> _suggestions = <String, ImportSuggestion>{};
  List<String> _missingRequired = const <String>[];
  String _spreadsheetBase64 = '';
  String _spreadsheetName = '';
  int _mergedCells = 0;
  ImportReport? _report;
  String? _error;
  bool _busy = false;
  bool _undoBusy = false;

  @override
  void dispose() {
    _csv.dispose();
    _xlsxPath.dispose();
    super.dispose();
  }

  void _clearReport() {
    _report = null;
    _error = null;
  }

  void _applyAnalysis(ImportAnalysis analysis) {
    final suggestions = <String, ImportSuggestion>{};
    final mapping = <String, String>{};
    for (final item in analysis.suggestions) {
      if (!importFields.containsKey(item.target)) continue;
      if (mapping.containsKey(item.source) ||
          mapping.values.contains(item.target))
        continue;
      mapping[item.source] = item.target;
      suggestions[item.source] = item;
    }
    _headers = analysis.headers;
    _mapping = mapping;
    _suggestions = suggestions;
    _missingRequired = analysis.missingRequired;
    _mergedCells = analysis.mergedCells;
    _report = null;
    _error = null;
  }

  void _applyLocalHeaders(List<String> headers) {
    final suggestions = suggestImportMapping(headers);
    final mapping = <String, String>{
      for (final item in suggestions) item.source: item.target,
    };
    final missing = <String>[
      if (!mapping.values.contains('admission_number')) 'admission_number',
      if (!mapping.values.contains('legal_name')) 'legal_name',
    ];
    _headers = headers;
    _mapping = mapping;
    _suggestions = <String, ImportSuggestion>{
      for (final item in suggestions) item.source: item,
    };
    _missingRequired = missing;
    _mergedCells = 0;
    _report = null;
    _error = headers.isEmpty
        ? 'Paste a CSV file with a header row first.'
        : null;
  }

  void _ensureCsvColumns() {
    setState(() => _applyLocalHeaders(importCsvHeaders(_csv.text)));
  }

  bool _ensureColumns() {
    if (_headers.isNotEmpty) return true;
    if (_spreadsheetBase64.isNotEmpty) return false;
    final headers = importCsvHeaders(_csv.text);
    if (headers.isEmpty) {
      setState(() => _error = 'Paste a CSV file with a header row first.');
      return false;
    }
    setState(() => _applyLocalHeaders(headers));
    return true;
  }

  void _loadTemplate() {
    setState(() {
      _csv.text = importTemplateCsv;
      _xlsxPath.clear();
      _spreadsheetBase64 = '';
      _spreadsheetName = '';
      _headers = const <String>[];
      _mapping = <String, String>{};
      _suggestions = <String, ImportSuggestion>{};
      _missingRequired = const <String>[];
      _mergedCells = 0;
      _clearReport();
    });
  }

  Future<void> _readColumns() async {
    if (_spreadsheetBase64.isNotEmpty) {
      await _analyzeSpreadsheet();
      return;
    }
    _ensureCsvColumns();
    if (_headers.isEmpty) return;
    // The server can refine suggestions; local suggestions stay usable when offline.
    try {
      final analysis = await widget.repository.analyze(
        ImportPayload.csv(_csv.text),
      );
      if (!mounted || _spreadsheetBase64.isNotEmpty) return;
      if (analysis.headers.isNotEmpty) {
        setState(() => _applyAnalysis(analysis));
      }
    } on ImportRepositoryException {
      // Keep the local suggestions visible.
    } catch (_) {
      // Keep the local suggestions visible.
    }
  }

  Future<void> _analyzeSpreadsheet() async {
    if (_spreadsheetBase64.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final analysis = await widget.repository.analyze(
        ImportPayload.spreadsheet(_spreadsheetBase64),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _applyAnalysis(analysis);
      });
    } on ImportRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The spreadsheet could not be read. Check the connection and try again.';
      });
    }
  }

  Future<void> _loadSpreadsheet() async {
    final path = _xlsxPath.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Enter the path of an .xlsx spreadsheet first.');
      return;
    }
    final List<int> bytes;
    try {
      bytes = await File(path).readAsBytes();
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not read that spreadsheet file.');
      return;
    }
    final encoded = base64Encode(bytes);
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _report = null;
    });
    try {
      final analysis = await widget.repository.analyze(
        ImportPayload.spreadsheet(encoded),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _spreadsheetBase64 = encoded;
        _spreadsheetName = path.split(Platform.pathSeparator).last;
        _csv.clear();
        _applyAnalysis(analysis);
      });
    } on ImportRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The spreadsheet could not be read. Check the connection and try again.';
      });
    }
  }

  bool _checkMapping() {
    final fields = _mapping.values.where((field) => field != 'ignore').toList();
    if (fields.toSet().length != fields.length) {
      setState(
        () => _error =
            'Two columns are mapped to the same field. Leave one as Ignore.',
      );
      return false;
    }
    final mappedFields = fields.toSet();
    if (!mappedFields.contains('admission_number') ||
        !mappedFields.contains('legal_name')) {
      setState(
        () => _error = 'Map admission number and legal name before continuing.',
      );
      return false;
    }
    return true;
  }

  Future<void> _run({required bool commit}) async {
    if (!_ensureColumns() || !_checkMapping()) return;
    final report = _report;
    if (commit && report == null) {
      setState(
        () => _error =
            'Run Preview first so you can see the rows before importing.',
      );
      return;
    }
    final payload = _spreadsheetBase64.isNotEmpty
        ? ImportPayload.spreadsheet(_spreadsheetBase64)
        : ImportPayload.csv(_csv.text);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = commit
          ? await widget.repository.commit(
              payload: payload,
              mapping: Map<String, String>.from(_mapping),
            )
          : await widget.repository.preview(
              payload: payload,
              mapping: Map<String, String>.from(_mapping),
            );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _report = result;
      });
    } on ImportRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The import request did not finish. Check the connection and try again.';
      });
    }
  }

  Future<void> _undoImport() async {
    final report = _report;
    final bundle = report?.undoBundle;
    if (report == null ||
        bundle == null ||
        !bundle.active ||
        _undoBusy ||
        _busy)
      return;
    setState(() {
      _undoBusy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.undo(bundleId: bundle.id);
      if (!mounted) return;
      setState(() {
        _undoBusy = false;
        _report = report.withUndoBundle(result);
      });
    } on ImportRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _undoBusy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _undoBusy = false;
        _error = 'The undo did not finish. Check the connection and try again.';
      });
    }
  }

  Future<void> _copyErrors() async {
    final report = _report;
    if (report == null || report.errors.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: report.errorCsv));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Error CSV copied.')));
  }

  String _fieldLabel(String field) => importFields[field] ?? field;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final report = _report;
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: 'Bulk import students',
          subtitle: 'Paste a CSV or load a merged-cell .xlsx spreadsheet, review the mapping suggestions, preview the dry run, then import. Bad rows are listed with their row numbers and reasons.',
          actions: [
            OutlinedButton.icon(
              key: const Key('import-template'),
              onPressed: _busy ? null : _loadTemplate,
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Use template header'),
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            FilledButton.icon(
              key: const Key('import-read-columns'),
              onPressed: _busy ? null : _readColumns,
              icon: const Icon(Icons.view_column_outlined, size: 18),
              label: const Text('Read columns'),
            ),
          ],
        ),
        TextField(
          key: const Key('import-csv'),
          controller: _csv,
          enabled: !_busy,
          minLines: 6,
          maxLines: 12,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'CSV file contents',
            hintText: 'admission_number,legal_name,call_name,urdu_name,academic_year,class_label,section_label,roll_number',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
          ),
          onChanged: (_) {
            setState(() {
              _spreadsheetBase64 = '';
              _spreadsheetName = '';
              _xlsxPath.clear();
              _headers = const <String>[];
              _mapping = <String, String>{};
              _suggestions = <String, ImportSuggestion>{};
              _missingRequired = const <String>[];
              _mergedCells = 0;
              _clearReport();
            });
          },
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('import-xlsx-path'),
                controller: _xlsxPath,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Spreadsheet file (.xlsx) path',
                  hintText: '/path/to/students.xlsx',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _loadSpreadsheet(),
              ),
            ),
            const SizedBox(width: CampusCoreSpacing.x2),
            OutlinedButton.icon(
              key: const Key('import-load-xlsx'),
              onPressed: _busy ? null : _loadSpreadsheet,
              icon: const Icon(Icons.table_chart_outlined, size: 18),
              label: const Text('Load spreadsheet'),
            ),
          ],
        ),
        if (_spreadsheetName.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
            child: Text(
              'Spreadsheet loaded: $_spreadsheetName'
              '${_mergedCells > 0 ? ' · $_mergedCells merged cells handled' : ''}',
              key: const Key('import-merged-cells'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_headers.isNotEmpty) ...[
          const SizedBox(height: CampusCoreSpacing.x4),
          Text('Column mapping', style: theme.textTheme.titleMedium),
          const SizedBox(height: CampusCoreSpacing.x2),
          for (final header in _headers)
            Padding(
              padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(
                          header,
                          key: Key('import-header-$header'),
                          style: theme.textTheme.bodyMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: CampusCoreSpacing.x3),
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          key: Key('import-map-$header'),
                          initialValue: _mapping[header] ?? 'ignore',
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: 'ignore',
                              child: Text('Ignore this column'),
                            ),
                            for (final entry in importFields.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) => setState(() {
                                  _mapping[header] = value ?? 'ignore';
                                  _report = null;
                                  _error = null;
                                }),
                        ),
                      ),
                    ],
                  ),
                  if (_suggestions[header] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                      child: Text(
                        'Suggested: ${_fieldLabel(_suggestions[header]!.target)}'
                        ' · ${_suggestions[header]!.confidence == 'high' ? 'exact match' : 'likely match'}',
                        key: Key('import-suggestion-$header'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          if (_missingRequired.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
              child: Text(
                'Still required: ${_missingRequired.map(_fieldLabel).join(', ')}',
                key: const Key('import-missing-required'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
        const SizedBox(height: CampusCoreSpacing.x3),
        Wrap(
          spacing: CampusCoreSpacing.x2,
          runSpacing: CampusCoreSpacing.x2,
          children: [
            OutlinedButton.icon(
              key: const Key('import-preview'),
              onPressed: _busy ? null : () => _run(commit: false),
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('Preview dry run'),
            ),
            FilledButton.icon(
              key: const Key('import-commit'),
              onPressed: _busy || report == null
                  ? null
                  : () => _run(commit: true),
              icon: const Icon(Icons.upload_file_outlined, size: 18),
              label: const Text('Import valid rows'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(
            _error!,
            key: const Key('import-error'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        if (report != null) ...[
          const SizedBox(height: CampusCoreSpacing.x4),
          _ReportCard(
            report: report,
            onCopyErrors: _copyErrors,
            onUndo: _undoImport,
            undoBusy: _undoBusy || _busy,
          ),
        ],
      ],
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.onCopyErrors,
    required this.onUndo,
    required this.undoBusy,
  });

  final ImportReport report;
  final VoidCallback onCopyErrors;
  final VoidCallback onUndo;
  final bool undoBusy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleErrors = report.errors.take(50).toList(growable: false);
    final bundle = report.undoBundle;
    return Card(
      key: const Key('import-report'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              report.dryRun ? 'Preview' : 'Import result',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              spacing: CampusCoreSpacing.x4,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                _Metric(label: 'Total rows', value: '${report.totalRows}'),
                _Metric(label: 'Valid', value: '${report.validRows}'),
                _Metric(label: 'New', value: '${report.newRows}'),
                _Metric(
                  label: 'Already present',
                  value: '${report.existingRows}',
                ),
                _Metric(label: 'Imported', value: '${report.importedRows}'),
                _Metric(label: 'Failed', value: '${report.failedRows}'),
              ],
            ),
            if (report.dryRun && report.newRows == 0)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  'Nothing new to import. Every valid row is already present.',
                  key: const Key('import-nothing-new'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (!report.dryRun && report.importedRows == 0)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  'No new rows were added. The re-run created no duplicates.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (bundle != null) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Text('Undo bundle', style: theme.textTheme.titleSmall),
              const SizedBox(height: CampusCoreSpacing.x1),
              Text(
                'Bundle ${bundle.id} · ${bundle.importedRows} imported rows',
                key: const Key('import-undo-bundle'),
                style: theme.textTheme.bodySmall,
              ),
              if (bundle.active) ...[
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(
                    'Undo is available for 24 hours after the import.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                  child: OutlinedButton.icon(
                    key: const Key('import-undo'),
                    onPressed: undoBusy ? null : onUndo,
                    icon: const Icon(Icons.undo, size: 16),
                    label: const Text('Undo this import'),
                  ),
                ),
              ],
              if (!bundle.active)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(
                    'Import undone. ${bundle.removedRows} rows removed.',
                    key: const Key('import-undo-done'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
            if (report.errors.isNotEmpty) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Rows not imported (${report.failedRows})',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('import-copy-errors'),
                    onPressed: onCopyErrors,
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('Copy error CSV'),
                  ),
                ],
              ),
              const SizedBox(height: CampusCoreSpacing.x1),
              for (final error in visibleErrors)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(
                    'Row ${error.row}'
                    '${error.admissionNumber.isEmpty ? '' : ' · ${error.admissionNumber}'}'
                    ': ${error.reason}',
                    key: Key('import-error-row-${error.row}'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (report.errors.length > visibleErrors.length)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(
                    '${report.errors.length - visibleErrors.length} more rows. Copy the error CSV to see all.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: theme.textTheme.titleMedium),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
  }
}
