/// Tenant and branch identifiers are opaque; never derive authority from their values.
extension type TenantId(String value) {}
extension type BranchId(String value) {}
extension type UserId(String value) {}

/// The 19 tenant system roles (docs/architecture/ROLES_AND_PERMISSIONS.md).
/// Deliberately excludes every platform role: those exist only in the separate control
/// plane and can never be created from a tenant-side role editor.
enum TenantRole {
  tenantAdmin, branchManager, principal, vicePrincipal, accountant, feeCashier,
  admissionsOfficer, registrar, hrManager, teacher, librarian, transportManager,
  gateOfficer, wellbeingOfficer, storeKeeper, frontDesk, guardian, student, auditor;

  /// Wire name used by the API, SQL and sync (snake_case).
  String get wire => name.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');
  static TenantRole? fromWire(String s) {
    for (final r in values) { if (r.wire == s) return r; }
    return null;
  }
}

/// Platform roles live in the Super Admin Console only.
enum PlatformRole {
  superAdmin, platformSupport, platformBilling, platformSecurity, platformAuditor, platformRelease;
  String get wire => name.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');
}

/// Canonical trial lifecycle (docs/architecture/TRIAL_AND_LICENSING.md).
enum TrialState { invited, active, expiring, paused, grace, locked, revoked, converted, purgeScheduled, purged }
