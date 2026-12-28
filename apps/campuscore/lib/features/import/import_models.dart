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
    this.undoBundleId = '',
    this.suggestions = const <String, String>{},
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

  /// Bundle that can undo this commit. Empty for a preview or a re-run that
  /// imported no new rows.
  final String undoBundleId;

  /// Mapping suggestions returned by the server for the file headers.
  final Map<String, String> suggestions;

  factory ImportReport.fromJson(Map<String, Object?> raw) {
    final rawErrors = raw['errors'];
    final rawSuggestions = raw['suggestions'];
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
      undoBundleId: _text(raw['undoBundleId']),
      suggestions: <String, String>{
        if (rawSuggestions is Map)
          for (final entry in rawSuggestions.entries) '${entry.key}': '${entry.value}',
      },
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

class ImportUndoResult {
  const ImportUndoResult({
    required this.bundleId,
    required this.removedRows,
    required this.alreadyUndone,
  });

  final String bundleId;
  final int removedRows;
  final bool alreadyUndone;

  factory ImportUndoResult.fromJson(Map<String, Object?> raw) => ImportUndoResult(
        bundleId: _text(raw['bundleId']),
        removedRows: _int(raw['removedRows']),
        alreadyUndone: raw['alreadyUndone'] == true,
      );
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value) => value is num ? value.toInt() : 0;

final RegExp _importBidi = RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069\ufeff]');

/// Removes direction marks and byte-order marks around a pasted header.
String cleanImportText(String value) => value.replaceAll(_importBidi, '').trim();

/// Reads the first CSV or TSV line into headers. This is only for the mapping
/// step; the server does the full parse and validation.
List<String> importCsvHeaders(String csv) {
  final text = csv.replaceFirst('\ufeff', '');
  final lineEnd = text.indexOf('\n');
  final firstLine = (lineEnd < 0 ? text : text.substring(0, lineEnd)).trim();
  if (firstLine.isEmpty) return const <String>[];
  final delimiter = '\t'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? '\t'
      : ',';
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
    } else if (ch == delimiter && !quoted) {
      cells.add(cleanImportText(cell.toString()));
      cell.clear();
    } else {
      cell.write(ch);
    }
  }
  cells.add(cleanImportText(cell.toString()));
  return cells.where((value) => value.isNotEmpty).toList(growable: false);
}

const Map<String, String> _importAliases = <String, String>{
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
  // Urdu header aliases, normalized so spaces become underscores.
  'داخلہ_نمبر': 'admission_number',
  'داخلہ': 'admission_number',
  'نام': 'legal_name',
  'طالب_علم_کا_نام': 'legal_name',
  'طالب_علم': 'legal_name',
  'نام_طالب_علم': 'legal_name',
  'کال_نام': 'call_name',
  'پکارنے_کا_نام': 'call_name',
  'مختصر_نام': 'call_name',
  'عرفیت': 'call_name',
  'اردو_نام': 'urdu_name',
  'تعلیمی_سال': 'academic_year',
  'سال': 'academic_year',
  'کلاس': 'class_label',
  'جماعت': 'class_label',
  'درجہ': 'class_label',
  'سیکشن': 'section_label',
  'شعبہ': 'section_label',
  'رول_نمبر': 'roll_number',
  'رول': 'roll_number',
};

bool _importIsLetterOrDigit(int rune) {
  if ((rune >= 0x30 && rune <= 0x39) || (rune >= 0x61 && rune <= 0x7a)) return true;
  return (rune >= 0x0621 && rune <= 0x063a) ||
      (rune >= 0x0641 && rune <= 0x064a) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x066e && rune <= 0x06d3) ||
      (rune >= 0x06f0 && rune <= 0x06f9) ||
      (rune >= 0x06fa && rune <= 0x06ff) ||
      (rune >= 0x0750 && rune <= 0x077f) ||
      (rune >= 0xfb50 && rune <= 0xfdff) ||
      (rune >= 0xfe70 && rune <= 0xfeff);
}

String normalizeImportHeader(String header) {
  final cleaned = cleanImportText(header).toLowerCase();
  final buffer = StringBuffer();
  var lastUnderscore = false;
  for (final rune in cleaned.runes) {
    if (_importIsLetterOrDigit(rune)) {
      buffer.writeCharCode(rune);
      lastUnderscore = false;
    } else if (!lastUnderscore) {
      buffer.write('_');
      lastUnderscore = true;
    }
  }
  return buffer.toString().replaceAll(RegExp(r'^_+|_+$'), '');
}

/// Returns the suggested target field for one header, or an empty string.
String importFieldForHeader(String header) {
  final normalized = normalizeImportHeader(header);
  if (importFields.containsKey(normalized)) return normalized;
  return _importAliases[normalized] ?? '';
}

/// Guesses a mapping for headers that look like the template columns or their
/// English/Urdu aliases.
Map<String, String> defaultImportMapping(List<String> headers) {
  final out = <String, String>{};
  for (final header in headers) {
    final field = importFieldForHeader(header);
    if (field.isNotEmpty) out[header] = field;
  }
  return out;
}
