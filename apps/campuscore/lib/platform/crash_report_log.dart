import 'dart:convert';
import 'dart:io';

/// Kind of line in the local crash-report log.
enum CrashLogKind { crash, sent, sendFailed }

/// One append-only log record. It contains only redacted crash data: no user,
/// tenant, device, school or financial fields.
class CrashLogEntry {
  const CrashLogEntry({
    required this.kind,
    required this.buildId,
    this.errorType,
    this.stackTrace,
    this.reason,
  });

  final CrashLogKind kind;
  final String buildId;
  final String? errorType;
  final String? stackTrace;
  final String? reason;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'buildId': buildId,
    if (errorType != null) 'errorType': errorType,
    if (stackTrace != null) 'stackTrace': stackTrace,
    if (reason != null) 'reason': reason,
  };

  static CrashLogEntry? tryParse(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) return null;
      final kindName = decoded['kind'];
      final buildId = decoded['buildId'];
      if (kindName is! String || buildId is! String) return null;
      CrashLogKind? kind;
      for (final value in CrashLogKind.values) {
        if (value.name == kindName) {
          kind = value;
          break;
        }
      }
      if (kind == null) return null;
      String? optional(String key) {
        final value = decoded[key];
        return value is String ? value : null;
      }

      return CrashLogEntry(
        kind: kind,
        buildId: buildId,
        errorType: optional('errorType'),
        stackTrace: optional('stackTrace'),
        reason: optional('reason'),
      );
    } on FormatException {
      return null;
    }
  }
}

/// Append-only JSONL local diagnostic log.
///
/// A crash record is written even when crash reporting is off or consent is
/// missing. Malformed lines are skipped when reading, so one damaged line does
/// not hide the rest.
class CrashLog {
  CrashLog(this.file);

  final File file;

  Future<void> append(CrashLogEntry entry) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<List<CrashLogEntry>> read() async {
    if (!await file.exists()) return const <CrashLogEntry>[];
    final raw = await file.readAsString();
    final entries = <CrashLogEntry>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final entry = CrashLogEntry.tryParse(trimmed);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  /// Visible record of reports that were actually sent to the transport.
  Future<List<CrashLogEntry>> readSent() async {
    final entries = await read();
    return entries
        .where((entry) => entry.kind == CrashLogKind.sent)
        .toList(growable: false);
  }
}
