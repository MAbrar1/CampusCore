import 'package:campuscore_app/features/branding/branding_repository.dart';
import 'package:campuscore_app/features/branding/branding_screen.dart';
import 'package:campuscore_app/platform/crash_report_consent.dart';
import 'package:campuscore_app/platform/crash_report_log.dart';
import 'package:campuscore_app/platform/crash_report_panel.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};
  final List<String> executed = <String>[];

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    executed.add(sql);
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
  clock: () => DateTime.utc(2026, 12, 30, 10),
);

Future<void> _pumpPanel(
  WidgetTester tester, {
  CrashReportConsentStore? store,
  CrashLogReader? local,
  CrashLogReader? sent,
  Future<void> Function()? clearLog,
  CrashLogExporter? exportLog,
}) async {
  tester.view.physicalSize = const Size(1000, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: CrashReportPanel(
            consentStore: store,
            readLocalLog: local,
            readSentLog: sent,
            clearLog: clearLog,
            exportLog: exportLog,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('prompt records allow in workspace_meta', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    await _pumpPanel(
      tester,
      store: store,
      local: () async => const <CrashLogEntry>[],
      sent: () async => const <CrashLogEntry>[],
    );

    expect(find.byKey(const Key('crash-consent-prompt')), findsOneWidget);
    expect(find.byKey(const Key('crash-consent-allow')), findsOneWidget);
    expect(find.byKey(const Key('crash-consent-deny')), findsOneWidget);

    await tester.tap(find.byKey(const Key('crash-consent-allow')));
    await tester.pumpAndSettle();

    expect(meta.executed, hasLength(2));
    expect(meta.executed.first, contains('ON CONFLICT(key) DO UPDATE'));
    expect(meta.executed.last, contains('ON CONFLICT(key) DO NOTHING'));
    expect(
      meta.rows.keys.where(
        (key) => key.startsWith('crash_report.consent_history.'),
      ),
      hasLength(1),
    );
    expect(store.read(), CrashConsentState.granted);
    expect(find.byKey(const Key('crash-consent-prompt')), findsNothing);
    expect(find.byKey(const Key('crash-consent-status')), findsOneWidget);
    expect(find.textContaining('Crash reports are allowed'), findsOneWidget);
  });

  testWidgets('deny saves off and the choice can change later', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    await _pumpPanel(
      tester,
      store: store,
      local: () async => const <CrashLogEntry>[],
      sent: () async => const <CrashLogEntry>[],
    );

    await tester.tap(find.byKey(const Key('crash-consent-deny')));
    await tester.pumpAndSettle();
    expect(store.read(), CrashConsentState.denied);
    expect(find.textContaining('Crash reports are off'), findsOneWidget);

    await tester.tap(find.byKey(const Key('crash-consent-allow')));
    await tester.pumpAndSettle();
    expect(store.read(), CrashConsentState.granted);
    expect(meta.executed, hasLength(4));
    expect(
      meta.rows.keys.where(
        (key) => key.startsWith('crash_report.consent_history.'),
      ),
      hasLength(2),
    );
  });

  testWidgets('shows the local and sent crash logs', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    const local = <CrashLogEntry>[
      CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
        stackTrace: 'at login (login.dart:1:2)',
      ),
      CrashLogEntry(
        kind: CrashLogKind.sendFailed,
        buildId: '9.0.0+1',
        errorType: 'StateError',
        reason: 'transport_failed',
      ),
    ];
    const sent = <CrashLogEntry>[
      CrashLogEntry(
        kind: CrashLogKind.sent,
        buildId: '9.0.0+1',
        errorType: 'StateError',
      ),
    ];

    await _pumpPanel(
      tester,
      store: store,
      local: () async => local,
      sent: () async => sent,
    );

    expect(find.byKey(const Key('crash-log-local-0')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-local-1')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-sent-0')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-sent-1')), findsNothing);
    expect(find.textContaining('crash · build 9.0.0+1'), findsOneWidget);
    expect(find.textContaining('sendFailed · build 9.0.0+1'), findsOneWidget);
    expect(find.textContaining('sent · build 9.0.0+1'), findsOneWidget);
    expect(find.textContaining('Reason: transport_failed'), findsOneWidget);
    expect(find.textContaining('Type: StateError'), findsNWidgets(3));
  });

  testWidgets('exports redacted JSONL, shows the path and render timing', (
    tester,
  ) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    const local = <CrashLogEntry>[
      CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
        stackTrace: 'at login (C:\\Users\\Ali\\login.dart:1:2) alice@example.com',
        durationMs: 12,
      ),
    ];
    String? exported;
    await _pumpPanel(
      tester,
      store: store,
      local: () async => local,
      sent: () async => const <CrashLogEntry>[],
      exportLog: (contents, suggestedName) async {
        exported = contents;
        expect(suggestedName, 'campuscore-crash-log.jsonl');
        return '/tmp/campuscore-crash-log.jsonl';
      },
    );

    expect(find.textContaining('Took 12 ms'), findsOneWidget);
    final export = find.byKey(const Key('crash-log-export'));
    await tester.ensureVisible(export);
    await tester.pumpAndSettle();
    await tester.tap(export);
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported, contains('[redacted-home]'));
    expect(exported, contains('[redacted-email]'));
    expect(exported, isNot(contains('Ali')));
    expect(exported, isNot(contains('alice@example.com')));
    expect(exported, contains('"durationMs":12'));
    expect(find.byKey(const Key('crash-log-export-notice')), findsOneWidget);
    expect(
      find.textContaining('/tmp/campuscore-crash-log.jsonl'),
      findsOneWidget,
    );
  });

  testWidgets('export cancel shows no notice and export failure is safe', (
    tester,
  ) async {
    final store = _store(_FakeMeta());
    const local = <CrashLogEntry>[
      CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
        stackTrace: 'at login',
      ),
    ];
    await _pumpPanel(
      tester,
      store: store,
      local: () async => local,
      sent: () async => const <CrashLogEntry>[],
      exportLog: (_, _) async => null,
    );
    final export = find.byKey(const Key('crash-log-export'));
    await tester.ensureVisible(export);
    await tester.pumpAndSettle();
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crash-log-export-notice')), findsNothing);
    expect(find.textContaining('Could not export'), findsNothing);

    await _pumpPanel(
      tester,
      store: _store(_FakeMeta()),
      local: () async => local,
      sent: () async => const <CrashLogEntry>[],
      exportLog: (_, _) async => throw StateError('disk full /secret'),
    );
    final retryExport = find.byKey(const Key('crash-log-export'));
    await tester.ensureVisible(retryExport);
    await tester.pumpAndSettle();
    await tester.tap(retryExport);
    await tester.pumpAndSettle();
    expect(find.text('Could not export the crash log.'), findsOneWidget);
    expect(find.textContaining('disk full'), findsNothing);
    expect(find.textContaining('/secret'), findsNothing);
  });

  testWidgets('refresh reloads the local log', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    final local = <CrashLogEntry>[
      const CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
      ),
    ];
    await _pumpPanel(
      tester,
      store: store,
      local: () async => List<CrashLogEntry>.of(local),
      sent: () async => const <CrashLogEntry>[],
    );
    expect(find.byKey(const Key('crash-log-local-0')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-local-1')), findsNothing);

    local.add(
      const CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'FormatException',
      ),
    );
    await tester.tap(find.byKey(const Key('crash-log-refresh')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-log-local-1')), findsOneWidget);
    expect(find.textContaining('Type: FormatException'), findsOneWidget);
  });

  testWidgets('clear log calls clear and reloads empty logs', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    var cleared = false;
    var local = <CrashLogEntry>[
      const CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
      ),
    ];
    await _pumpPanel(
      tester,
      store: store,
      local: () async => List<CrashLogEntry>.of(local),
      sent: () async => const <CrashLogEntry>[],
      clearLog: () async {
        cleared = true;
        local = <CrashLogEntry>[];
      },
    );
    expect(find.byKey(const Key('crash-log-local-0')), findsOneWidget);

    await tester.tap(find.byKey(const Key('crash-log-clear')));
    await tester.pumpAndSettle();

    expect(cleared, isTrue);
    expect(find.byKey(const Key('crash-log-local-empty')), findsOneWidget);
    expect(find.byKey(const Key('crash-report-error')), findsNothing);
  });

  testWidgets('refresh clears a previous log read error', (tester) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    var fail = true;
    await _pumpPanel(
      tester,
      store: store,
      local: () async {
        if (fail) throw StateError('disk failed');
        return const <CrashLogEntry>[
          CrashLogEntry(
            kind: CrashLogKind.crash,
            buildId: '9.0.0+1',
            errorType: 'StateError',
          ),
        ];
      },
      sent: () async => const <CrashLogEntry>[],
    );
    expect(find.byKey(const Key('crash-report-error')), findsOneWidget);
    expect(find.text('Could not read the crash logs.'), findsOneWidget);

    fail = false;
    await tester.tap(find.byKey(const Key('crash-log-refresh')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-report-error')), findsNothing);
    expect(find.byKey(const Key('crash-log-local-0')), findsOneWidget);
  });

  testWidgets('Settings route embeds the crash panel with the scope store', (
    tester,
  ) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    tester.view.physicalSize = const Size(1200, 3400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      CrashReportScope(
        consentStore: store,
        child: const MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: BrandingScreen(repository: UnavailableBrandingRepository()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-report-panel')), findsOneWidget);
    expect(find.byKey(const Key('crash-report-card')), findsOneWidget);
    expect(find.byKey(const Key('crash-consent-prompt')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-local-empty')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-sent-empty')), findsOneWidget);
  });

  testWidgets('limited OS keeps only the local log and hides consent controls', (
    tester,
  ) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    const local = <CrashLogEntry>[
      CrashLogEntry(
        kind: CrashLogKind.crash,
        buildId: '9.0.0+1',
        errorType: 'StateError',
      ),
    ];
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: CrashReportPanel(
              consentStore: store,
              readLocalLog: () async => local,
              readSentLog: () async => const <CrashLogEntry>[],
              deviceOs: const DeviceOs(
                os: SupportedOs.windows,
                version: OsVersion(6, 3),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-report-notice')), findsOneWidget);
    expect(
      find.textContaining('Only the local diagnostic log is kept'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('crash-consent-allow')), findsNothing);
    expect(find.byKey(const Key('crash-consent-deny')), findsNothing);
    expect(find.byKey(const Key('crash-consent-prompt')), findsNothing);
    expect(find.textContaining('Sent reports'), findsNothing);
    expect(find.byKey(const Key('crash-log-local-0')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-sent-empty')), findsNothing);
    expect(store.read(), CrashConsentState.undecided);
  });

  testWidgets('limited OS is not asked for upload consent at startup', (
    tester,
  ) async {
    final meta = _FakeMeta();
    final store = _store(meta);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      CrashReportScope(
        consentStore: store,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CrashConsentStartupPrompt(
            navigatorKey: navigatorKey,
            deviceOs: const DeviceOs(
              os: SupportedOs.windows,
              version: OsVersion(6, 3),
            ),
            child: const Scaffold(body: Text('workspace')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-startup-consent-dialog')), findsNothing);
    expect(find.text('workspace'), findsOneWidget);
    expect(store.read(), CrashConsentState.undecided);
  });

  testWidgets('shows an honest state without a workspace store', (
    tester,
  ) async {
    await _pumpPanel(tester);

    expect(find.byKey(const Key('crash-consent-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('crash-consent-prompt')), findsNothing);
    expect(find.byKey(const Key('crash-log-local-empty')), findsOneWidget);
    expect(find.byKey(const Key('crash-log-sent-empty')), findsOneWidget);
  });

  testWidgets('Urdu locale renders right-to-left labels and 44 px actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = _store(_FakeMeta());
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ur'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: CrashReportPanel(consentStore: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('کریش رپورٹس اور تشخیص'), findsOneWidget);
    expect(find.text('کریش رپورٹس کی اجازت دیں'), findsOneWidget);
    expect(
      Directionality.of(
        tester.element(find.byKey(const Key('crash-report-card'))),
      ),
      TextDirection.rtl,
    );
    for (final key in const [
      'crash-consent-allow',
      'crash-consent-deny',
      'crash-log-refresh',
      'crash-log-clear',
      'crash-log-export',
    ]) {
      expect(
        tester.getSize(find.byKey(Key(key))).height,
        greaterThanOrEqualTo(44),
        reason: key,
      );
    }
  });
}
