/// Bulk student import models for DAY-02.
///
/// The server returns a preview report and a commit report with the same shape.
/// Errors carry the 1-based file row so the wizard can show or download the
/// failed rows without blocking the valid ones.
const Map<String, String> importFields = <String, String>{
  'admission_number': 'Admission number (required)',
  'legal_name': 'Legal name (required)',
  'call_name': 'Call name',
  'urdu_name': 'Urdu name',
  'academic_year': 'Academic year',
  'class_label': 'Class',
  'section_label': 'Section',
  'roll_number': 'Roll number',
};

const String importTemplateCsv =
    'admission_number,legal_name,call_name,urdu_name,academic_year,class_label,section_label,roll_number\n';

class ImportRowError {
  const ImportRowError({
    required this.row,
    required this.admissionNumber,
    required this.reason,
  });

  final int row;
  final String admissionNumber;
  final String reason;

  factory ImportRowError.fromJson(Map<String, Object?> raw) => ImportRowError(
        row: _int(raw['row']),
        admissionNumber: _text(raw['admissionNumber']),
        reason: _text(raw['reason']),
      );
}

class ImportReport {
  const ImportReport({
    required this.dryRun,
    required this.totalRows,
    required this.validRows,
    required this.newRows,
    required this.existingRows,
    required this.importedRows,
    required this.failedRows,
    required this.chunks,
    required this.errors,
  });

  final bool dryRun;
  final int totalRows;
  final int validRows;
  final int newRows;
  final int existingRows;
  final int importedRows;
  final int failedRows;
  final int chunks;
  final List<ImportRowError> errors;

  factory ImportReport.fromJson(Map<String, Object?> raw) {
    final rawErrors = raw['errors'];
    return ImportReport(
      dryRun: raw['dryRun'] == true,
      totalRows: _int(raw['totalRows']),
      validRows: _int(raw['validRows']),
      newRows: _int(raw['newRows']),
      existingRows: _int(raw['existingRows']),
      importedRows: _int(raw['importedRows']),
      failedRows: _int(raw['failedRows']),
      chunks: _int(raw['chunks']),
      errors: <ImportRowError>[
        if (rawErrors is List)
          for (final item in rawErrors)
            if (item is Map) ImportRowError.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }

  /// Row failures as CSV with row, admission number and reason.
  String get errorCsv {
    final lines = <String>['row,admission_number,reason'];
    for (final error in errors) {
      lines.add('${error.row},${_csvCell(error.admissionNumber)},${_csvCell(error.reason)}');
    }
    return '${lines.join('\n')}\n';
  }
}

String _csvCell(String value) {
  if (value.contains(',') || value.contains('"') || value.contains('\n')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value) => value is num ? value.toInt() : 0;

/// Reads the first CSV line into headers. This is only for the mapping step;
/// the server does the full CSV parse and validation.
List<String> importCsvHeaders(String csv) {
  final text = csv.replaceFirst('\ufeff', '');
  final lineEnd = text.indexOf('\n');
  final firstLine = (lineEnd < 0 ? text : text.substring(0, lineEnd)).trim();
  if (firstLine.isEmpty) return const <String>[];
  final cells = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < firstLine.length; i++) {
    final ch = firstLine[i];
    if (ch == '"') {
      if (quoted && i + 1 < firstLine.length && firstLine[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (ch == ',' && !quoted) {
      cells.add(cell.toString().trim());
      cell.clear();
    } else {
      cell.write(ch);
    }
  }
  cells.add(cell.toString().trim());
  return cells.where((value) => value.isNotEmpty).toList(growable: false);
}

/// Guesses a mapping for headers that look like the template columns.
Map<String, String> defaultImportMapping(List<String> headers) {
  final aliases = <String, String>{
    'admission_no': 'admission_number',
    'admission': 'admission_number',
    'admissionnumber': 'admission_number',
    'legalname': 'legal_name',
    'legal': 'legal_name',
    'student_name': 'legal_name',
    'callname': 'call_name',
    'preferred': 'call_name',
    'preferred_name': 'call_name',
    'preferredname': 'call_name',
    'urduname': 'urdu_name',
    'urdu': 'urdu_name',
    'year': 'academic_year',
    'academicyear': 'academic_year',
    'class': 'class_label',
    'grade': 'class_label',
    'classlabel': 'class_label',
    'grade_label': 'class_label',
    'section': 'section_label',
    'sectionlabel': 'section_label',
    'roll': 'roll_number',
    'roll_no': 'roll_number',
    'rollno': 'roll_number',
    'rollnumber': 'roll_number',
  };
  final out = <String, String>{};
  for (final header in headers) {
    final normalized = header
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (importFields.containsKey(normalized)) {
      out[header] = normalized;
    } else if (aliases.containsKey(normalized)) {
      out[header] = aliases[normalized]!;
    }
  }
  return out;
}
