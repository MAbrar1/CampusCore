import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/lifecycle/lifecycle_models.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_repository.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_screen.dart';

class _Call {
  _Call(this.kind, this.payload);
  final String kind;
  final Map<String, Object?> payload;
}

class _FakeSource implements LifecycleDataSource {
  _FakeSource(this.overview);

  Map<String, Object?> overview;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;
  String failCode = 'invalid_transition';
  String failMessage = 'That transition is not legal.';
  final List<_Call> attempts = <_Call>[];
  final List<_Call> accepted = <_Call>[];
  Map<String, Object?> Function(String kind, Map<String, Object?> payload)?
  onExecute;

  @override
  Future<LifecycleOverview> loadOverview() async {
    if (offline || loadOffline) {
      throw const LifecycleRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    return LifecycleOverview.fromJson(overview);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    attempts.add(_Call(kind, payload));
    if (offline) {
      throw const LifecycleRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failKind == kind) {
      throw LifecycleRepositoryException(failCode, failMessage);
    }
    accepted.add(_Call(kind, payload));
    return onExecute?.call(kind, payload) ?? <String, Object?>{'ok': true};
  }
}

Map<String, Object?> _baseOverview({bool empty = false}) => <String, Object?>{
  'settings': <String, Object?>{'graceDays': 30, 'undoDays': 7},
  'people': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'person-1',
            'kind': 'student',
            'reference': 'STU-1001',
            'cohort': '2026',
            'state': 'graduating',
            'effectiveDate': '2026-12-01',
            'graceUntil': '2026-12-31',
            'duesOutstandingMinor': 0,
            'clearanceHold': false,
            'history': <Object?>[
              <String, Object?>{
                'id': 'tr-1',
                'from': 'active',
                'to': 'graduating',
                'reason': 'Completed coursework',
                'effectiveDate': '2026-12-01',
              },
            ],
          },
        ],
  'graduationRuns': <Object?>[],
  'certificates': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'cert-1',
            'serial': 'CERT-000001',
            'personId': 'person-1',
            'type': 'leaving',
            'status': 'valid',
            'reason': 'Leaving school',
            'duplicate': false,
          },
        ],
  'alumni': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'alumni-1',
            'personId': 'person-1',
            'reference': 'STU-1001',
            'cohort': '2026',
            'status': 'invited',
          },
        ],
  'donations': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'don-1',
            'receiptNo': 'DON-000001',
            'alumniId': 'alumni-1',
            'personId': 'person-1',
            'amountMinor': 50000,
            'currency': 'PKR',
            'journalId': 'journal-1',
            'feeTotalsExcluded': true,
            'at': '2026-12-20T10:00:00Z',
          },
        ],
  'retention': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{'dataClass': 'certificates', 'retentionDays': 365},
        ],
  'purges': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'purge-1',
            'dataClass': 'certificates',
            'reason': 'Retention due',
            'status': 'scheduled',
            'scheduledFor': '2026-12-30T00:00:00Z',
            'exportOffered': true,
          },
        ],
  'generatedAt': '2026-12-25T09:00:00Z',
  'auditCount': 4,
};

Widget _app(Widget home, {bool urdu = false}) => MaterialApp(
  locale: Locale(urdu ? 'ur' : 'en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  home: Scaffold(body: home),
);

Future<void> _pump(
  WidgetTester tester,
  LifecycleRepository repository, {
  bool canWrite = true,
  bool canApprove = false,
  bool canRead = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1500, 3600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      LifecycleScreen(
        repository: repository,
        canRead: canRead,
        canWrite: canWrite,
        canApprove: canApprove,
      ),
      urdu: urdu,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows loading, then ready content for FAM-18', (tester) async {
    final source = _FakeSource(_baseOverview());
    final repo = LifecycleRepository(source: source);
    await _pump(tester, repo);
    expect(find.byKey(const Key('lifecycle-title')), findsOneWidget);
    expect(find.textContaining('STU-1001'), findsWidgets);
    expect(find.byKey(const Key('lifecycle-cert-CERT-000001')), findsOneWidget);
    expect(find.textContaining('DON-000001'), findsOneWidget);
    expect(find.byKey(const Key('lifecycle-empty')), findsNothing);
  });

  testWidgets('shows loading before the overview arrives', (tester) async {
    final source = _FakeSource(_baseOverview());
    final repo = LifecycleRepository(source: source);
    tester.view.physicalSize = const Size(1500, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(LifecycleScreen(repository: repo)));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('shows the empty state when there are no records', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview(empty: true));
    await _pump(tester, LifecycleRepository(source: source));
    expect(find.byKey(const Key('lifecycle-empty')), findsOneWidget);
  });

  testWidgets('shows error with retry and recovers', (tester) async {
    final source = _FakeSource(_baseOverview())..loadOffline = true;
    await _pump(tester, LifecycleRepository(source: source));
    expect(find.byKey(const Key('lifecycle-error')), findsOneWidget);
    expect(find.textContaining('cannot reach the server'), findsOneWidget);
    source.loadOffline = false;
    await tester.tap(find.byKey(const Key('lifecycle-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lifecycle-error')), findsNothing);
    expect(find.textContaining('STU-1001'), findsWidgets);
  });

  testWidgets('shows permission denied when the role cannot read', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview());
    await _pump(tester, LifecycleRepository(source: source), canRead: false);
    expect(find.byKey(const Key('lifecycle-denied')), findsOneWidget);
    expect(source.attempts, isEmpty);
  });

  testWidgets('read-only role sees the banner and disabled actions', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview());
    await _pump(tester, LifecycleRepository(source: source), canWrite: false);
    expect(find.byKey(const Key('lifecycle-read-only')), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('lifecycle-p-save')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('shows the saved snapshot when offline after a good load', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview());
    final repo = LifecycleRepository(source: source);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('lifecycle-cached')), findsOneWidget);
    expect(find.textContaining('STU-1001'), findsWidgets);
  });

  testWidgets('shows a conflict banner for a rule failure', (tester) async {
    final source = _FakeSource(_baseOverview())..failKind = 'person_transition';
    await _pump(tester, LifecycleRepository(source: source));
    await tester.enterText(
      find.byKey(const Key('lifecycle-t-person')),
      'person-1',
    );
    await tester.enterText(
      find.byKey(const Key('lifecycle-t-state')),
      'archived',
    );
    await tester.enterText(
      find.byKey(const Key('lifecycle-t-reason')),
      'Retired',
    );
    await tester.tap(find.byKey(const Key('lifecycle-t-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lifecycle-conflict')), findsOneWidget);
    expect(find.byKey(const Key('lifecycle-action-error')), findsOneWidget);
    expect(find.textContaining('not legal'), findsOneWidget);
  });

  testWidgets(
    'queues a T1 change offline and replays with the same operation id',
    (tester) async {
      final source = _FakeSource(_baseOverview(empty: true));
      final store = MemoryLifecycleOutboxStore();
      final repo = LifecycleRepository(source: source, outbox: store);
      await _pump(tester, repo);
      source.offline = true;
      await tester.enterText(
        find.byKey(const Key('lifecycle-p-kind')),
        'student',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-p-ref')),
        'STU-2002',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-p-cohort')),
        '2027',
      );
      await tester.tap(find.byKey(const Key('lifecycle-p-save')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 1);
      expect(find.byKey(const Key('lifecycle-queued')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-notice')), findsOneWidget);
      final queuedId = '${(store.read()['entries'] as List).first['opId']}';
      expect(queuedId, isNotEmpty);

      // A second offline T1 change appends to the same outbox.
      await tester.enterText(
        find.byKey(const Key('lifecycle-d-reason')),
        'Library fund',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-d-alumni')),
        'alumni-1',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-d-amount')),
        '25000',
      );
      await tester.tap(find.byKey(const Key('lifecycle-d-save')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 2);

      // Reconnect and replay in order. Both keep their original operation ids.
      source.offline = false;
      await tester.tap(find.byKey(const Key('lifecycle-flush')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 0);
      expect(source.accepted.map((call) => call.kind).toList(), <String>[
        'person_register',
        'donation_record',
      ]);
      final registerAttempts = source.attempts
          .where((call) => call.kind == 'person_register')
          .toList();
      expect(
        registerAttempts.length,
        greaterThanOrEqualTo(2),
        reason: 'an offline attempt plus one replay',
      );
      expect(
        registerAttempts.map((call) => call.payload['operationId']).toSet(),
        <Object?>{queuedId},
        reason: 'every retry reuses the stable queued operation id',
      );
      expect(
        source.accepted.where((call) => call.kind == 'person_register').length,
        1,
      );
      expect(registerAttempts.last.payload['reference'], 'STU-2002');
      final donation = source.accepted.last.payload;
      expect(donation['amountMinor'], 25000);
      expect(donation['currency'], 'PKR');
      expect(donation['alumniId'], 'alumni-1');
    },
  );

  testWidgets('issues a certificate and shows the one-time verify token', (
    tester,
  ) async {
    final overview = _baseOverview();
    final source = _FakeSource(overview)
      ..onExecute = (kind, payload) {
        if (kind == 'certificate_issue') {
          return <String, Object?>{
            'id': 'cert-2',
            'serial': 'CERT-000002',
            'personId': 'person-1',
            'type': 'leaving',
            'status': 'valid',
            'reason': 'Leaving',
            'verifyToken': 'tok-once-123',
            'qrPayload': 'campuscore://verify/certificate/t/b/CERT-000002?token=tok-once-123',
          };
        }
        return <String, Object?>{'ok': true};
      };
    final repo = LifecycleRepository(source: source);
    await _pump(tester, repo);
    await tester.enterText(
      find.byKey(const Key('lifecycle-c-person')),
      'person-1',
    );
    await tester.enterText(
      find.byKey(const Key('lifecycle-c-type')),
      'leaving',
    );
    await tester.enterText(
      find.byKey(const Key('lifecycle-c-reason')),
      'Leaving school',
    );
    await tester.tap(find.byKey(const Key('lifecycle-c-issue')));
    await tester.pumpAndSettle();
    expect(find.textContaining('tok-once-123'), findsOneWidget);
    expect(
      find.textContaining('campuscore://verify/certificate/'),
      findsOneWidget,
    );
    expect(source.accepted.single.payload['type'], 'leaving');
  });

  testWidgets('previews graduation, commits and shows the dry run counts', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview())
      ..onExecute = (kind, payload) {
        if (kind == 'graduation_preview') {
          return <String, Object?>{
            'id': 'dry-1',
            'cohort': '2026',
            'effectiveDate': '2026-12-31',
            'ready': 1,
            'blocked': 0,
            'people': <Object?>[],
            'hash': 'abc',
          };
        }
        return <String, Object?>{'ok': true};
      };
    await _pump(tester, LifecycleRepository(source: source));
    await tester.enterText(find.byKey(const Key('lifecycle-g-cohort')), '2026');
    await tester.enterText(
      find.byKey(const Key('lifecycle-g-date')),
      '2026-12-31',
    );
    await tester.tap(find.byKey(const Key('lifecycle-g-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lifecycle-g-result')), findsOneWidget);
    expect(find.textContaining('1 ready, 0 blocked'), findsOneWidget);
    final dryField = tester.widget<TextField>(
      find.byKey(const Key('lifecycle-g-dryrun')),
    );
    expect(dryField.controller?.text, 'dry-1');
    await tester.enterText(
      find.byKey(const Key('lifecycle-g-reason')),
      'Annual graduation',
    );
    await tester.tap(find.byKey(const Key('lifecycle-g-commit')));
    await tester.pumpAndSettle();
    final commit = source.accepted.last;
    expect(commit.kind, 'graduation_commit');
    expect(commit.payload['dryRunId'], 'dry-1');
    expect(commit.payload['reason'], 'Annual graduation');
  });

  testWidgets('owner approves and executes a purge; non-owner cannot approve', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview());
    await _pump(tester, LifecycleRepository(source: source), canApprove: false);
    expect(
      find.byKey(const Key('lifecycle-purge-approve-purge-1')),
      findsNothing,
    );
    final ownerSource = _FakeSource(_baseOverview());
    await _pump(
      tester,
      LifecycleRepository(source: ownerSource),
      canApprove: true,
    );
    await tester.tap(find.byKey(const Key('lifecycle-purge-approve-purge-1')));
    await tester.pumpAndSettle();
    expect(ownerSource.accepted.single.kind, 'purge_approve');
    expect(ownerSource.accepted.single.payload['purgeId'], 'purge-1');
  });

  testWidgets('renders Urdu strings and isolates dates and serials', (
    tester,
  ) async {
    final source = _FakeSource(_baseOverview());
    await _pump(tester, LifecycleRepository(source: source), urdu: true);
    expect(find.text('لائف سائیکل، گریجویشن اور ایلومنی'), findsOneWidget);
    expect(find.textContaining('گریس ونڈو'), findsOneWidget);
    expect(find.textContaining('\u2066STU-1001\u2069'), findsWidgets);
    expect(find.textContaining('\u20662026-12-31\u2069'), findsWidgets);
    expect(find.textContaining('\u2066CERT-000001\u2069'), findsOneWidget);
    expect(find.textContaining('طالب علم · گریجویشن میں'), findsOneWidget);
    expect(find.textContaining('چھٹی · درست'), findsOneWidget);
    expect(find.textContaining('· مدعو'), findsOneWidget);
    expect(find.textContaining('اسناد · شیڈول شدہ'), findsOneWidget);
  });

  testWidgets(
    'localizes all known server lifecycle values in Urdu and keeps unknown values visible',
    (tester) async {
      final overview = _baseOverview();
      overview['people'] = <Object?>[
        <String, Object?>{
          'id': 'person-1',
          'kind': 'staff',
          'reference': 'STF-1001',
          'state': 'archived',
          'effectiveDate': '2026-12-01',
          'history': <Object?>[
            <String, Object?>{
              'id': 'tr-1',
              'from': 'verification_only',
              'to': 'archived',
              'reason': 'Retired record',
            },
          ],
        },
        <String, Object?>{
          'id': 'person-2',
          'kind': 'prefect',
          'reference': 'NEW-1',
          'state': 'suspended',
          'effectiveDate': '2026-12-01',
        },
      ];
      overview['graduationRuns'] = <Object?>[
        <String, Object?>{
          'id': 'run-1',
          'cohort': '2026',
          'status': 'committed',
          'personIds': <Object?>['person-1'],
          'undoUntil': '2027-01-01T00:00:00Z',
        },
        <String, Object?>{
          'id': 'run-2',
          'cohort': '2025',
          'status': 'undone',
          'personIds': <Object?>[],
          'undoUntil': '',
        },
      ];
      overview['certificates'] = <Object?>[
        <String, Object?>{
          'serial': 'CERT-000011',
          'personId': 'person-1',
          'type': 'character',
          'status': 'revoked',
        },
        <String, Object?>{
          'serial': 'CERT-000012',
          'personId': 'person-1',
          'type': 'graduation',
          'status': 'valid',
        },
        <String, Object?>{
          'serial': 'CERT-000013',
          'personId': 'person-1',
          'type': 'bonafide',
          'status': 'valid',
        },
        <String, Object?>{
          'serial': 'CERT-000014',
          'personId': 'person-1',
          'type': 'fee_clearance',
          'status': 'valid',
        },
        <String, Object?>{
          'serial': 'CERT-000015',
          'personId': 'person-1',
          'type': 'transfer',
          'status': 'valid',
        },
      ];
      overview['alumni'] = <Object?>[
        <String, Object?>{
          'id': 'alumni-2',
          'reference': 'STU-1002',
          'cohort': '2025',
          'status': 'revoked',
        },
      ];
      overview['retention'] = <Object?>[
        <String, Object?>{'dataClass': 'certificates', 'retentionDays': 365},
        <String, Object?>{'dataClass': 'graduation_previews', 'retentionDays': 30},
        <String, Object?>{'dataClass': 'alumni_records', 'retentionDays': 90},
      ];
      overview['purges'] = <Object?>[
        <String, Object?>{
          'id': 'purge-1',
          'dataClass': 'certificates',
          'reason': 'Retention due',
          'status': 'scheduled',
          'scheduledFor': '2026-12-30T00:00:00Z',
          'exportOffered': true,
        },
        <String, Object?>{
          'id': 'purge-2',
          'dataClass': 'graduation_previews',
          'reason': 'Preview cleanup',
          'status': 'approved',
          'scheduledFor': '2026-12-31T00:00:00Z',
          'exportOffered': true,
        },
        <String, Object?>{
          'id': 'purge-3',
          'dataClass': 'alumni_records',
          'reason': 'Old invites',
          'status': 'executed',
          'scheduledFor': '2026-12-20T00:00:00Z',
          'exportOffered': true,
          'proofHash': 'abc123',
        },
      ];
      await _pump(tester, LifecycleRepository(source: _FakeSource(overview)), urdu: true);

      expect(find.textContaining('عملہ · محفوظ شدہ'), findsOneWidget);
      expect(find.textContaining('صرف تصدیق→محفوظ شدہ'), findsOneWidget);
      expect(find.textContaining('\u2066prefect\u2069 · \u2066suspended\u2069'), findsOneWidget);
      expect(find.textContaining('· مکمل ·'), findsOneWidget);
      expect(find.textContaining('· واپس شدہ ·'), findsOneWidget);
      expect(find.textContaining('کردار · منسوخ'), findsOneWidget);
      expect(find.textContaining('گریجویشن · درست'), findsOneWidget);
      expect(find.textContaining('تصدیق نامہ · درست'), findsOneWidget);
      expect(find.textContaining('فیس کلیئرنس · درست'), findsOneWidget);
      expect(find.textContaining('منتقلی سند · درست'), findsOneWidget);
      expect(find.textContaining('· منسوخ'), findsWidgets);
      expect(find.textContaining('گریجویشن پیش منظر'), findsWidgets);
      expect(find.textContaining('ایلومنی ریکارڈز'), findsWidgets);
      expect(find.textContaining('گریجویشن پیش منظر · منظور شدہ'), findsOneWidget);
      expect(find.textContaining('ایلومنی ریکارڈز · مکمل شدہ'), findsOneWidget);
    },
  );

  testWidgets('revokes a certificate and replays from the offline outbox', (tester) async {
    final source = _FakeSource(_baseOverview());
    final store = MemoryLifecycleOutboxStore();
    final repo = LifecycleRepository(source: source, outbox: store);
    await _pump(tester, repo);
    await tester.enterText(find.byKey(const Key('lifecycle-c-revoke-reason')), 'Issued in error');
    source.offline = true;
    await tester.tap(find.byKey(const Key('lifecycle-cert-revoke-CERT-000001')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 1);
    expect(find.byKey(const Key('lifecycle-queued')), findsOneWidget);

    source.offline = false;
    await tester.tap(find.byKey(const Key('lifecycle-flush')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 0);
    final call = source.accepted.single;
    expect(call.kind, 'certificate_revoke');
    expect(call.payload['serial'], 'CERT-000001');
    expect(call.payload['reason'], 'Issued in error');
  });

  testWidgets('shows the localized certificate register gap warning in Urdu', (tester) async {
    final overview = _baseOverview();
    overview['certificateSerialGaps'] = <Object?>['CERT-000004'];
    overview['certificateDuplicateSerials'] = <Object?>['CERT-000001', 'CERT-000001'];
    await _pump(tester, LifecycleRepository(source: _FakeSource(overview)), urdu: true);
    expect(find.textContaining('غائب سیریل: \u2066CERT-000004\u2069'), findsOneWidget);
    expect(find.textContaining('دہرے سیریل: \u2066CERT-000001, CERT-000001\u2069'), findsOneWidget);
  });

  testWidgets(
    'shows a localized Urdu error instead of the English source message',
    (tester) async {
      final source = _FakeSource(_baseOverview())
        ..failKind = 'person_transition';
      await _pump(tester, LifecycleRepository(source: source), urdu: true);
      await tester.enterText(
        find.byKey(const Key('lifecycle-t-person')),
        'person-1',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-t-state')),
        'archived',
      );
      await tester.enterText(
        find.byKey(const Key('lifecycle-t-reason')),
        'Retired',
      );
      await tester.tap(find.byKey(const Key('lifecycle-t-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lifecycle-action-error')), findsOneWidget);
      expect(find.textContaining('not legal'), findsNothing);
      expect(
        find.text(
          'سرور نے تبدیلی روک دی کیونکہ کوئی اصول پورا نہیں ہوا۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔',
        ),
        findsOneWidget,
      );
    },
  );

  test(
    'repository conflict drops only the failing offline entry and throws',
    () async {
      final source = _FakeSource(_baseOverview(empty: true));
      final store = MemoryLifecycleOutboxStore();
      final repo = LifecycleRepository(source: source, outbox: store);
      source.offline = true;
      final queued = await repo.registerPerson(
        operationId: 'op-1',
        kind: 'student',
        reference: 'STU-1',
        cohort: '2027',
      );
      expect(queued.queued, isTrue);
      expect(repo.queuedCount, 1);
      source.offline = false;
      source
        ..failKind = 'person_register'
        ..failCode = 'duplicate_reference'
        ..failMessage = 'That reference already exists.';
      await expectLater(
        repo.flushQueued(),
        throwsA(isA<LifecycleRepositoryException>()),
      );
      expect(repo.queuedCount, 0);
    },
  );

  test(
    'repository loads cached snapshot offline and does not lose it',
    () async {
      final source = _FakeSource(_baseOverview());
      final repo = LifecycleRepository(source: source);
      expect(repo.servedFromCache, isFalse);
      await repo.loadOverview();
      source.offline = true;
      final cached = await repo.loadOverview();
      expect(repo.servedFromCache, isTrue);
      expect(cached.people.single.reference, 'STU-1001');
    },
  );
}
