/// OF-15 per-installation offline capability self-test. Every check needs an
/// actual probe result; a missing or unobserved probe is a block, never a pass.
library;

import 'package:campuscore_domain/campuscore_domain.dart';

import 'offline_tier_registry.dart';

/// The eight probes every self-test report must contain.
const List<String> requiredOfflineProbes = <String>[
  'local_database',
  'keys',
  'cache_age',
  'printer_bridge',
  'queue_capacity',
  'model_pack_signature',
  'edge_node',
  'lease_freshness',
];

enum OfflineProbeStatus {
  pass('pass'),
  warn('warn'),
  block('block');

  const OfflineProbeStatus(this.wire);
  final String wire;

  static OfflineProbeStatus fromWire(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final status in values) {
      if (status.wire == normalized) return status;
    }
    return OfflineProbeStatus.block;
  }
}

class OfflineProbeResult {
  const OfflineProbeResult({
    required this.name,
    required this.status,
    required this.detail,
    this.remediation = '',
    this.observed = true,
    required this.checkedAt,
  });

  final String name;
  final OfflineProbeStatus status;
  final String detail;
  final String remediation;
  final bool observed;
  final DateTime checkedAt;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'status': status.wire,
        'detail': detail,
        'remediation': remediation,
        'observed': observed,
      };
}

abstract interface class OfflineProbe {
  String get name;
  Future<OfflineProbeResult> run();
}

/// Convenience probe for a real local check injected by the workspace.
class CallbackOfflineProbe implements OfflineProbe {
  CallbackOfflineProbe({required this.name, required this.check, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  @override
  final String name;
  final Future<OfflineProbeResult> Function() check;
  final DateTime Function() _clock;

  @override
  Future<OfflineProbeResult> run() => check();

  OfflineProbeResult result({
    required OfflineProbeStatus status,
    required String detail,
    String remediation = '',
    bool observed = true,
  }) =>
      OfflineProbeResult(
        name: name,
        status: status,
        detail: detail,
        remediation: remediation,
        observed: observed,
        checkedAt: _clock().toUtc(),
      );
}

class OfflineSelfTestReport {
  const OfflineSelfTestReport({
    required this.ranAt,
    required this.checks,
    required this.overall,
    required this.healthy,
    required this.tierCounts,
  });

  final DateTime ranAt;
  final List<OfflineProbeResult> checks;
  final OfflineProbeStatus overall;
  final bool healthy;
  final Map<String, int> tierCounts;

  bool get allObserved => checks.every((check) => check.observed);

  List<Map<String, Object?>> checksJson() =>
      <Map<String, Object?>>[for (final check in checks) check.toJson()];
}

/// Runs the eight required probes. T2 and T3 features keep their declared tier
/// in [OfflineSelfTestReport.tierCounts]; a passing self-test never upgrades
/// them to T1.
class OfflineSelfTest {
  OfflineSelfTest({
    required List<OfflineProbe> probes,
    OfflineTierRegistry? registry,
    DateTime Function()? clock,
  })  : _probes = <String, OfflineProbe>{
          for (final probe in probes) probe.name: probe,
        },
        registry = registry ?? OfflineTierRegistry.catalogue,
        _clock = clock ?? DateTime.now;

  final Map<String, OfflineProbe> _probes;
  final OfflineTierRegistry registry;
  final DateTime Function() _clock;

  Future<OfflineSelfTestReport> run() async {
    final checks = <OfflineProbeResult>[];
    for (final name in requiredOfflineProbes) {
      final probe = _probes[name];
      if (probe == null) {
        checks.add(
          OfflineProbeResult(
            name: name,
            status: OfflineProbeStatus.block,
            detail: 'Probe did not run.',
            remediation: 'Connect the $name probe and run the self-test again.',
            observed: false,
            checkedAt: _clock().toUtc(),
          ),
        );
        continue;
      }
      try {
        final result = await probe.run();
        checks.add(_normalize(name, result));
      } catch (_) {
        checks.add(
          OfflineProbeResult(
            name: name,
            status: OfflineProbeStatus.block,
            detail: 'Probe failed to answer.',
            remediation: 'Check the $name probe and run the self-test again.',
            observed: false,
            checkedAt: _clock().toUtc(),
          ),
        );
      }
    }
    var overall = OfflineProbeStatus.pass;
    if (checks.any((check) => check.status == OfflineProbeStatus.block || !check.observed)) {
      overall = OfflineProbeStatus.block;
    } else if (checks.any((check) => check.status == OfflineProbeStatus.warn)) {
      overall = OfflineProbeStatus.warn;
    }
    final healthy = overall == OfflineProbeStatus.pass && checks.every((check) => check.observed);
    return OfflineSelfTestReport(
      ranAt: _clock().toUtc(),
      checks: checks,
      overall: overall,
      healthy: healthy,
      tierCounts: <String, int>{
        'T1': registry.countOf(OfflineTier.t1),
        'T2': registry.countOf(OfflineTier.t2),
        'T3': registry.countOf(OfflineTier.t3),
      },
    );
  }

  OfflineProbeResult _normalize(String expectedName, OfflineProbeResult result) {
    final detail = result.detail.trim();
    final remediation = result.remediation.trim();
    final valid = result.observed &&
        result.name == expectedName &&
        detail.isNotEmpty;
    if (!valid) {
      return OfflineProbeResult(
        name: expectedName,
        status: OfflineProbeStatus.block,
        detail: detail.isEmpty ? 'Probe returned no observed result.' : detail,
        remediation: remediation.isEmpty
            ? 'Check the $expectedName probe and run the self-test again.'
            : remediation,
        observed: false,
        checkedAt: result.checkedAt,
      );
    }
    if (result.status != OfflineProbeStatus.pass && remediation.isEmpty) {
      return OfflineProbeResult(
        name: expectedName,
        status: result.status,
        detail: detail,
        remediation: 'Resolve the $expectedName issue and run the self-test again.',
        observed: true,
        checkedAt: result.checkedAt,
      );
    }
    return OfflineProbeResult(
      name: expectedName,
      status: result.status,
      detail: detail,
      remediation: remediation,
      observed: true,
      checkedAt: result.checkedAt,
    );
  }
}
