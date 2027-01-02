import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/platform/crash_report_consent.dart';
import 'package:campuscore_app/platform/crash_report_log.dart';
import 'package:flutter_test/flutter_test.dart';

Future<CrashLog> _tempLog(Directory dir) async =>
    CrashLog(File('${dir.path}${Platform.pathSeparator}crash_log.jsonl'));

void main() {
  test('concurrent appends are serialized into valid lines', () async {
    final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
    addTearDown(() => dir.delete(recursive: true));
    final log = await _tempLog(dir);

    await Future.wait(<Future<void>>[
      for (var i = 0; i < 25; i++)
        log.append(
          CrashLogEntry(
            kind: CrashLogKind.crash,
            buildId: '9.0.0+1',
            errorType: 'OtherError',
            reason: 'entry-$i',
          ),
        ),
    ]);

    final entries = await log.read();
    expect(entries, hasLength(25));
    expect(entries.every((e) => e.buildId == '9.0.0+1'), isTrue);
  });

  test('a log above the cap rotates before the next append', () async {
    final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
    addTearDown(() => dir.delete(recursive: true));
    final log = await _tempLog(dir);
    await log.file.writeAsString('x' * (maxCrashLogBytes + 1));

    await log.append(
      const CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
      ),
    );

    final rotated = File('${log.file.path}.1');
    expect(await rotated.exists(), isTrue);
    expect(await rotated.length(), maxCrashLogBytes + 1);
    final entries = await log.read();
    expect(entries, hasLength(1));
    expect(entries.single.errorType, 'StateError');
  });

  test('redacted export includes rotated and current entries with timing', () async {
    final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
    addTearDown(() => dir.delete(recursive: true));
    final log = await _tempLog(dir);
    await File('${log.file.path}.1').writeAsString(
      '${jsonEncode(const CrashLogEntry(kind: CrashLogKind.crash, buildId: '9.0.0+0', errorType: 'StateError').toJson())}\n',
    );
    await log.append(
      const CrashLogEntry(
        kind: CrashLogKind.sent,
        buildId: '9.0.0+1',
        errorType: 'StateError',
        stackTrace: 'at x (C:\\Users\\Ali\\x.dart:1:1) alice@example.com',
        durationMs: 42,
      ),
    );

    final raw = await log.exportRedacted(redact: redactStackTrace);
    final lines = raw
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .map(CrashLogEntry.tryParse)
        .toList();

    expect(lines, hasLength(2));
    expect(lines.first?.buildId, '9.0.0+0');
    expect(lines.last?.durationMs, 42);
    expect(raw, contains('[redacted-home]'));
    expect(raw, contains('[redacted-email]'));
    expect(raw, isNot(contains('Ali')));
    expect(raw, isNot(contains('alice@example.com')));
    expect(raw, contains('"durationMs":42'));
  });

  test('sent log includes rotated and current sent entries after rotation', () async {
    final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
    addTearDown(() => dir.delete(recursive: true));
    final log = await _tempLog(dir);
    await File('${log.file.path}.1').writeAsString(
      '${jsonEncode(const CrashLogEntry(kind: CrashLogKind.sent, buildId: '9.0.0+0', reason: 'old').toJson())}\n'
      '${jsonEncode(const CrashLogEntry(kind: CrashLogKind.crash, buildId: '9.0.0+0').toJson())}\n',
    );
    await log.append(
      const CrashLogEntry(kind: CrashLogKind.sent, buildId: '9.0.0+1', reason: 'new'),
    );
    await log.append(
      const CrashLogEntry(kind: CrashLogKind.sendFailed, buildId: '9.0.0+1'),
    );

    final sent = await log.readSent();
    expect(sent.map((entry) => entry.reason), <String>['old', 'new']);
    expect(sent.map((entry) => entry.buildId), <String>['9.0.0+0', '9.0.0+1']);
  });

  test('clear removes the current and rotated log files', () async {
    final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
    addTearDown(() => dir.delete(recursive: true));
    final log = await _tempLog(dir);
    await log.append(
      const CrashLogEntry(kind: CrashLogKind.crash, buildId: '9.0.0+1'),
    );
    await File('${log.file.path}.1').writeAsString('old');

    await log.clear();

    expect(await log.file.exists(), isFalse);
    expect(await File('${log.file.path}.1').exists(), isFalse);
    expect(await log.read(), isEmpty);
  });
}
