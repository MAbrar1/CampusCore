/// The caller lacks the platform delegation-matrix permission.
class DelegationAccessDeniedException implements Exception {
  const DelegationAccessDeniedException([
    this.message =
        'A platform operator with delegation-matrix permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'DelegationAccessDeniedException: $message';
}

/// The console API could not be reached.
class DelegationOfflineException implements Exception {
  const DelegationOfflineException();

  @override
  String toString() => 'DelegationOfflineException';
}

/// Any other server problem, including validation or a missing row.
class DelegationRequestException implements Exception {
  const DelegationRequestException(this.message, {this.code = ''});

  final String message;
  final String code;

  @override
  String toString() => 'DelegationRequestException($code): $message';
}

/// One setting area in a school's Branch Manager delegation matrix.
class DelegationArea {
  const DelegationArea({
    required this.area,
    required this.mode,
    required this.locked,
    this.lockedBy = '',
    this.lockedAt = '',
    this.updatedBy = '',
    this.updatedAt = '',
  });

  final String area;
  final String mode;
  final bool locked;
  final String lockedBy;
  final String lockedAt;
  final String updatedBy;
  final String updatedAt;

  bool get isDelegable => mode == 'delegable';

  factory DelegationArea.fromJson(Map<String, dynamic> raw) {
    return DelegationArea(
      area: '${raw['area'] ?? ''}',
      mode: '${raw['mode'] ?? 'admin_only'}',
      locked: raw['locked'] == true,
      lockedBy: '${raw['lockedBy'] ?? ''}',
      lockedAt: '${raw['lockedAt'] ?? ''}',
      updatedBy: '${raw['updatedBy'] ?? ''}',
      updatedAt: '${raw['updatedAt'] ?? ''}',
    );
  }
}

abstract interface class DelegationMatrixRepository {
  Future<List<DelegationArea>> list(String tenantId);

  Future<DelegationArea> setLock({
    required String tenantId,
    required String area,
    required bool locked,
    required String reason,
  });
}
