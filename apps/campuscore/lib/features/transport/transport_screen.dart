import 'package:material_ui/material_ui.dart';

import '../../platform/notification_delivery.dart';
import '../../platform/notification_preferences.dart';

import 'transport_models.dart';
import 'transport_repository.dart';

/// Transport routes, live tracking and boarding scans screen (FAM-10: L-01 to L-03).
///
/// Route, stop, trip and boarding scan changes queue offline under a stable
/// operation id; live GPS pings are online-only. It handles loading, empty,
/// error/retry, offline pending, conflict, read-only and Urdu/RTL states.
class TransportScreen extends StatefulWidget {
  const TransportScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.canTrack = true,
    this.canScan = true,
    this.forceUrdu,
  });

  final TransportRepository repository;
  final bool canWrite;
  final bool canTrack;
  final bool canScan;
  final bool? forceUrdu;

  @override
  State<TransportScreen> createState() => _TransportScreenState();
}

class _TransportScreenState extends State<TransportScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  bool _contracted = false;
  bool _homePinConsent = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  TransportOverview _overview = const TransportOverview();
  TransportLiveLocation? _live;
  List<TransportAlert> _missingResult = const <TransportAlert>[];

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'vehicleReg', 'vehicleCapacity', 'vehicleCost',
    'driverName',
    'routeName', 'routeCapacity', 'routeCost', 'routeVehicle', 'routeDriver', 'routeFee',
    'routeRadius', 'routeWindowStart', 'routeWindowEnd', 'routeGeofenceLat', 'routeGeofenceLng',
    'stopRoute', 'stopName', 'stopSequence', 'stopFee', 'stopStudent', 'stopGuardian',
    'tripRoute', 'tripDirection', 'tripStudents',
    'pingTrip', 'pingLat', 'pingLng', 'pingBattery',
    'liveTrip',
    'scanTrip', 'scanStudent', 'scanGuardian', 'scanKind',
    'missingTrip',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'routeRadius': '150', 'stopSequence': '1', 'tripDirection': 'pickup', 'scanKind': 'board',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on TransportRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Transport records did not load. Check the connection and try again.', 'ٹرانسپورٹ کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    TransportFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) {
      _ops.clear();
      await _load(silent: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued transport changes synced.', 'قطار میں موجود ٹرانسپورٹ تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final transportError = error is TransportRepositoryException ? error : null;
    setState(() {
      if (transportError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = transportError?.message ?? _t(context, 'The transport action failed. Try again.', 'ٹرانسپورٹ کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = transportError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  int _number(String name, {int fallback = 0, bool allowNegative = false}) {
    final raw = _ctl(name).text.trim().replaceAll(',', '');
    if (raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || (!allowNegative && value < 0)) {
      throw const TransportRepositoryException('invalid_request', 'Enter whole numbers for counts, paisa and coordinates.');
    }
    return value;
  }

  List<String> _csv(String name) => <String>[
        for (final part in _ctl(name).text.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ];

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  String _money(int paisa) => 'PKR ${(paisa ~/ 100)}.${(paisa % 100).toString().padLeft(2, '0')}';

  Widget _routesSection(BuildContext context) {
    return _section(_t(context, 'Routes, stops, vehicles and drivers', 'راؤٹس، اسٹاپس، گاڑیاں اور ڈرائیورز'), <Widget>[
      if (_overview.routes.isEmpty) Text(_t(context, 'No transport routes yet.', 'ابھی کوئی ٹرانسپورٹ راؤٹ نہیں۔')),
      for (final route in _overview.routes)
        SizedBox(
          width: double.infinity,
          child: Card(
            key: Key('transport-route-card-${route.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${route.name} · ${route.capacity} ${_t(context, 'seats', 'نشستیں')} · ${_money(route.costPaisa)}'),
                  if (route.vehicleId.isNotEmpty || route.driverId.isNotEmpty)
                    Text('${_t(context, 'Vehicle', 'گاڑی')}: ${route.vehicleId.isEmpty ? '—' : route.vehicleId} · ${_t(context, 'Driver', 'ڈرائیور')}: ${route.driverId.isEmpty ? '—' : route.driverId}'),
                  if (route.windowStart.isNotEmpty && route.windowEnd.isNotEmpty)
                    Text('${_t(context, 'Privacy window', 'پرائیویسی ونڈو')}: ${route.windowStart}–${route.windowEnd}'),
                  if (route.suggestedOrder.isNotEmpty && route.estimatedSavingMeters > 0)
                    Text('${_t(context, 'Route optimiser suggests a shorter order, saving about', 'راؤٹ آپٹیمائزر مختصر ترتیب تجویز کرتا ہے، تخمینی بچت')} ${route.estimatedSavingMeters} m'),
                  if (route.stops.isEmpty)
                    Text(_t(context, 'No stops yet.', 'ابھی کوئی اسٹاپ نہیں۔'))
                  else
                    for (final stop in route.stops)
                      Text('${stop.sequence}. ${stop.name} · ${_money(stop.feePaisa)} · ${stop.students.length} ${_t(context, 'student(s)', 'طلبہ')}'),
                ],
              ),
            ),
          ),
        ),
      const Divider(),
      if (_overview.vehicles.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
          for (final vehicle in _overview.vehicles)
            Chip(label: Text('${vehicle.registration} · ${vehicle.capacity}${vehicle.contracted ? ' · ${_t(context, 'contracted', 'معاہدہ')}' : ''}')),
        ]),
      if (_overview.drivers.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
          for (final driver in _overview.drivers) Chip(label: Text(driver.name)),
        ]),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add vehicle', 'گاڑی شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-vehicle-reg', 'vehicleReg', _t(context, 'Registration', 'رجسٹریشن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-vehicle-cap', 'vehicleCapacity', _t(context, 'Capacity', 'گنجائش'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-vehicle-cost', 'vehicleCost', _t(context, 'Cost (paisa)', 'لاگت (پیسے)'))),
        ]),
        CheckboxListTile(
          key: const Key('transport-vehicle-contracted'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _contracted,
          onChanged: (value) => setState(() => _contracted = value ?? false),
          title: Text(_t(context, 'Contracted van', 'معاہدے کی وین')),
        ),
        FilledButton(
          key: const Key('transport-vehicle-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('transport-vehicle');
                      await widget.repository.addVehicle(VehicleDraft(
                        operationId: op,
                        registration: _ctl('vehicleReg').text.trim(),
                        capacity: _number('vehicleCapacity'),
                        contracted: _contracted,
                        costPaisa: _number('vehicleCost'),
                      ));
                      _ops.remove('transport-vehicle');
                    },
                    'Vehicle saved.',
                    'گاڑی محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save vehicle', 'گاڑی محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add driver', 'ڈرائیور شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        _field('transport-driver-name', 'driverName', _t(context, 'Driver name', 'ڈرائیور کا نام')),
        FilledButton(
          key: const Key('transport-driver-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('transport-driver');
                      await widget.repository.addDriver(DriverDraft(operationId: op, name: _ctl('driverName').text.trim()));
                      _ops.remove('transport-driver');
                    },
                    'Driver saved.',
                    'ڈرائیور محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save driver', 'ڈرائیور محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add route', 'راؤٹ شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-route-name', 'routeName', _t(context, 'Route name', 'راؤٹ کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-cap', 'routeCapacity', _t(context, 'Capacity', 'گنجائش'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-cost', 'routeCost', _t(context, 'Cost (paisa)', 'لاگت (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-route-vehicle', 'routeVehicle', _t(context, 'Vehicle id', 'گاڑی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-driver', 'routeDriver', _t(context, 'Driver id', 'ڈرائیور آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-fee', 'routeFee', _t(context, 'Fee per stop (paisa)', 'فی اسٹاپ فیس (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-route-window-start', 'routeWindowStart', _t(context, 'Window start (HH:MM)', 'ونڈو آغاز (HH:MM)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-window-end', 'routeWindowEnd', _t(context, 'Window end (HH:MM)', 'ونڈو اختتام (HH:MM)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-radius', 'routeRadius', _t(context, 'Geofence radius (m)', 'جیوفینس رداس (میٹر)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-route-lat', 'routeGeofenceLat', _t(context, 'Geofence latitude (micros)', 'جیوفینس عرض البلد'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-route-lng', 'routeGeofenceLng', _t(context, 'Geofence longitude (micros)', 'جیوفینس طول البلد'))),
        ]),
        FilledButton(
          key: const Key('transport-route-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('transport-route');
                      await widget.repository.createRoute(RouteDraft(
                        operationId: op,
                        name: _ctl('routeName').text.trim(),
                        capacity: _number('routeCapacity'),
                        costPaisa: _number('routeCost'),
                        vehicleId: _ctl('routeVehicle').text.trim(),
                        driverId: _ctl('routeDriver').text.trim(),
                        feePerStopPaisa: _number('routeFee'),
                        geofenceRadiusMeters: _number('routeRadius', fallback: 150),
                        windowStart: _ctl('routeWindowStart').text.trim(),
                        windowEnd: _ctl('routeWindowEnd').text.trim(),
                        geofenceLatMicros: _number('routeGeofenceLat', allowNegative: true),
                        geofenceLngMicros: _number('routeGeofenceLng', allowNegative: true),
                      ));
                      _ops.remove('transport-route');
                    },
                    'Route saved.',
                    'راؤٹ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save route', 'راؤٹ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add stop', 'اسٹاپ شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-stop-route', 'stopRoute', _t(context, 'Route id', 'راؤٹ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-stop-name', 'stopName', _t(context, 'Stop name', 'اسٹاپ کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-stop-seq', 'stopSequence', _t(context, 'Sequence', 'ترتیب'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-stop-fee', 'stopFee', _t(context, 'Fee (paisa)', 'فیس (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-stop-student', 'stopStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-stop-guardian', 'stopGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
        ]),
        CheckboxListTile(
          key: const Key('transport-stop-home-pin'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _homePinConsent,
          onChanged: (value) => setState(() => _homePinConsent = value ?? false),
          title: Text(_t(context, 'Guardian consented to a home pin for planning', 'سرپرست نے منصوبہ بندی کے لیے ہوم پن کی اجازت دی')),
        ),
        FilledButton(
          key: const Key('transport-stop-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final routeId = _ctl('stopRoute').text.trim();
                      final op = _opId('transport-stop-$routeId');
                      final studentId = _ctl('stopStudent').text.trim();
                      final guardianId = _ctl('stopGuardian').text.trim();
                      await widget.repository.addStop(
                        routeId,
                        StopDraft(
                          operationId: op,
                          name: _ctl('stopName').text.trim(),
                          sequence: _number('stopSequence'),
                          feePaisa: _number('stopFee'),
                          students: <TransportStopStudent>[
                            if (studentId.isNotEmpty || guardianId.isNotEmpty)
                              TransportStopStudent(
                                studentId: studentId,
                                guardianId: guardianId,
                                homePinConsent: _homePinConsent,
                              ),
                          ],
                        ),
                      );
                      _ops.remove('transport-stop-$routeId');
                    },
                    'Stop saved. Guardians were notified and fee changes start next period.',
                    'اسٹاپ محفوظ ہو گیا۔ سرپرستوں کو اطلاع دے دی گئی اور فیس کی تبدیلی اگلی مدت سے لاگو ہوگی۔',
                  ),
          child: Text(_t(context, 'Save stop', 'اسٹاپ محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _trackingSection(BuildContext context) {
    return _section(_t(context, 'Trips, live tracking and privacy window', 'ٹرپس، لائیو ٹریکنگ اور پرائیویسی ونڈو'), <Widget>[
      if (_overview.trips.isEmpty) Text(_t(context, 'No trips yet.', 'ابھی کوئی ٹرپ نہیں۔')),
      for (final trip in _overview.trips)
        Text(
          '${trip.id} · ${trip.direction} · ${trip.studentIds.length} ${_t(context, 'student(s)', 'طلبہ')} · ${trip.status}',
          key: Key('transport-trip-${trip.id}'),
        ),
      if (widget.canTrack) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Open trip', 'ٹرپ کھولیں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-trip-route', 'tripRoute', _t(context, 'Route id', 'راؤٹ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-trip-direction', 'tripDirection', _t(context, 'Direction: pickup or dropoff', 'سمت: pickup یا dropoff'))),
        ]),
        _field('transport-trip-students', 'tripStudents', _t(context, 'Students on board (comma separated ids)', 'سوار طلبہ (کاما سے الگ آئی ڈیز)')),
        FilledButton(
          key: const Key('transport-trip-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('transport-trip');
                      await widget.repository.createTrip(TripDraft(
                        operationId: op,
                        routeId: _ctl('tripRoute').text.trim(),
                        direction: _ctl('tripDirection').text.trim(),
                        studentIds: _csv('tripStudents'),
                      ));
                      _ops.remove('transport-trip');
                    },
                    'Trip opened.',
                    'ٹرپ کھل گیا۔',
                  ),
          child: Text(_t(context, 'Save trip', 'ٹرپ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Send driver-phone location (online only)', 'ڈرائیور فون کا مقام بھیجیں (صرف آن لائن)'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-location-trip', 'pingTrip', _t(context, 'Trip id', 'ٹرپ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-location-battery', 'pingBattery', _t(context, 'Battery %', 'بیٹری %'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-location-lat', 'pingLat', _t(context, 'Latitude micros', 'عرض البلد مائیکرو'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-location-lng', 'pingLng', _t(context, 'Longitude micros', 'طول البلد مائیکرو'))),
        ]),
        FilledButton(
          key: const Key('transport-location-send'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      _live = await widget.repository.recordLocation(
                        _ctl('pingTrip').text.trim(),
                        LocationDraft(
                          latitudeMicros: _number('pingLat', allowNegative: true),
                          longitudeMicros: _number('pingLng', allowNegative: true),
                          batteryPercent: _number('pingBattery'),
                        ),
                      );
                    },
                    'Location recorded with battery-aware sampling.',
                    'مقام بیٹری کے مطابق وقفے سے محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Send location', 'مقام بھیجیں')),
        ),
      ],
      const Divider(),
      Text(_t(context, 'Parent live view', 'والدین کا لائیو منظر'), style: Theme.of(context).textTheme.titleSmall),
      Row(children: <Widget>[
        Expanded(child: _field('transport-live-trip', 'liveTrip', _t(context, 'Trip id', 'ٹرپ آئی ڈی'))),
        const SizedBox(width: 8),
        OutlinedButton(
          key: const Key('transport-live-fetch'),
          onPressed: _busy
              ? null
              : () async {
                  setState(() {
                    _busy = true;
                    _actionError = null;
                    _conflict = false;
                    _notice = null;
                  });
                  try {
                    final live = await widget.repository.liveLocation(_ctl('liveTrip').text.trim());
                    if (!mounted) return;
                    setState(() {
                      _busy = false;
                      _live = live;
                    });
                  } catch (error) {
                    if (!mounted) return;
                    setState(() => _busy = false);
                    _setError(error);
                  }
                },
          child: Text(_t(context, 'View live location', 'لائیو مقام دیکھیں')),
        ),
      ]),
      if (_live != null)
        Container(
          key: const Key('transport-live-result'),
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)),
          child: Text(
            !_live!.visible
                ? (_urdu(context)
                    ? _t(context, 'Hidden outside the privacy window.', 'پرائیویسی ونڈو سے باہر چھپا ہوا ہے۔')
                    : (_live!.message.isEmpty ? 'Hidden outside the privacy window.' : _live!.message))
                : '${_t(context, 'Visible', 'نظر آتا ہے')} · ${_live!.stale ? _t(context, 'stale', 'پرانا') : _t(context, 'fresh', 'تازہ')} · ${_live!.samplingSeconds}s'
                    '${_live!.latitudeMicros == 0 && _live!.longitudeMicros == 0 ? '' : ' · ${_live!.latitudeMicros},${_live!.longitudeMicros}'}'
                    '${_live!.message.isEmpty ? '' : ' · ${_live!.message}'}',
            key: const Key('transport-live-text'),
          ),
        ),
      if (_overview.alerts.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        for (final alert in _overview.alerts)
          Text('${alert.kind}: ${alert.message}${alert.studentId.isEmpty ? '' : ' (${alert.studentId})'}'),
      ],
    ]);
  }

  Widget _boardingSection(BuildContext context) {
    return _section(_t(context, 'Boarding scans and parent notifications', 'بورڈنگ اسکینز اور والدین کو اطلاع'), <Widget>[
      if (_overview.scans.isEmpty) Text(_t(context, 'No boarding scans yet.', 'ابھی کوئی بورڈنگ اسکین نہیں۔')),
      for (final scan in _overview.scans)
        Text('${scan.studentId} · ${scan.kind} · ${scan.tripId}'),
      if (_overview.notifications.isNotEmpty) ...<Widget>[
        const SizedBox(height: 6),
        Text(_t(context, 'Parent notifications', 'والدین کو اطلاعات'), style: Theme.of(context).textTheme.titleSmall),
        for (final note in _overview.notifications) Text('${note.recipientId}: ${note.message}'),
      ],
      if (_overview.feeChanges.isNotEmpty) ...<Widget>[
        const SizedBox(height: 6),
        for (final change in _overview.feeChanges)
          Text('${change.studentId} · ${_money(change.amountPaisa)} · ${_t(context, 'from', 'سے')} ${change.effectivePeriod}'),
      ],
      if (widget.canScan) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record boarding or drop-off scan', 'بورڈنگ یا ڈراپ اسکین درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-scan-trip', 'scanTrip', _t(context, 'Trip id', 'ٹرپ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-scan-student', 'scanStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('transport-scan-guardian', 'scanGuardian', _t(context, 'Guardian id (optional)', 'سرپرست آئی ڈی (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('transport-scan-kind', 'scanKind', _t(context, 'Kind: board or drop', 'قسم: board یا drop'))),
        ]),
        FilledButton(
          key: const Key('transport-scan-submit'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('transport-scan');
                      await widget.repository.recordScan(ScanDraft(
                        operationId: op,
                        tripId: _ctl('scanTrip').text.trim(),
                        studentId: _ctl('scanStudent').text.trim(),
                        guardianId: _ctl('scanGuardian').text.trim(),
                        kind: _ctl('scanKind').text.trim(),
                        scannedAt: DateTime.now().toUtc().toIso8601String(),
                      ));
                      _ops.remove('transport-scan');
                    },
                    'Boarding scan recorded.',
                    'بورڈنگ اسکین درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save scan', 'اسکین محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Missing-scan check', 'گمشدہ اسکین کی جانچ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('transport-missing-trip', 'missingTrip', _t(context, 'Trip id', 'ٹرپ آئی ڈی'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('transport-missing-run'),
            onPressed: _busy
                ? null
                : () async {
                    final delivery = NotificationDeliveryScope.maybeOf(context);
                    setState(() {
                      _busy = true;
                      _actionError = null;
                      _conflict = false;
                      _notice = null;
                    });
                    try {
                      final alerts = await widget.repository.missingScans(_ctl('missingTrip').text.trim());
                      if (!mounted) return;
                      setState(() {
                        _busy = false;
                        _missingResult = alerts;
                      });
                      if (alerts.isNotEmpty) {
                        await delivery?.deliver(
                          category: NotificationCategory.attendance,
                          title: _t(context, 'Missing transport scans', 'گمشدہ ٹرانسپورٹ اسکینز'),
                          body: '${alerts.length} missing transport scan alert(s) raised.',
                        );
                      }
                      _setNotice(alerts.isEmpty
                          ? _t(context, 'No missing scans found.', 'کوئی گمشدہ اسکین نہیں ملا۔')
                          : _t(context, '${alerts.length} missing-scan alert(s) raised.', '${alerts.length} گمشدہ اسکین الرٹس پیدا ہوئے۔'));
                      await _load(silent: true);
                    } catch (error) {
                      if (!mounted) return;
                      setState(() => _busy = false);
                      _setError(error);
                    }
                  },
            child: Text(_t(context, 'Check missing scans', 'گمشدہ اسکین جانچیں')),
          ),
        ]),
        for (final alert in _missingResult) Text('${alert.studentId}: ${alert.message}'),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final readOnly = !widget.canWrite && !widget.canTrack && !widget.canScan;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to transport records.', 'آپ کو ٹرانسپورٹ کے ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('transport-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('transport-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('transport-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _routesSection(context),
                        _trackingSection(context),
                        _boardingSection(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Transport routes, tracking and boarding', 'ٹرانسپورٹ راؤٹس، ٹریکنگ اور بورڈنگ'),
                      key: const Key('transport-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('transport-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (readOnly)
                _banner('transport-read-only', _t(context, 'Read-only: your role can view transport but not change it.', 'صرف پڑھنے کے لیے: آپ کا کردار ٹرانسپورٹ دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('transport-pending-banner', _t(context, '$_pendingCount transport change(s) queued offline. Retry uses the same operation id.', '$_pendingCount ٹرانسپورٹ تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('transport-notice', _notice!),
              if (_actionError != null) _banner('transport-action-error', _actionError!, error: true),
              if (_conflict) _banner('transport-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}
