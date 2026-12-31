import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/platform/crash_report_consent.dart';
import 'package:campuscore_app/platform/crash_report_handler.dart';
import 'package:campuscore_app/platform/crash_report_log.dart';
import 'package:campuscore_app/platform/crash_report_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    final key = parameters[0] as String;
    rows[key] = parameters[1] as String;
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    final key = parameters.first as String;
    final value = rows[key];
    if (value == null) return const <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      <String, Object?>{'key': key, 'value': value},
    ];
  }
}

CrashReportConsentStore _store(_FakeMeta meta) => CrashReportConsentStore(
  execute: meta.execute,
  select: meta.select,
  actorScope: 'actor-1',
  deviceScope: 'device-1',
  clock: () => DateTime.utc(2026, 12, 31, 10),
);

Future<CrashLog> _tempLog(Directory dir) async =>
    CrashLog(File('${dir.path}${Platform.pathSeparator}crash_log.jsonl'));

Future<List<CrashLogEntry>> _waitForEntries(CrashLog log, int count) async {
  for (var i = 0; i < 100; i++) {
    final entries = await log.read();
    if (entries.length >= count) return entries;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return log.read();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalFlutterError = FlutterError.onError;
  final originalPlatformError = PlatformDispatcher.instance.onError;
  var previousFlutterCalls = 0;

  tearDown(() {
    CrashReportHandler.restore();
    FlutterError.onError = originalFlutterError;
    PlatformDispatcher.instance.onError = originalPlatformError;
    previousFlutterCalls = 0;
  });

  group('global crash handler', () {
    test(
      'records a redacted local crash and calls the previous handler',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-handler-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final service = CrashReportService(
          consentStore: _store(_FakeMeta()),
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
        );
        FlutterError.onError = (_) => previousFlutterCalls++;
        CrashReportHandler.install(service);

        FlutterError.onError!(
          FlutterErrorDetails(
            exception: StateError('secret alice@example.com'),
            stack: StackTrace.fromString(
              'at login (C:\\Users\\Ali\\app\\login.dart:1:2)',
            ),
          ),
        );

        final entries = await _waitForEntries(log, 1);
        expect(previousFlutterCalls, 1);
        expect(entries, hasLength(1));
        expect(entries.single.kind, CrashLogKind.crash);
        expect(entries.single.errorType, 'StateError');
        expect(entries.single.buildId, '9.0.0+1');
        final raw = await log.file.readAsString();
        expect(raw, isNot(contains('Ali')));
        expect(raw, isNot(contains('alice@example.com')));
        expect(raw, contains('[redacted-home]'));
      },
    );

    test(
      'platform error records locally and keeps the previous result',
      () async {
        final dir = await Directory.systemTemp.createTemp('cc-handler-');
        addTearDown(() => dir.delete(recursive: true));
        final log = await _tempLog(dir);
        final service = CrashReportService(
          consentStore: _store(_FakeMeta()),
          log: log,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
        );
        PlatformDispatcher.instance.onError = (error, stack) => true;
        CrashReportHandler.install(service);

        final handled = PlatformDispatcher.instance.onError!(
          ArgumentError('failed'),
          StackTrace.fromString('at sync (sync.dart:4:2)'),
        );

        expect(handled, isTrue);
        final entries = await _waitForEntries(log, 1);
        expect(entries.single.kind, CrashLogKind.crash);
        expect(entries.single.errorType, 'ArgumentError');
      },
    );

    test('reinstalling swaps the service without stacking hooks', () async {
      final dir = await Directory.systemTemp.createTemp('cc-handler-');
      addTearDown(() => dir.delete(recursive: true));
      final firstLog = CrashLog(
        File('${dir.path}${Platform.pathSeparator}first.jsonl'),
      );
      final secondLog = CrashLog(
        File('${dir.path}${Platform.pathSeparator}second.jsonl'),
      );
      final meta = _FakeMeta();
      final consent = _store(meta);
      FlutterError.onError = (_) => previousFlutterCalls++;
      CrashReportHandler.install(
        CrashReportService(
          consentStore: consent,
          log: firstLog,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
        ),
      );
      CrashReportHandler.install(
        CrashReportService(
          consentStore: consent,
          log: secondLog,
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
        ),
      );

      FlutterError.onError!(
        FlutterErrorDetails(
          exception: StateError('second'),
          stack: StackTrace.fromString('frame:1:2'),
        ),
      );

      final entries = await _waitForEntries(secondLog, 1);
      expect(entries, hasLength(1));
      expect(await firstLog.read(), isEmpty);
      expect(previousFlutterCalls, 1);
    });

    test('restore puts the previous handlers back', () {
      FlutterError.onError = (_) => previousFlutterCalls++;
      PlatformDispatcher.instance.onError = (error, stack) => true;
      final flutter = FlutterError.onError;
      final platform = PlatformDispatcher.instance.onError;
      CrashReportHandler.install(
        CrashReportService(
          consentStore: _store(_FakeMeta()),
          log: CrashLog(File('unused.jsonl')),
          buildId: '9.0.0+1',
          schoolPolicyAllows: true,
        ),
      );

      CrashReportHandler.restore();

      expect(FlutterError.onError, same(flutter));
      expect(PlatformDispatcher.instance.onError, same(platform));
    });
  });

  group('startup consent prompt', () {
    testWidgets('asks at startup and stores the allow choice', (tester) async {
      final meta = _FakeMeta();
      final store = _store(meta);
      await tester.pumpWidget(
        CrashReportScope(
          consentStore: store,
          child: const CampusCoreApp(localeOverride: Locale('en')),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('crash-startup-consent-dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('crash-startup-consent-allow')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('crash-startup-consent-deny')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('crash-startup-consent-allow')));
      await tester.pumpAndSettle();

      expect(store.read(), CrashConsentState.granted);
      expect(
        find.byKey(const Key('crash-startup-consent-dialog')),
        findsNothing,
      );
      expect(meta.rows.keys, contains(CrashReportConsentStore.key));
    });

    testWidgets('deny saves off and no prompt returns while decided', (
      tester,
    ) async {
      final meta = _FakeMeta();
      final store = _store(meta);
      await tester.pumpWidget(
        CrashReportScope(
          consentStore: store,
          child: const CampusCoreApp(localeOverride: Locale('en')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('crash-startup-consent-deny')));
      await tester.pumpAndSettle();
      expect(store.read(), CrashConsentState.denied);

      await tester.pumpWidget(
        CrashReportScope(
          consentStore: store,
          child: CampusCoreApp(
            key: UniqueKey(),
            localeOverride: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('crash-startup-consent-dialog')),
        findsNothing,
      );
    });

    testWidgets('already granted consent never shows the prompt', (
      tester,
    ) async {
      final meta = _FakeMeta();
      final store = _store(meta)..record(CrashConsentState.granted);
      await tester.pumpWidget(
        CrashReportScope(
          consentStore: store,
          child: const CampusCoreApp(localeOverride: Locale('en')),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('crash-startup-consent-dialog')),
        findsNothing,
      );
    });

    testWidgets('no workspace store means no prompt', (tester) async {
      await tester.pumpWidget(
        const CampusCoreApp(localeOverride: Locale('en')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('crash-startup-consent-dialog')),
        findsNothing,
      );
    });
  });
}
