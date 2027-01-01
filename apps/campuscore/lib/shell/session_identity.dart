import 'dart:convert';

import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:flutter/foundation.dart';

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

/// The live in-memory session for the open workspace.
///
/// The bearer token and parsed identity stay in memory while the workspace is
/// open. Request closures read [accessToken] at call time, so [revoke] stops
/// their next request immediately instead of waiting for an app restart.
class WorkspaceSession extends ChangeNotifier {
  WorkspaceSession({String accessToken = ''}) {
    _setToken(accessToken);
  }

  String _accessToken = '';
  SessionIdentity _identity = const SessionIdentity();
  bool _revoked = false;

  String get accessToken => _accessToken;
  bool get hasAccessToken => _accessToken.isNotEmpty;
  SessionIdentity get identity => _identity;
  bool get revoked => _revoked;
  Set<TenantRole> get roles => _identity.tenantRoles;
  String get subject => _identity.subject;

  void _setToken(String token) {
    _accessToken = token.trim();
    _identity = SessionIdentity.fromToken(_accessToken);
  }

  /// Replaces the live token, for example after sign-in or enrollment.
  void updateAccessToken(String token) {
    _setToken(token);
    _revoked = false;
    notifyListeners();
  }

  /// Erases the live token, identity and roles after a remote device revoke.
  void revoke() {
    _accessToken = '';
    _identity = const SessionIdentity();
    _revoked = true;
    notifyListeners();
  }
}
