import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Size cap for the local crash log. A larger log is rotated to `<file>.1`
/// before the next line is appended, so the newest records stay small.
const int maxCrashLogBytes = 512 * 1024;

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
    this.durationMs,
  });

  final CrashLogKind kind;
  final String buildId;
  final String? errorType;
  final String? stackTrace;
  final String? reason;

  /// Time spent on the upload attempt for `sent` and `sendFailed` entries.
  /// Null for entries written before timing existed or for a crash record.
  final int? durationMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'buildId': buildId,
    if (errorType != null) 'errorType': errorType,
    if (stackTrace != null) 'stackTrace': stackTrace,
    if (reason != null) 'reason': reason,
    if (durationMs != null) 'durationMs': durationMs,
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

      final rawDuration = decoded['durationMs'];
      final duration = rawDuration is int && rawDuration >= 0
          ? rawDuration
          : null;
      return CrashLogEntry(
        kind: kind,
        buildId: buildId,
        errorType: optional('errorType'),
        stackTrace: optional('stackTrace'),
        reason: optional('reason'),
        durationMs: duration,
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
  Future<void> _tail = Future<void>.value();

  File get _rotated => File('${file.path}.1');

  /// Runs one file action at a time so crash storms cannot interleave lines.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<void> append(CrashLogEntry entry) => _serialized(() async {
    await file.parent.create(recursive: true);
    final line = '${jsonEncode(entry.toJson())}\n';
    if (await file.exists()) {
      final length = await file.length();
      if (length + utf8.encode(line).length > maxCrashLogBytes) {
        if (await _rotated.exists()) await _rotated.delete();
        await file.rename(_rotated.path);
      }
    }
    await file.writeAsString(line, mode: FileMode.append, flush: true);
  });

  Future<List<CrashLogEntry>> read() => _serialized(_readUnlocked);

  Future<List<CrashLogEntry>> _readUnlocked() => _readEntries(file);

  Future<List<CrashLogEntry>> _readEntries(File source) async {
    if (!await source.exists()) return const <CrashLogEntry>[];
    final raw = await source.readAsString();
    final entries = <CrashLogEntry>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final entry = CrashLogEntry.tryParse(trimmed);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  /// Builds a redacted JSON Lines export of the rotated and current logs.
  /// The default keeps only the allowlisted entry fields; a caller can pass
  /// [redact] to re-run stack redaction on each entry.
  Future<String> exportRedacted({String Function(String)? redact}) =>
      _serialized(() async {
        final entries = <CrashLogEntry>[];
        if (await _rotated.exists())
          entries.addAll(await _readEntries(_rotated));
        entries.addAll(await _readEntries(file));
        final buffer = StringBuffer();
        for (final entry in entries) {
          final map = Map<String, Object?>.from(entry.toJson());
          final stack = map['stackTrace'];
          if (stack is String && redact != null) {
            map['stackTrace'] = redact(stack);
          }
          buffer.write('${jsonEncode(map)}\n');
        }
        return buffer.toString();
      });

  /// Visible record of reports that were actually sent to the transport.
  /// Includes the rotated and current logs, oldest first.
  Future<List<CrashLogEntry>> readSent() => _serialized(() async {
    final entries = <CrashLogEntry>[];
    if (await _rotated.exists()) entries.addAll(await _readEntries(_rotated));
    entries.addAll(await _readEntries(file));
    return entries
        .where((entry) => entry.kind == CrashLogKind.sent)
        .toList(growable: false);
  });

  /// Deletes the current log and its rotated file.
  Future<void> clear() => _serialized(() async {
    if (await file.exists()) await file.delete();
    if (await _rotated.exists()) await _rotated.delete();
  });
}
