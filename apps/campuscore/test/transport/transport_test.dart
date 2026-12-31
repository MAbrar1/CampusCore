import 'package:campuscore_app/features/transport/transport_models.dart';
import 'package:campuscore_app/features/transport/transport_repository.dart';
import 'package:campuscore_app/features/transport/transport_screen.dart';
import 'package:campuscore_app/platform/notification_delivery.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTransportSource implements TransportDataSource {
  bool offline = false;
  Object? failWith;
  TransportOverview overview = const TransportOverview(
    routes: <TransportRoute>[
      TransportRoute(
        id: 'r-1',
        name: 'North Route',
        capacity: 20,
        costPaisa: 1250000,
        feePerStopPaisa: 150000,
        windowStart: '07:00',
        windowEnd: '09:00',
        stops: <TransportStop>[
          TransportStop(
            id: 'st-1',
            routeId: 'r-1',
            name: 'Main Gate',
            sequence: 1,
            feePaisa: 150000,
            students: <TransportStopStudent>[TransportStopStudent(studentId: 's-1', guardianId: 'g-1')],
          ),
        ],
        suggestedOrder: <String>['st-1'],
        estimatedSavingMeters: 300,
      ),
    ],
    trips: <TransportTrip>[
      TransportTrip(id: 'trip-1', routeId: 'r-1', direction: 'pickup', studentIds: <String>['s-1']),
    ],
    scans: <TransportBoardingScan>[
      TransportBoardingScan(id: 'scan-1', tripId: 'trip-1', studentId: 's-1', guardianId: 'g-1', kind: 'board'),
    ],
    notifications: <TransportNotification>[
      TransportNotification(id: 'n-1', kind: 'boarding', recipientId: 'g-1', studentId: 's-1', message: 'Your child boarded the bus.'),
    ],
    alerts: <TransportAlert>[
      TransportAlert(id: 'a-1', kind: 'geofence', tripId: 'trip-1', routeId: 'r-1', message: 'Vehicle left the route area.'),
    ],
    feeChanges: <TransportFeeChange>[
      TransportFeeChange(id: 'f-1', routeId: 'r-1', stopId: 'st-1', studentId: 's-1', amountPaisa: 150000, effectivePeriod: '2027-04'),
    ],
  );

  final List<String> vehicleOps = <String>[];
  final List<String> stopOps = <String>[];
  final List<String> tripOps = <String>[];
  final List<String> scanOps = <String>[];
  int locationCalls = 0;
  int loadCalls = 0;
  List<TransportAlert> missingAlerts = const <TransportAlert>[];
  TransportLiveLocation live = const TransportLiveLocation(
    visible: true,
    stale: false,
    samplingSeconds: 15,
    latitudeMicros: 24860100,
    longitudeMicros: 67010100,
    message: 'Live',
  );

  Future<T> _guard<T>(T Function() result) async {
    if (offline) {
      throw const TransportRepositoryException('offline', 'This device cannot reach the server.');
    }
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<TransportOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<TransportVehicle> addVehicle(VehicleDraft draft) => _guard(() {
        vehicleOps.add(draft.operationId);
        return TransportVehicle(id: 'v-1', registration: draft.registration, capacity: draft.capacity, costPaisa: draft.costPaisa);
      });

  @override
  Future<TransportDriver> addDriver(DriverDraft draft) async {
    return _guard(() => TransportDriver(id: 'd-1', name: draft.name));
  }

  @override
  Future<TransportRoute> createRoute(RouteDraft draft) async {
    return _guard(() => TransportRoute(id: 'r-1', name: draft.name, capacity: draft.capacity, costPaisa: draft.costPaisa));
  }

  @override
  Future<TransportStop> addStop(String routeId, StopDraft draft) => _guard(() {
        stopOps.add(draft.operationId);
        return TransportStop(id: 'st-new', routeId: routeId, name: draft.name, sequence: draft.sequence, feePaisa: draft.feePaisa);
      });

  @override
  Future<TransportTrip> createTrip(TripDraft draft) => _guard(() {
        tripOps.add(draft.operationId);
        return TransportTrip(id: 'trip-new', routeId: draft.routeId, direction: draft.direction);
      });

  @override
  Future<TransportBoardingScan> recordScan(ScanDraft draft) => _guard(() {
        scanOps.add(draft.operationId);
        return TransportBoardingScan(
          id: 'scan-${scanOps.length}',
          tripId: draft.tripId,
          studentId: draft.studentId,
          guardianId: draft.guardianId,
          kind: draft.kind,
          scannedAt: draft.scannedAt,
        );
      });

  @override
  Future<TransportLiveLocation> recordLocation(String tripId, LocationDraft draft) => _guard(() {
        locationCalls++;
        return live;
      });

  @override
  Future<TransportLiveLocation> liveLocation(String tripId) => _guard(() => live);

  @override
  Future<List<TransportAlert>> missingScans(String tripId) async => _guard(() => missingAlerts);
}

Future<void> _pump(
  WidgetTester tester,
  TransportRepository repository, {
  bool canWrite = true,
  bool canTrack = true,
  bool canScan = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: TransportScreen(
        repository: repository,
        canWrite: canWrite,
        canTrack: canTrack,
        canScan: canScan,
        forceUrdu: urdu,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _enterAndTap(WidgetTester tester, String fieldKey, String text, String buttonKey) async {
  final field = find.byKey(Key(fieldKey));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  final button = find.byKey(Key(buttonKey));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  group('transport repository outbox', () {
    test('route, stop and scan changes queue offline and replay with the same operation id', () async {
      final source = FakeTransportSource()..offline = true;
      final repository = TransportRepository(source: source);

      await expectLater(
        repository.addVehicle(const VehicleDraft(operationId: 'veh-1', registration: 'ABC-1', capacity: 20)),
        throwsA(isA<TransportRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      await expectLater(
        repository.addStop('r-1', const StopDraft(operationId: 'stop-1', name: 'Gate', sequence: 1)),
        throwsA(isA<TransportRepositoryException>()),
      );
      const scan = ScanDraft(operationId: 'scan-op-1', tripId: 'trip-1', studentId: 's-1', kind: 'board', scannedAt: '2027-03-10T08:00:00Z');
      await expectLater(repository.recordScan(scan), throwsA(isA<TransportRepositoryException>()));
      // Repeating the same scan while offline keeps one queued item.
      await expectLater(repository.recordScan(scan), throwsA(isA<TransportRepositoryException>()));
      await expectLater(
        repository.recordLocation('trip-1', const LocationDraft(latitudeMicros: 1, longitudeMicros: 2, batteryPercent: 80)),
        throwsA(isA<TransportRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(repository.pending().pendingCount, 3);
      expect(source.vehicleOps, isEmpty);
      expect(source.scanOps, isEmpty);

      source.offline = false;
      final result = await repository.flush();
      expect(result.sent, 3);
      expect(result.pending, 0);
      expect(result.lastError, isNull);
      expect(source.vehicleOps, <String>['veh-1']);
      expect(source.stopOps, <String>['stop-1']);
      expect(source.scanOps, <String>['scan-op-1']);
      expect(repository.pending().pendingCount, 0);
    });

    test('a different payload with the same operation id is refused before sending', () async {
      final source = FakeTransportSource()..offline = true;
      final repository = TransportRepository(source: source);
      await expectLater(
        repository.addStop('r-1', const StopDraft(operationId: 'stop-1', name: 'Gate', sequence: 1)),
        throwsA(isA<TransportRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repository.addStop('r-1', const StopDraft(operationId: 'stop-1', name: 'Other Gate', sequence: 2)),
        throwsA(isA<TransportRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.stopOps, isEmpty);
      expect(repository.pending().pendingCount, 1);
    });

    test('a transient server error during flush keeps the item queued for retry', () async {
      final source = FakeTransportSource()..offline = true;
      final repository = TransportRepository(source: source);
      await expectLater(
        repository.addStop('r-1', const StopDraft(operationId: 'stop-1', name: 'Gate', sequence: 1)),
        throwsA(isA<TransportRepositoryException>()),
      );
      source.offline = false;
      source.failWith = const TransportRepositoryException('internal_error', 'The request could not be completed.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 1);
      expect(result.lastErrorCode, 'internal_error');
      source.failWith = null;
      final retry = await repository.flush();
      expect(retry.sent, 1);
      expect(retry.pending, 0);
      expect(source.stopOps, <String>['stop-1']);
    });

    test('a rule conflict during flush reports conflict and does not keep the rejected item', () async {
      final source = FakeTransportSource()..offline = true;
      final repository = TransportRepository(source: source);
      await expectLater(
        repository.addStop('r-1', const StopDraft(operationId: 'stop-1', name: 'Gate', sequence: 1)),
        throwsA(isA<TransportRepositoryException>()),
      );
      source.offline = false;
      source.failWith = const TransportRepositoryException('duplicate_stop', 'A stop with this name already exists.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, isTrue);
      expect(result.lastError, contains('already exists'));
    });
  });

  group('transport screen', () {
    testWidgets('shows the overview and queues a stop offline, then syncs it', (tester) async {
      final source = FakeTransportSource();
      final repository = TransportRepository(source: source);
      await _pump(tester, repository);

      expect(find.byKey(const Key('transport-title')), findsOneWidget);
      expect(find.textContaining('North Route'), findsOneWidget);
      expect(find.textContaining('Main Gate'), findsOneWidget);
      expect(find.textContaining('Main Gate · 150000'), findsNothing);
      expect(find.textContaining('Your child boarded the bus.'), findsOneWidget);
      expect(find.byKey(const Key('transport-pending-banner')), findsNothing);

      source.offline = true;
      await _enterAndTap(tester, 'transport-stop-route', 'r-1', 'transport-stop-save');
      expect(find.byKey(const Key('transport-pending-banner')), findsOneWidget);
      expect(find.byKey(const Key('transport-action-error')), findsOneWidget);
      expect(repository.pending().pendingCount, 1);

      source.offline = false;
      final sync = find.byKey(const Key('transport-sync'));
      await tester.ensureVisible(sync);
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('transport-pending-banner')), findsNothing);
      expect(find.byKey(const Key('transport-notice')), findsOneWidget);
      expect(source.stopOps, hasLength(1));
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('offline boarding scan queues and replays after reconnect', (tester) async {
      final source = FakeTransportSource();
      final repository = TransportRepository(source: source);
      await _pump(tester, repository);
      source.offline = true;
      final trip = find.byKey(const Key('transport-scan-trip'));
      await tester.ensureVisible(trip);
      await tester.enterText(trip, 'trip-1');
      final student = find.byKey(const Key('transport-scan-student'));
      await tester.ensureVisible(student);
      await tester.enterText(student, 's-1');
      final submit = find.byKey(const Key('transport-scan-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('transport-pending-banner')), findsOneWidget);
      expect(repository.pending().pendingCount, 1);

      source.offline = false;
      final sync = find.byKey(const Key('transport-sync'));
      await tester.ensureVisible(sync);
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(source.scanOps, hasLength(1));
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('a rule conflict shows the conflict and error banners and hides write forms from a read-only role', (tester) async {
      final source = FakeTransportSource();
      final repository = TransportRepository(source: source);
      await _pump(tester, repository);
      source.failWith = const TransportRepositoryException('duplicate_stop', 'A stop with this name already exists.');
      await _enterAndTap(tester, 'transport-stop-name', 'Main Gate', 'transport-stop-save');
      expect(find.byKey(const Key('transport-conflict')), findsOneWidget);
      expect(find.byKey(const Key('transport-action-error')), findsOneWidget);
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(repository.pending().pendingCount, 0);

      await _pump(tester, TransportRepository(source: FakeTransportSource()), canWrite: false, canTrack: false, canScan: false);
      expect(find.byKey(const Key('transport-read-only')), findsOneWidget);
      expect(find.byKey(const Key('transport-vehicle-save')), findsNothing);
      expect(find.byKey(const Key('transport-scan-submit')), findsNothing);
      expect(find.byKey(const Key('transport-location-send')), findsNothing);
      expect(find.byKey(const Key('transport-live-fetch')), findsOneWidget);
    });

    testWidgets('live location is online-only and does not enter the offline queue', (tester) async {
      final source = FakeTransportSource();
      final repository = TransportRepository(source: source);
      await _pump(tester, repository);
      source.offline = true;
      await _enterAndTap(tester, 'transport-location-trip', 'trip-1', 'transport-location-send');
      expect(find.byKey(const Key('transport-action-error')), findsOneWidget);
      expect(find.byKey(const Key('transport-pending-banner')), findsNothing);
      expect(repository.pending().pendingCount, 0);

      source.offline = false;
      source.live = const TransportLiveLocation(visible: false, stale: false, samplingSeconds: 15, message: 'Hidden outside the privacy window.');
      await tester.ensureVisible(find.byKey(const Key('transport-live-trip')));
      await tester.enterText(find.byKey(const Key('transport-live-trip')), 'trip-1');
      final fetch = find.byKey(const Key('transport-live-fetch'));
      await tester.ensureVisible(fetch);
      await tester.tap(fetch);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('transport-live-result')), findsOneWidget);
      expect(find.textContaining('Hidden outside the privacy window.'), findsOneWidget);
    });

    testWidgets('missing-scan alert is held in quiet hours and delivered after them', (tester) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final source = FakeTransportSource()
        ..missingAlerts = const <TransportAlert>[
          TransportAlert(
            id: 'a-missing',
            kind: 'missing_scan',
            tripId: 'trip-1',
            routeId: 'r-1',
            message: 'No scan for this student.',
          ),
        ];
      final repository = TransportRepository(source: source);
      final prefs = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      await prefs.load();
      addTearDown(prefs.dispose);
      await prefs.setQuietHoursEnabled(true);
      await prefs.setQuietHours(startMinutes: 22 * 60, endMinutes: 6 * 60);
      var now = DateTime(2026, 12, 31, 23, 0);
      final delivery = NotificationDeliveryService(
        preferences: prefs,
        clock: () => now,
      );
      addTearDown(delivery.dispose);
      await tester.pumpWidget(MaterialApp(
        home: NotificationDeliveryScope(
          service: delivery,
          child: NotificationDeliveryHost(
            service: delivery,
            child: Scaffold(body: TransportScreen(repository: repository)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final trip = find.byKey(const Key('transport-missing-trip'));
      await tester.ensureVisible(trip);
      await tester.enterText(trip, 'trip-1');
      final run = find.byKey(const Key('transport-missing-run'));
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 missing-scan alert'), findsOneWidget);
      expect(delivery.delivered, isEmpty);

      now = DateTime(2026, 12, 31, 12, 0);
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pumpAndSettle();
      expect(delivery.delivered, hasLength(1));
      expect(delivery.latest!.category, NotificationCategory.attendance);
      expect(delivery.latest!.title, 'Missing transport scans');
    });

    testWidgets('Urdu uses right-to-left layout and Urdu labels', (tester) async {
      final repository = TransportRepository(source: FakeTransportSource());
      await _pump(tester, repository, urdu: true);
      expect(find.text('ٹرانسپورٹ راؤٹس، ٹریکنگ اور بورڈنگ'), findsOneWidget);
      final directionality = tester.widget<Directionality>(
        find.ancestor(of: find.byKey(const Key('transport-title')), matching: find.byType(Directionality)).first,
      );
      expect(directionality.textDirection, TextDirection.rtl);
    });
  });
}
