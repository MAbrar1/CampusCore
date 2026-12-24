import 'dart:async';

/// Thrown when the caller is not the Super Admin console role.
class InviteAccessDeniedException implements Exception {
  const InviteAccessDeniedException([
    this.message = 'Super Admin role required.',
  ]);

  final String message;

  @override
  String toString() => 'InviteAccessDeniedException: $message';
}

/// Canonical invite states. `expired` is derived by the server from the expiry time.
enum InviteStatus { pending, accepted, revoked, expired }

InviteStatus inviteStatusFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  for (final status in InviteStatus.values) {
    if (status.name == value) return status;
  }
  return InviteStatus.pending;
}

/// One Tenant Admin invitation. Only the server holds the token; the console sees the
/// masked lifecycle, never the link.
class Invite {
  const Invite({
    required this.id,
    required this.tenantId,
    required this.email,
    required this.roleCode,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.acceptedAt,
  });

  final String id;
  final String tenantId;
  final String email;
  final String roleCode;
  final InviteStatus status;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? acceptedAt;

  /// A pending invite whose expiry has not passed can still be redeemed.
  bool isOpen(DateTime now) =>
      status == InviteStatus.pending && expiresAt.isAfter(now);

  Invite copyWith({InviteStatus? status, DateTime? acceptedAt}) {
    return Invite(
      id: id,
      tenantId: tenantId,
      email: email,
      roleCode: roleCode,
      status: status ?? this.status,
      createdAt: createdAt,
      expiresAt: expiresAt,
      acceptedAt: acceptedAt ?? this.acceptedAt,
    );
  }

  @override
  String toString() => 'Invite(id: $id, status: $status)';
}

abstract interface class InviteRepository {
  Future<List<Invite>> list(String tenantId);

  Future<Invite> create({required String tenantId, required String email});

  Future<Invite> resend({required String tenantId, required String inviteId});

  Future<Invite> revoke({required String tenantId, required String inviteId});
}
