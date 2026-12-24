import 'dart:convert';

import 'package:campuscore_domain/campuscore_domain.dart';

/// The signed-in user's identity as carried by the session bearer token.
///
/// The app reads the token claims only to draw the shell and the UI guards:
/// the server verifies the signature and authorises every command. An unreadable
/// token yields an empty identity, so the shell fails closed instead of assuming
/// a Tenant Admin role.
class SessionIdentity {
  const SessionIdentity({
    this.subject = '',
    this.roles = const <String>[],
  });

  final String subject;

  /// Raw role wire codes from the token's `roles` claim.
  final List<String> roles;

  /// Known tenant roles for the shell. Unknown and platform role codes are
  /// ignored, because they never grant a tenant route.
  Set<TenantRole> get tenantRoles {
    final mapped = <TenantRole>{};
    for (final raw in roles) {
      final role = TenantRole.fromWire(raw);
      if (role != null) mapped.add(role);
    }
    return mapped;
  }

  /// Reads the payload of a compact JWT without verifying it. Verification is
  /// the server's job; this only supplies local UI state.
  static SessionIdentity fromToken(String token) {
    final parts = token.trim().split('.');
    if (parts.length != 3 || parts[1].isEmpty) {
      return const SessionIdentity();
    }
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(decoded);
      if (payload is! Map) return const SessionIdentity();
      final rawRoles = payload['roles'];
      final roles = <String>[];
      if (rawRoles is List) {
        for (final item in rawRoles) {
          if (item is String && item.trim().isNotEmpty) roles.add(item.trim());
        }
      }
      final subject = payload['sub'] is String ? (payload['sub'] as String).trim() : '';
      return SessionIdentity(subject: subject, roles: List<String>.unmodifiable(roles));
    } catch (_) {
      return const SessionIdentity();
    }
  }
}
