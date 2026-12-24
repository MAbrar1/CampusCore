import 'dart:async';

/// Thrown when the caller may not read support access for this tenant.
class SupportAccessDeniedException implements Exception {
  const SupportAccessDeniedException([
    this.message = 'A platform operator with support permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'SupportAccessDeniedException: $message';
}

class SupportSession {
  const SupportSession({
    required this.id,
    required this.tenantId,
    required this.operatorSubject,
    required this.grantedBy,
    required this.scope,
    required this.reason,
    required this.grantedAt,
    required this.expiresAt,
    this.revokedAt,
  });

  final String id;
  final String tenantId;
  final String operatorSubject;
  final String grantedBy;
  final List<String> scope;
  final String reason;
  final DateTime grantedAt;
  final DateTime expiresAt;
  final DateTime? revokedAt;

  bool isActive(DateTime now) =>
      revokedAt == null && expiresAt.isAfter(now);
}

class SupportTransparencyEvent {
  const SupportTransparencyEvent({
    required this.seq,
    required this.action,
    required this.actor,
    required this.targetId,
    required this.reason,
    required this.at,
  });

  final int seq;
  final String action;
  final String actor;
  final String targetId;
  final String reason;
  final DateTime at;
}

abstract interface class SupportRepository {
  Future<List<SupportSession>> list(String tenantId);

  Future<List<SupportTransparencyEvent>> transparency(String tenantId);
}
