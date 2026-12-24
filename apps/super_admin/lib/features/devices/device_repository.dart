import 'dart:async';

/// Thrown when the caller may not manage devices for this tenant.
class DeviceAccessDeniedException implements Exception {
  const DeviceAccessDeniedException([
    this.message = 'A platform operator with device permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'DeviceAccessDeniedException: $message';
}

enum DeviceStatus { pending, active, revoked, retired }

DeviceStatus deviceStatusFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  for (final status in DeviceStatus.values) {
    if (status.name == value) return status;
  }
  return DeviceStatus.pending;
}

enum DeviceKind { windowsDesktop, android, ios, edgeNode, superAdminConsole }

DeviceKind deviceKindFromWire(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'windows_desktop':
      return DeviceKind.windowsDesktop;
    case 'android':
      return DeviceKind.android;
    case 'ios':
      return DeviceKind.ios;
    case 'edge_node':
      return DeviceKind.edgeNode;
    case 'super_admin_console':
      return DeviceKind.superAdminConsole;
    default:
      return DeviceKind.windowsDesktop;
  }
}

String deviceKindToWire(DeviceKind kind) {
  switch (kind) {
    case DeviceKind.windowsDesktop:
      return 'windows_desktop';
    case DeviceKind.android:
      return 'android';
    case DeviceKind.ios:
      return 'ios';
    case DeviceKind.edgeNode:
      return 'edge_node';
    case DeviceKind.superAdminConsole:
      return 'super_admin_console';
  }
}

class Device {
  const Device({
    required this.id,
    required this.tenantId,
    required this.branchId,
    required this.kind,
    required this.fingerprint,
    required this.status,
    required this.registeredAt,
    this.lastSeenAt,
  });

  final String id;
  final String tenantId;
  final String branchId;
  final DeviceKind kind;
  final String fingerprint;
  final DeviceStatus status;
  final DateTime registeredAt;
  final DateTime? lastSeenAt;

  bool get isRevoked => status == DeviceStatus.revoked;
}

abstract interface class DeviceRepository {
  Future<List<Device>> list(String tenantId);

  Future<Device> enrol({
    required String tenantId,
    required DeviceKind kind,
    required String branchId,
    required String publicKeyBase64,
  });

  Future<Device> revoke({required String tenantId, required String deviceId});
}
