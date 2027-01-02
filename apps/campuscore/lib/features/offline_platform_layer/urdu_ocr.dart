/// OF-08 register and CNIC OCR field extraction. The parser is pure Dart, so it
/// runs on the device or on an Edge Node. Every field keeps its OCR confidence
/// and needs explicit human confirmation before it can be saved.
library;

import 'urdu_search.dart';

enum OcrDocumentKind {
  register('register'),
  cnic('cnic');

  const OcrDocumentKind(this.wire);
  final String wire;

  static OcrDocumentKind? fromWire(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final kind in values) {
      if (kind.wire == normalized) return kind;
    }
    return null;
  }
}

/// One recognized OCR line with the engine's confidence (0..100).
class OcrLine {
  const OcrLine(this.text, {this.confidence = 0});
  final String text;
  final int confidence;
}

/// One extracted field with confidence and review hint.
class OcrExtractedField {
  const OcrExtractedField({
    required this.key,
    required this.value,
    required this.confidence,
    required this.needsReview,
  });

  final String key;
  final String value;
  final int confidence;
  final bool needsReview;
}

/// Result of reading one register or CNIC image. It is not saved until a
/// person confirms every field through [confirm].
class OcrExtraction {
  const OcrExtraction({
    required this.kind,
    required this.fields,
    this.source = 'device',
  });

  final OcrDocumentKind kind;
  final List<OcrExtractedField> fields;
  final String source;

  bool get isEmpty => fields.isEmpty;

  bool get needsReview => fields.any((field) => field.needsReview);

  /// Human confirmation: every field needs `true` in [confirmations]. Edited
  /// values are rechecked; a missing confirmation or an invalid CNIC throws.
  OcrConfirmationDraft confirm({
    required Map<String, bool> confirmations,
    Map<String, String> edits = const <String, String>{},
  }) {
    if (fields.isEmpty) {
      throw const OcrReviewException('no_fields');
    }
    final confirmed = <OcrConfirmedField>[];
    for (final field in fields) {
      if (confirmations[field.key] != true) {
        throw OcrReviewException('unconfirmed_field:${field.key}');
      }
      final value = (edits[field.key] ?? field.value).trim();
      if (value.isEmpty) {
        throw OcrReviewException('empty_field:${field.key}');
      }
      if (field.key == 'cnic' && !isValidCnic(value)) {
        throw const OcrReviewException('invalid_cnic');
      }
      confirmed.add(
        OcrConfirmedField(
          key: field.key,
          value: value,
          confidence: field.confidence.clamp(0, 100),
        ),
      );
    }
    return OcrConfirmationDraft(kind: kind, fields: confirmed);
  }
}

class OcrReviewException implements Exception {
  const OcrReviewException(this.code);
  final String code;

  @override
  String toString() => 'OcrReviewException($code)';
}

class OcrConfirmedField {
  const OcrConfirmedField({
    required this.key,
    required this.value,
    required this.confidence,
  });

  final String key;
  final String value;
  final int confidence;

  Map<String, Object?> toJson() => <String, Object?>{
        'key': key,
        'value': value,
        'confidence': confidence,
        'confirmed': true,
      };
}

class OcrConfirmationDraft {
  const OcrConfirmationDraft({required this.kind, required this.fields});

  final OcrDocumentKind kind;
  final List<OcrConfirmedField> fields;

  List<Map<String, Object?>> toFieldsJson() =>
      <Map<String, Object?>>[for (final field in fields) field.toJson()];
}

String cnicDigits(String raw) => raw.replaceAll(RegExp(r'[^0-9]'), '');

bool isValidCnic(String raw) => cnicDigits(raw).length == 13;

/// Extracts labelled fields from OCR lines. Supported labels are Urdu and
/// English; the raw OCR text is not kept on the extraction object.
class UrduOcrParser {
  const UrduOcrParser._();

  static const Map<OcrDocumentKind, Map<String, List<String>>> _labels =
      <OcrDocumentKind, Map<String, List<String>>>{
    OcrDocumentKind.register: <String, List<String>>{
      'name': <String>['نام', 'نام طالب علم', 'student name', 'name'],
      'guardian': <String>['والد کا نام', 'والدہ کا نام', 'والد', 'سرپرست', 'father name', 'guardian name'],
      'admission_no': <String>['داخلہ نمبر', 'رجسٹر نمبر', 'admission no', 'admission number', 'register no'],
      'class': <String>['کلاس', 'درجہ', 'class'],
    },
    OcrDocumentKind.cnic: <String, List<String>>{
      'name': <String>['نام', 'name'],
      'cnic': <String>['شناختی کارڈ نمبر', 'شناختی کارڈ', 'قومی شناختی کارڈ', 'cnic number', 'cnic'],
      'dob': <String>['تاریخ پیدائش', 'date of birth', 'dob'],
      'address': <String>['پتہ', 'رہائش', 'address'],
    },
  };

  static OcrExtraction parse(
    OcrDocumentKind kind,
    List<OcrLine> lines, {
    String source = 'device',
  }) {
    final labels = _labels[kind]!;
    final normalizedLabels = <String, String>{};
    for (final entry in labels.entries) {
      for (final label in entry.value) {
        final normalized = UrduText.normalize(label);
        if (normalized.isNotEmpty) normalizedLabels[normalized] = entry.key;
      }
    }
    final order = <String>[];
    final best = <String, OcrExtractedField>{};
    for (final line in lines) {
      final cleaned = line.text.replaceAll(RegExp(r'[\u200B-\u200F\uFEFF]'), '').trim();
      if (cleaned.isEmpty) continue;
      final parsed = _splitLabel(cleaned, normalizedLabels);
      if (parsed == null) continue;
      final key = parsed.key;
      final value = parsed.value.trim();
      if (value.isEmpty) continue;
      final confidence = line.confidence.clamp(0, 100);
      final needsReview = confidence < 70 || (key == 'cnic' && !isValidCnic(value));
      final field = OcrExtractedField(
        key: key,
        value: value,
        confidence: confidence,
        needsReview: needsReview,
      );
      final existing = best[key];
      if (existing == null) {
        order.add(key);
        best[key] = field;
      } else if (confidence > existing.confidence) {
        best[key] = field;
      }
    }
    return OcrExtraction(
      kind: kind,
      source: source,
      fields: <OcrExtractedField>[for (final key in order) best[key]!],
    );
  }

  static ({String key, String value})? _splitLabel(
    String line,
    Map<String, String> normalizedLabels,
  ) {
    var label = line;
    var value = '';
    final colon = line.indexOf(RegExp(r'[:：]'));
    if (colon > 0) {
      label = line.substring(0, colon).trim();
      value = line.substring(colon + 1).trim();
      final key = normalizedLabels[UrduText.normalize(label)];
      if (key != null && value.isNotEmpty) return (key: key, value: value);
    }
    final normalizedLine = UrduText.normalize(line);
    final aliases = normalizedLabels.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final alias in aliases) {
      if (normalizedLine == alias) return null;
      if (normalizedLine.startsWith('$alias ')) {
        final remainder = normalizedLine.substring(alias.length + 1).trim();
        if (remainder.isEmpty) return null;
        final originalWords = line.trim().split(RegExp(r'\s+'));
        final aliasWords = alias.split(' ').length;
        if (originalWords.length > aliasWords) {
          final rest = originalWords.sublist(aliasWords).join(' ').trim();
          if (rest.isNotEmpty) {
            return (key: normalizedLabels[alias]!, value: rest);
          }
        }
        return (key: normalizedLabels[alias]!, value: remainder);
      }
    }
    return null;
  }
}
