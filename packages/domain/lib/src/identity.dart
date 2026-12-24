/// Tenant and branch identifiers are opaque; never derive authority from their values.
extension type TenantId(String value) {
  bool get isValid => value.trim().isNotEmpty;
  String get normalized => value.trim();
}

extension type BranchId(String value) {
  bool get isValid => value.trim().isNotEmpty;
  String get normalized => value.trim();
}

extension type UserId(String value) {
  bool get isValid => value.trim().isNotEmpty;
  String get normalized => value.trim();
}

String _camelToSnake(String name) {
  return name.replaceAllMapped(
    RegExp('[A-Z]'),
    (m) => '_${m[0]!.toLowerCase()}',
  );
}

/// The 19 tenant system roles (docs/architecture/ROLES_AND_PERMISSIONS.md).
/// Deliberately excludes every platform role: those exist only in the separate control
/// plane and can never be created from a tenant-side role editor.
enum TenantRole {
  tenantAdmin,
  branchManager,
  principal,
  vicePrincipal,
  accountant,
  feeCashier,
  admissionsOfficer,
  registrar,
  hrManager,
  teacher,
  librarian,
  transportManager,
  gateOfficer,
  wellbeingOfficer,
  storeKeeper,
  frontDesk,
  guardian,
  student,
  auditor;

  static final Map<String, TenantRole> _byWire = <String, TenantRole>{
    for (final role in values) role.wire: role,
  };

  /// Wire name used by the API, SQL and sync (snake_case).
  String get wire => _camelToSnake(name);

  static TenantRole? fromWire(String? raw) {
    if (raw == null) return null;
    final key = raw.trim().toLowerCase();
    if (key.isEmpty) return null;
    return _byWire[key];
  }
}

/// Platform roles live in the Super Admin Console only.
enum PlatformRole {
  superAdmin,
  platformSupport,
  platformBilling,
  platformSecurity,
  platformAuditor,
  platformRelease;

  static final Map<String, PlatformRole> _byWire = <String, PlatformRole>{
    for (final role in values) role.wire: role,
  };

  String get wire => _camelToSnake(name);

  static PlatformRole? fromWire(String? raw) {
    if (raw == null) return null;
    final key = raw.trim().toLowerCase();
    if (key.isEmpty) return null;
    return _byWire[key];
  }
}

/// Canonical trial lifecycle (docs/architecture/TRIAL_AND_LICENSING.md).
enum TrialState {
  invited,
  active,
  expiring,
  paused,
  grace,
  locked,
  revoked,
  converted,
  purgeScheduled,
  purged;

  static final Map<String, TrialState> _byWire = <String, TrialState>{
    for (final state in values) state.wire: state,
  };

  String get wire => _camelToSnake(name);

  static TrialState? fromWire(String? raw) {
    if (raw == null) return null;
    final key = raw.trim().toLowerCase();
    if (key.isEmpty) return null;
    return _byWire[key];
  }

  bool get isPurged => this == TrialState.purged;

  bool get allowsExport => this != TrialState.purged;

  bool get isReadWrite => switch (this) {
        TrialState.invited ||
        TrialState.active ||
        TrialState.expiring ||
        TrialState.paused ||
        TrialState.converted =>
          true,
        TrialState.grace ||
        TrialState.locked ||
        TrialState.revoked ||
        TrialState.purgeScheduled ||
        TrialState.purged =>
          false,
      };
}
