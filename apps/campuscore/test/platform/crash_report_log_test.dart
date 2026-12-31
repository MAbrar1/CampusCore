import 'dart:io';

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
