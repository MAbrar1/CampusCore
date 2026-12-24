import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'gate_models.dart';
import 'gate_repository.dart';

/// Gate scan and release screen (DAY-07, D-01).
///
/// Scan verifies the credential offline and shows the device time, cache age
/// and a verified-fresh or stale warning. Release checks the approved collector
/// list; an unapproved person is blocked and escalated.
class GateScanScreen extends StatefulWidget {
  const GateScanScreen({
    super.key,
    required this.repository,
    this.gateDeviceId = '',
    this.now,
  });

  final GateRepository repository;
  final String gateDeviceId;
  final DateTime Function()? now;

  @override
  State<GateScanScreen> createState() => _GateScanScreenState();
}

class _GateScanScreenState extends State<GateScanScreen> {
  final TextEditingController _token = TextEditingController();
  final TextEditingController _cacheAge = TextEditingController(text: '60');
  final TextEditingController _collector = TextEditingController();
  GateScan? _scan;
  List<GateCollector> _collectors = const <GateCollector>[];
  GatePickup? _pickup;
  String? _error;
  bool _busy = false;
  String? _scanOperation;
  String? _pickupOperation;

  @override
  void dispose() {
    _token.dispose();
    _cacheAge.dispose();
    _collector.dispose();
    super.dispose();
  }

  DateTime _deviceNow() => (widget.now?.call() ?? DateTime.now()).toUtc();

  Duration? _parseCacheAge() {
    final seconds = int.tryParse(_cacheAge.text.trim());
    if (seconds == null || seconds < 0) return null;
    return Duration(seconds: seconds);
  }

  Future<void> _scanNow() async {
    final token = _token.text.trim();
    if (token.isEmpty) {
      setState(() => _error = 'Enter a credential token before scanning.');
      return;
    }
    final cacheAge = _parseCacheAge();
    if (cacheAge == null) {
      setState(() => _error = 'Cache age must be a whole number of seconds.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _pickup = null;
    });
    try {
      final operation = _scanOperation ??= newGateOperationId();
      final scan = await widget.repository.scan(
        token: token,
        deviceTime: _deviceNow(),
        cacheAge: cacheAge,
        operationId: operation,
        gateDeviceId: widget.gateDeviceId,
      );
      _scanOperation = null;
      GateCollectorList list = const GateCollectorList(
        studentId: '',
        collectors: <GateCollector>[],
      );
      if (scan.studentId.isNotEmpty) {
        list = await widget.repository.loadCollectors(scan.studentId);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _scan = scan;
        _collectors = list.collectors;
      });
    } on GateRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The scan did not complete. The retry uses the same operation id.';
      });
    }
  }

  Future<void> _pickupNow() async {
    final scan = _scan;
    final token = _token.text.trim();
    final collectorId = _collector.text.trim();
    if (scan == null || token.isEmpty) {
      setState(() => _error = 'Scan a credential before release.');
      return;
    }
    if (collectorId.isEmpty) {
      setState(() => _error = 'Enter or choose a collector.');
      return;
    }
    final cacheAge = _parseCacheAge();
    if (cacheAge == null) {
      setState(() => _error = 'Cache age must be a whole number of seconds.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _pickup = null;
    });
    try {
      final operation = _pickupOperation ??= newGateOperationId();
      final pickup = await widget.repository.pickup(
        token: token,
        collectorId: collectorId,
        deviceTime: _deviceNow(),
        cacheAge: cacheAge,
        operationId: operation,
        gateDeviceId: widget.gateDeviceId,
      );
      _pickupOperation = null;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pickup = pickup;
      });
    } on GateRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The release did not complete. The retry uses the same operation id.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scan = _scan;
    final pickup = _pickup;
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        const CampusCorePageHeader(
          title: 'Gate scan',
          subtitle: 'Scan an ID credential offline and control pickups.',
        ),
        TextField(
          key: const Key('gate-token-field'),
          controller: _token,
          decoration: const InputDecoration(
            labelText: 'Credential token',
            prefixIcon: Icon(Icons.qr_code_scanner),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        TextField(
          key: const Key('gate-cache-age-field'),
          controller: _cacheAge,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Revocation cache age (seconds)',
            prefixIcon: Icon(Icons.schedule),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const Key('gate-scan-button'),
            onPressed: _busy ? null : _scanNow,
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: const Text('Scan credential'),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(
            _error!,
            key: const Key('gate-error'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        if (scan != null) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Card(
            key: const Key('gate-scan-result'),
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scan.freshness.label,
                    key: const Key('gate-freshness-banner'),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    'Cache age ${scan.cacheAgeSeconds}s · ${scan.studentId}',
                    key: const Key('gate-scan-meta'),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (scan.warning.isNotEmpty) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text(
                      scan.warning,
                      key: const Key('gate-warning'),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (scan != null) ...[
          const SizedBox(height: CampusCoreSpacing.x4),
          Text('Collectors', style: theme.textTheme.titleMedium),
          const SizedBox(height: CampusCoreSpacing.x2),
          if (_collectors.isEmpty)
            Text(
              'No collectors on the approved list for this student.',
              key: const Key('gate-collectors-empty'),
              style: theme.textTheme.bodySmall,
            )
          else
            for (final collector in _collectors)
              Card(
                key: Key('gate-collector-${collector.id}'),
                child: ListTile(
                  leading: Icon(collector.approved ? Icons.verified_user : Icons.block),
                  title: Text(collector.displayName),
                  subtitle: Text(
                    '${collector.relationship} · ${collector.approved ? 'Approved' : 'Not approved'}',
                  ),
                  selected: _collector.text.trim() == collector.id,
                  onTap: () => setState(() => _collector.text = collector.id),
                ),
              ),
          const SizedBox(height: CampusCoreSpacing.x3),
          TextField(
            key: const Key('gate-collector-field'),
            controller: _collector,
            decoration: const InputDecoration(
              labelText: 'Collector ID',
              prefixIcon: Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: CampusCoreSpacing.x3),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('gate-release-button'),
              onPressed: _busy ? null : _pickupNow,
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Release student'),
            ),
          ),
        ],
        if (pickup != null) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Card(
            key: const Key('gate-pickup-result'),
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pickup.released ? 'Released' : 'Release blocked',
                    key: const Key('gate-pickup-status'),
                    style: theme.textTheme.titleSmall,
                  ),
                  if (pickup.collectorName.isNotEmpty) ...[
                    const SizedBox(height: CampusCoreSpacing.x1),
                    Text(pickup.collectorName, style: theme.textTheme.bodyMedium),
                  ],
                  if (pickup.escalated) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text(
                      'Escalated to supervisor',
                      key: const Key('gate-escalation'),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ],
                  if (pickup.warning.isNotEmpty) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text(
                      pickup.warning,
                      key: const Key('gate-pickup-warning'),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
