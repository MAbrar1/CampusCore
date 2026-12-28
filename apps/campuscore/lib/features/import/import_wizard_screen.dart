import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'import_models.dart';
import 'import_repository.dart';

/// Bulk student import wizard (DAY-02, B-05 and Z-01).
///
/// Map CSV or TSV columns with English or Urdu headers, preview the dry run,
/// read row-level errors, then commit the valid rows. A re-run skips existing
/// admission numbers, so it makes no duplicates, and a commit creates an undo
/// bundle that removes exactly the rows it wrote. The server owns parsing,
/// validation and permissions.
class ImportWizardScreen extends StatefulWidget {
  const ImportWizardScreen({super.key, required this.repository});

  final StudentImportRepository repository;

  @override
  State<ImportWizardScreen> createState() => _ImportWizardScreenState();
}

class _ImportWizardScreenState extends State<ImportWizardScreen> {
  final TextEditingController _csv = TextEditingController();
  List<String> _headers = const <String>[];
  Map<String, String> _mapping = <String, String>{};
  ImportReport? _report;
  String? _error;
  bool _busy = false;
  bool _undoing = false;
  String? _undoMessage;

  @override
  void dispose() {
    _csv.dispose();
    super.dispose();
  }

  void _clearReport() {
    _report = null;
    _error = null;
    _undoing = false;
    _undoMessage = null;
  }

  void _loadTemplate() {
    setState(() {
      _csv.text = importTemplateCsv;
      _clearReport();
    });
  }

  void _readColumns() {
    final headers = importCsvHeaders(_csv.text);
    setState(() {
      _clearReport();
      if (headers.isEmpty) {
        _headers = const <String>[];
        _mapping = <String, String>{};
        _error = 'Paste a CSV file with a header row first.';
        return;
      }
      _headers = headers;
      _mapping = defaultImportMapping(headers);
    });
  }

  bool _checkMapping() {
    final fields = _mapping.values.where((field) => field != 'ignore').toList();
    if (fields.toSet().length != fields.length) {
      setState(() => _error = 'Two columns are mapped to the same field. Leave one as Ignore.');
      return false;
    }
    final mappedFields = fields.toSet();
    if (!mappedFields.contains('admission_number') || !mappedFields.contains('legal_name')) {
      setState(() => _error = 'Map admission number and legal name before continuing.');
      return false;
    }
    return true;
  }

  Future<void> _run({required bool commit}) async {
    if (_headers.isEmpty) _readColumns();
    if (_headers.isEmpty || !_checkMapping()) return;
    if (commit && _report == null) {
      setState(() => _error = 'Run Preview first so you can see the rows before importing.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _undoMessage = null;
    });
    try {
      final report = commit
          ? await widget.repository.commitCsv(csv: _csv.text, mapping: _mapping)
          : await widget.repository.previewCsv(csv: _csv.text, mapping: _mapping);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _report = report;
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

  Future<void> _undo(String bundleId) async {
    if (_undoing || _undoMessage != null || bundleId.isEmpty) return;
    setState(() {
      _undoing = true;
      _error = null;
    });
    try {
      final result = await widget.repository.undoBundle(bundleId: bundleId);
      if (!mounted) return;
      setState(() {
        _undoing = false;
        _undoMessage = result.alreadyUndone
            ? 'This import was already undone.'
            : 'Undo complete: ${result.removedRows} rows removed.';
      });
    } on ImportRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _undoing = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _undoing = false;
        _error = 'The undo request did not finish. Check the connection and try again.';
      });
    }
  }

  Future<void> _copyErrors() async {
    final report = _report;
    if (report == null || report.errors.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: report.errorCsv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Error CSV copied.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final report = _report;
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: 'Bulk import students',
          subtitle: 'Paste a CSV, map the columns, preview the dry run, then import. Bad rows are listed with their row numbers and reasons.',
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
              _headers = const <String>[];
              _mapping = <String, String>{};
              _clearReport();
            });
          },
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
                            const DropdownMenuItem(value: 'ignore', child: Text('Ignore this column')),
                            for (final entry in importFields.entries)
                              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) => setState(() {
                                    _mapping[header] = value ?? 'ignore';
                                    _report = null;
                                    _error = null;
                                    _undoMessage = null;
                                  }),
                        ),
                      ),
                    ],
                  ),
                  if (importFieldForHeader(header).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Suggested: ${importFields[importFieldForHeader(header)]}',
                        key: Key('import-suggestion-$header'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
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
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('Preview dry run'),
            ),
            FilledButton.icon(
              key: const Key('import-commit'),
              onPressed: _busy || report == null ? null : () => _run(commit: true),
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
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        if (report != null) ...[
          const SizedBox(height: CampusCoreSpacing.x4),
          _ReportCard(
            report: report,
            onCopyErrors: _copyErrors,
            onUndo: () => _undo(report.undoBundleId),
            undoing: _undoing,
            undoMessage: _undoMessage,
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
    required this.undoing,
    required this.undoMessage,
  });

  final ImportReport report;
  final VoidCallback onCopyErrors;
  final VoidCallback onUndo;
  final bool undoing;
  final String? undoMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleErrors = report.errors.take(50).toList(growable: false);
    return Card(
      key: const Key('import-report'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    report.dryRun ? 'Preview' : 'Import result',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (report.errors.isNotEmpty)
                  TextButton.icon(
                    key: const Key('import-copy-errors'),
                    onPressed: onCopyErrors,
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('Copy error CSV'),
                  ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              spacing: CampusCoreSpacing.x4,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                _Metric(label: 'Total rows', value: '${report.totalRows}'),
                _Metric(label: 'Valid', value: '${report.validRows}'),
                _Metric(label: 'New', value: '${report.newRows}'),
                _Metric(label: 'Already present', value: '${report.existingRows}'),
                _Metric(label: 'Imported', value: '${report.importedRows}'),
                _Metric(label: 'Failed', value: '${report.failedRows}'),
              ],
            ),
            if (!report.dryRun && report.undoBundleId.isNotEmpty) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(
                'Undo bundle: ${report.undoBundleId}',
                key: const Key('import-undo-bundle'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              OutlinedButton.icon(
                key: const Key('import-undo'),
                onPressed: undoing || undoMessage != null ? null : onUndo,
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Undo this import'),
              ),
            ],
            if (undoMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  undoMessage!,
                  key: const Key('import-undo-result'),
                  style: theme.textTheme.bodySmall,
                ),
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
            if (report.errors.isNotEmpty) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(
                'Rows not imported (${report.failedRows})',
                style: theme.textTheme.titleSmall,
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
