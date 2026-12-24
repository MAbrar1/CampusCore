/// Thrown when the caller may not read the tenant directory.
class TenantAccessDeniedException implements Exception {
  const TenantAccessDeniedException([
    this.message = 'A platform operator with the tenant permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'TenantAccessDeniedException: $message';
}

enum TenantStatus { provisioning, trial, active, grace, suspended, closed, purging, purged }

TenantStatus tenantStatusFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  for (final status in TenantStatus.values) {
    if (status.name == value) return status;
  }
  return TenantStatus.provisioning;
}

/// One school as the platform console sees it. The tenant id is runtime data, never a
/// constant, and is always supplied by the server.
class Tenant {
  const Tenant({
    required this.id,
    required this.code,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String code;
  final TenantStatus status;
  final DateTime createdAt;
}

abstract interface class TenantRepository {
  Future<List<Tenant>> list();

  Future<Tenant> create(String code);
}
