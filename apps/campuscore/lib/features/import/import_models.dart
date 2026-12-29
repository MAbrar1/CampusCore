/// Bulk student import models for DAY-02 and Z-01.
///
/// The server returns a preview report and a commit report with the same shape.
/// Errors carry the 1-based file row so the wizard can show or download the
/// failed rows without blocking the valid ones. A commit also returns one undo
/// bundle that can reverse exactly the rows it wrote.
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

/// One CSV or XLSX source. Exactly one field is filled.
class ImportPayload {
  const ImportPayload.csv(this.csv) : spreadsheetBase64 = '';
  const ImportPayload.spreadsheet(this.spreadsheetBase64) : csv = '';

  final String csv;
  final String spreadsheetBase64;

  bool get isSpreadsheet => spreadsheetBase64.isNotEmpty;

  Map<String, Object?> toJson() => isSpreadsheet
      ? <String, Object?>{'spreadsheetBase64': spreadsheetBase64}
      : <String, Object?>{'csv': csv};
}

class ImportSuggestion {
  const ImportSuggestion({
    required this.source,
    required this.target,
    required this.confidence,
  });

  final String source;
  final String target;
  final String confidence;

  factory ImportSuggestion.fromJson(Map<String, Object?> raw) =>
      ImportSuggestion(
        source: _text(raw['source']),
        target: _text(raw['target']),
        confidence: _text(raw['confidence']),
      );
}

/// Header analysis returned before any preview or commit.
class ImportAnalysis {
  const ImportAnalysis({
    required this.format,
    required this.headers,
    required this.suggestions,
    required this.missingRequired,
    required this.mergedCells,
  });

  final String format;
  final List<String> headers;
  final List<ImportSuggestion> suggestions;
  final List<String> missingRequired;
  final int mergedCells;

  factory ImportAnalysis.fromJson(Map<String, Object?> raw) {
    final rawHeaders = raw['headers'];
    final rawSuggestions = raw['suggestions'];
    final rawMissing = raw['missingRequired'];
    return ImportAnalysis(
      format: _text(raw['format']),
      headers: <String>[
        if (rawHeaders is List)
          for (final item in rawHeaders)
            if (item != null && '$item'.trim().isNotEmpty) '$item'.trim(),
      ],
      suggestions: <ImportSuggestion>[
        if (rawSuggestions is List)
          for (final item in rawSuggestions)
            if (item is Map)
              ImportSuggestion.fromJson(Map<String, Object?>.from(item)),
      ],
      missingRequired: <String>[
        if (rawMissing is List)
          for (final item in rawMissing)
            if (item != null && '$item'.trim().isNotEmpty) '$item'.trim(),
      ],
      mergedCells: _int(raw['mergedCells']),
    );
  }
}

class ImportUndoBundle {
  const ImportUndoBundle({
    required this.id,
    required this.status,
    required this.importedRows,
    this.removedRows = 0,
    this.createdBy = '',
    this.createdAt = '',
    this.undoneBy = '',
    this.undoneAt = '',
  });

  final String id;
  final String status;
  final int importedRows;
  final int removedRows;
  final String createdBy;
  final String createdAt;
  final String undoneBy;
  final String undoneAt;

  bool get active => status == 'active';

  factory ImportUndoBundle.fromJson(Map<String, Object?> raw) =>
      ImportUndoBundle(
        id: _text(raw['id']),
        status: _text(raw['status']),
        importedRows: _int(raw['importedRows']),
        removedRows: _int(raw['removedRows']),
        createdBy: _text(raw['createdBy']),
        createdAt: _text(raw['createdAt']),
        undoneBy: _text(raw['undoneBy']),
        undoneAt: _text(raw['undoneAt']),
      );
}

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
    this.undoBundle,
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
  final ImportUndoBundle? undoBundle;

  factory ImportReport.fromJson(Map<String, Object?> raw) {
    final rawErrors = raw['errors'];
    final rawBundle = raw['undoBundle'];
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
            if (item is Map)
              ImportRowError.fromJson(Map<String, Object?>.from(item)),
      ],
      undoBundle: rawBundle is Map
          ? ImportUndoBundle.fromJson(Map<String, Object?>.from(rawBundle))
          : null,
    );
  }

  ImportReport withUndoBundle(ImportUndoBundle bundle) => ImportReport(
    dryRun: dryRun,
    totalRows: totalRows,
    validRows: validRows,
    newRows: newRows,
    existingRows: existingRows,
    importedRows: importedRows,
    failedRows: failedRows,
    chunks: chunks,
    errors: errors,
    undoBundle: bundle,
  );

  /// Row failures as CSV with row, admission number and reason.
  String get errorCsv {
    final lines = <String>['row,admission_number,reason'];
    for (final error in errors) {
      lines.add(
        '${error.row},${_csvCell(error.admissionNumber)},${_csvCell(error.reason)}',
      );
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

/// Keeps letters and digits only, lowercases Latin and folds common
/// Arabic/Urdu letter variants, matching the server header normalizer.
String compactImportHeader(String value) {
  final out = StringBuffer();
  for (final rune in value.trim().toLowerCase().runes) {
    var ch = String.fromCharCode(rune);
    if (rune == 0x0640 || (rune >= 0x064b && rune <= 0x0652)) continue;
    switch (ch) {
      case 'ي':
      case 'ى':
      case 'ۍ':
        ch = 'ی';
      case 'ك':
        ch = 'ک';
      case 'ة':
      case 'ه':
        ch = 'ہ';
    }
    final code = ch.runes.first;
    final ascii =
        (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x7a);
    final arabic =
        (code >= 0x0600 && code <= 0x06ff) ||
        (code >= 0x0750 && code <= 0x077f) ||
        (code >= 0xfb50 && code <= 0xfdff) ||
        (code >= 0xfe70 && code <= 0xfeff);
    if (ascii || arabic) out.write(ch);
  }
  return out.toString();
}

const Map<String, String> _importAliases = <String, String>{
  'admissionnumber': 'admission_number',
  'admissionno': 'admission_number',
  'admission': 'admission_number',
  'admissionid': 'admission_number',
  'admno': 'admission_number',
  'adm': 'admission_number',
  'registrationnumber': 'admission_number',
  'registrationno': 'admission_number',
  'regno': 'admission_number',
  'regnumber': 'admission_number',
  'داخلہنمبر': 'admission_number',
  'داخلہ': 'admission_number',
  'رجسٹریشننمبر': 'admission_number',
  'رجسٹریشن': 'admission_number',
  'legalname': 'legal_name',
  'legal': 'legal_name',
  'studentname': 'legal_name',
  'name': 'legal_name',
  'fullname': 'legal_name',
  'learnername': 'legal_name',
  'نام': 'legal_name',
  'طالبعلمکانام': 'legal_name',
  'طالبعلم': 'legal_name',
  'مکملنام': 'legal_name',
  'شاگردکانام': 'legal_name',
  'callname': 'call_name',
  'call': 'call_name',
  'preferred': 'call_name',
  'preferredname': 'call_name',
  'nickname': 'call_name',
  'petname': 'call_name',
  'عرفینام': 'call_name',
  'عرفی': 'call_name',
  'پکارکانام': 'call_name',
  'مختصرنام': 'call_name',
  'urduname': 'urdu_name',
  'urdu': 'urdu_name',
  'اردونام': 'urdu_name',
  'اردو': 'urdu_name',
  'academicyear': 'academic_year',
  'academicyr': 'academic_year',
  'year': 'academic_year',
  'session': 'academic_year',
  'sessionyear': 'academic_year',
  'تعلیمیسال': 'academic_year',
  'سال': 'academic_year',
  'سیشن': 'academic_year',
  'class': 'class_label',
  'classlabel': 'class_label',
  'grade': 'class_label',
  'gradelabel': 'class_label',
  'gradelevel': 'class_label',
  'کلاس': 'class_label',
  'درجہ': 'class_label',
  'جماعت': 'class_label',
  'section': 'section_label',
  'sectionlabel': 'section_label',
  'sec': 'section_label',
  'سیکشن': 'section_label',
  'حصہ': 'section_label',
  'roll': 'roll_number',
  'rollno': 'roll_number',
  'rollnumber': 'roll_number',
  'rollnum': 'roll_number',
  'رولنمبر': 'roll_number',
  'رول': 'roll_number',
};

/// Guesses mappings for English and Urdu headers. One suggestion per target
/// field, in header order.
List<ImportSuggestion> suggestImportMapping(List<String> headers) {
  final out = <ImportSuggestion>[];
  final used = <String>{};
  for (final raw in headers) {
    final source = raw.trim();
    final compact = compactImportHeader(source);
    if (source.isEmpty || compact.isEmpty) continue;
    var target = '';
    var confidence = 'medium';
    for (final field in importFields.keys) {
      if (compact == compactImportHeader(field)) {
        target = field;
        confidence = 'high';
        break;
      }
    }
    if (target.isEmpty) target = _importAliases[compact] ?? '';
    if (target.isEmpty || used.contains(target)) continue;
    used.add(target);
    out.add(
      ImportSuggestion(source: source, target: target, confidence: confidence),
    );
  }
  return out;
}

/// Guesses a mapping for headers that look like the template columns.
Map<String, String> defaultImportMapping(
  List<String> headers,
) => <String, String>{
  for (final item in suggestImportMapping(headers)) item.source: item.target,
};
