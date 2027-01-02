import 'dart:io';

import 'package:campuscore_app/platform/crash_report_consent.dart';
import 'package:campuscore_app/platform/crash_report_log.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};
  final List<String> executed = <String>[];
  bool failSelect = false;

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    executed.add(sql);
    final key = parameters[0] as String;
    rows[key] = parameters[1] as String;
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    if (failSelect) throw StateError('meta read failed');
    final key = parameters.first as String;
    final value = rows[key];
    if (value == null) return const <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      <String, Object?>{'key': key, 'value': value},
    ];
  }
}

class _FakeTransport {
  final List<RedactedCrashReport> sentReports = <RedactedCrashReport>[];
  bool shouldFail = false;

  Future<void> send(RedactedCrashReport report) async {
    if (shouldFail) throw StateError('network failed with alice@example.com');
    sentReports.add(report);
  }
}

CrashReportConsentStore _store(
  _FakeMeta meta, {
  String actor = 'actor-1',
  String device = 'device-1',
}) => CrashReportConsentStore(
  execute: meta.execute,
  select: meta.select,
  actorScope: actor,
  deviceScope: device,
  clock: () => DateTime.utc(2026, 12, 30, 10),
);

Future<CrashLog> _tempLog(Directory dir) async =>
    CrashLog(File('${dir.path}${Platform.pathSeparator}crash_log.jsonl'));

void main() {
  group('crash redaction', () {
    test('removes personal, secret and school-data patterns', () {
      final event = CrashEvent(
        errorType: 'StateError',
        stackTrace:
            'at login (file:///C:/Users/Ali/app/login.dart:42:5)\n'
            'at mixed (C:\\Users/Ali/app/mixed.dart:1:2)\n'
            'at grades (/home/ali/app/marks.dart:18:3)\n'
            'contact alice@example.com or +92 300 1234567\n'
            'Bearer abc.def.ghi Password=hunter2 '
            'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.signature\n'
            'student_id=123456789 amount=50000 token=${'A' * 40}',
      );
      final report = redactCrashReport(event: event, buildId: '9.0.0+1');
      final json = report.toJson().toString();

      expect(report.buildId, '9.0.0+1');
      expect(report.errorType, 'StateError');
      expect(report.stackTrace, contains('login.dart:42:5'));
      expect(report.stackTrace, contains('[redacted-home]'));
      expect(report.stackTrace, contains('[redacted-email]'));
      expect(report.stackTrace, contains('[redacted-secret]'));
      expect(report.stackTrace, contains('[redacted-number]'));
      for (final leaked in <String>[
        'Ali',
        'ali',
        'alice@example.com',
        '+92 300 1234567',
        'hunter2',
        'abc.def.ghi',
        '123456789',
        '50000',
        'eyJhbGciOiJIUzI1NiJ9',
        'A' * 40,
      ]) {
        expect(json, isNot(contains(leaked)), reason: leaked);
      }
    });

    test('classifies unknown error types and caps build and stack text', () {
      expect(classifyCrashErrorType('StateError'), 'StateError');
      expect(classifyCrashErrorType('StudentAliException'), 'OtherError');
      final report = redactCrashReport(
        event: CrashEvent(errorType: 'AliException', stackTrace: 'x ' * 5000),
        buildId: 'bad build id with spaces',
      );
      expect(report.errorType, 'OtherError');
      expect(report.buildId, 'unknown');
      expect(report.stackTrace.endsWith('...[truncated]'), isTrue);
      expect(report.stackTrace.length, greaterThan(maxCrashStackTraceLength));
    });
  });

  group('crash consent store', () {
    test('starts undecided and stores a decision per user and device', () {
      final meta = _FakeMeta();
      final store = _store(meta);
      expect(store.read(), CrashConsentState.undecided);
      expect(meta.executed, isEmpty);

      store.record(CrashConsentState.granted);
      expect(meta.executed, hasLength(2));
      expect(meta.executed.first, contains('workspace_meta'));
      expect(
        meta.rows.keys.where(
          (key) => key.startsWith('crash_report.consent_history.'),
        ),
        hasLength(1),
      );
      expect(store.read(), CrashConsentState.granted);
      expect(
        _store(meta, actor: 'actor-2').read(),
        CrashConsentState.undecided,
      );
      expect(
        _store(meta, device: 'device-2').read(),
        CrashConsentState.undecided,
      );

      store.record(CrashConsentState.denied);
      expect(store.read(), CrashConsentState.denied);
      expect(
        meta.rows.keys.where(
          (key) => key.startsWith('crash_report.consent_history.'),
        ),
        hasLength(2),
      );
    });

    test('refuses storing undecided and fails closed on corrupted data', () {
      final meta = _FakeMeta();
      final store = _store(meta);
      expect(
        () => store.record(CrashConsentState.undecided),
        throwsArgumentError,
      );
      expect(meta.executed, isEmpty);

      meta.rows[CrashReportConsentStore.key] = 'not-json';
      expect(store.read(), CrashConsentState.undecided);
      meta.rows[CrashReportConsentStore.key] = '[]';
      expect(store.read(), CrashConsentState.undecided);
    });
  });

  group('crash report service', () {
    test(
      'records local log only while consent is undecided or denied',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final meta = _FakeMeta();
        final store = _store(meta);
        final transport = _FakeTransport();
        final service = CrashReportService(
          consentStore: store,
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
          transport: transport.send,
        );
        const event = CrashEvent(
          errorType: 'FormatException',
          stackTrace: 'at parse (C:\\Users\\Ali\\app\\fees.dart:12:4)',
        );

        await service.recordCrash(event);
        expect(transport.sentReports, isEmpty);
        expect(await log.readSent(), isEmpty);
        var entries = await log.read();
        expect(entries, hasLength(1));
        expect(entries.single.kind, CrashLogKind.crash);
        expect(entries.single.buildId, '9.0.0+1');
        expect(await log.file.readAsString(), isNot(contains('Ali')));

        store.record(CrashConsentState.denied);
        await service.recordCrash(event);
        expect(transport.sentReports, isEmpty);
        entries = await log.read();
        expect(
          entries.where((e) => e.kind == CrashLogKind.crash),
          hasLength(2),
        );
        expect(await log.readSent(), isEmpty);
      },
    );

    test(
      'school policy off blocks sending even when consent is granted',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final meta = _FakeMeta();
        final store = _store(meta)..record(CrashConsentState.granted);
        final transport = _FakeTransport();
        final service = CrashReportService(
          consentStore: store,
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: false,
          transport: transport.send,
        );

        await service.recordCrash(
          const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
        );
        expect(transport.sentReports, isEmpty);
        expect(await log.readSent(), isEmpty);
        expect((await log.read()).single.kind, CrashLogKind.crash);
      },
    );

    test(
      'granted consent and policy send a redacted report and log it',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final meta = _FakeMeta();
        final store = _store(meta)..record(CrashConsentState.granted);
        final transport = _FakeTransport();
        final service = CrashReportService(
          consentStore: store,
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
          transport: transport.send,
        );

        await service.recordCrash(
          const CrashEvent(
            errorType: 'StateError',
            stackTrace:
                'at pay (file:///home/ali/app/fees.dart:7:1) '
                'alice@example.com',
          ),
        );

        expect(transport.sentReports, hasLength(1));
        final sent = transport.sentReports.single;
        expect(sent.buildId, '9.0.0+1');
        expect(sent.errorType, 'StateError');
        expect(sent.stackTrace, isNot(contains('ali')));
        expect(sent.stackTrace, isNot(contains('alice@example.com')));
        final entries = await log.read();
        expect(entries.map((e) => e.kind), <CrashLogKind>[
          CrashLogKind.crash,
          CrashLogKind.sent,
        ]);
        final sentLog = await log.readSent();
        expect(sentLog, hasLength(1));
        expect(sentLog.single.stackTrace, contains('[redacted-home]'));
        expect(
          await log.file.readAsString(),
          isNot(contains('alice@example.com')),
        );
      },
    );

    test(
      'transport failure is logged without throwing or leaking data',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final meta = _FakeMeta();
        final store = _store(meta)..record(CrashConsentState.granted);
        final transport = _FakeTransport()..shouldFail = true;
        final service = CrashReportService(
          consentStore: store,
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
          transport: transport.send,
        );

        await service.recordCrash(
          const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
        );

        final entries = await log.read();
        expect(entries.map((e) => e.kind), <CrashLogKind>[
          CrashLogKind.crash,
          CrashLogKind.sendFailed,
        ]);
        expect(entries.last.reason, 'transport_failed');
        expect(await log.readSent(), isEmpty);
        expect(
          await log.file.readAsString(),
          isNot(contains('alice@example.com')),
        );
      },
    );

    test(
      'does not reuse consent across devices and fails closed on read error',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final meta = _FakeMeta();
        _store(meta)..record(CrashConsentState.granted);
        final otherDeviceStore = _store(meta, device: 'device-2');
        final transport = _FakeTransport();
        final service = CrashReportService(
          consentStore: otherDeviceStore,
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
          transport: transport.send,
        );

        await service.recordCrash(
          const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
        );
        expect(transport.sentReports, isEmpty);
        expect(await log.readSent(), isEmpty);
        expect((await log.read()).single.kind, CrashLogKind.crash);

        meta.failSelect = true;
        await service.recordCrash(
          const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
        );
        expect(transport.sentReports, isEmpty);
        expect(await log.readSent(), isEmpty);
        expect(
          (await log.read()).where((e) => e.kind == CrashLogKind.crash),
          hasLength(2),
        );
      },
    );

    test('local log skips malformed lines and keeps valid entries', () async {
      final dir = await Directory.systemTemp.createTemp('cc-crash-log-');
      addTearDown(() => dir.delete(recursive: true));
      final log = await _tempLog(dir);
      await log.append(
        const CrashLogEntry(kind: CrashLogKind.crash, buildId: '9.0.0+1'),
      );
      await log.file.writeAsString(
        'not-json\n{"kind":"unknown","buildId":"9.0.0+1"}\n',
        mode: FileMode.append,
      );
      await log.append(
        const CrashLogEntry(kind: CrashLogKind.sent, buildId: '9.0.0+1'),
      );

      final entries = await log.read();
      expect(entries, hasLength(2));
      expect(await log.readSent(), hasLength(1));
    });
  });
}
