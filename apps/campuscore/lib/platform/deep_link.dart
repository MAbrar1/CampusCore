import 'os_support.dart';

/// Returns the first command-line argument that starts the CampusCore scheme.
///
/// Windows starts a new process for a registered URI and passes that URI as an
/// argument. Other flags are ignored, and quoted values are unquoted.
String? firstCampusCoreDeepLink(Iterable<String> args) {
  for (final raw in args) {
    var value = raw.trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1).trim();
    }
    if (value.toLowerCase().startsWith('campuscore:')) return value;
  }
  return null;
}

/// Screens that a safe CampusCore deep link may open.
enum DeepLinkTarget {
  student,
  receipt,
  reportCardVerification,
  certificateVerification,
}

/// The result of parsing one untrusted link.
///
/// A link never carries personal data. It carries only an opaque identifier or
/// a one-time verification token, and unknown or malformed links return a safe
/// message without echoing the input. The router still runs role, permission
/// and tenant checks after opening [route].
class DeepLinkResolution {
  const DeepLinkResolution._({
    required this.target,
    this.route,
    this.parameters = const <String, String>{},
    this.limit,
    this.message,
  });

  final DeepLinkTarget? target;
  final String? route;
  final Map<String, String> parameters;

  /// Set when AP-11 refused deep links on this device.
  final FeatureLimit? limit;

  /// A safe message for a refused, unknown or malformed link.
  final String? message;

  bool get isAvailable => route != null;
  bool get requiresNotice => route == null;

  String get title => platformFeatureTitle(PlatformFeature.deepLinks);
  String get alternativeLabel =>
      platformFeatureAlternative(PlatformFeature.deepLinks);
}

/// Parses CampusCore links without touching the network or the platform.
///
/// Supported forms:
/// - `campuscore://students/<studentId>` opens the student record.
/// - `campuscore://receipts/<receiptId>` opens the fees screen with the receipt.
/// - `campuscore://academics/report-cards/verify/<token>` opens verification.
/// - `campuscore://verify/certificate/<tenant>/<branch>/<serial>?token=<token>`
///   opens public certificate verification.
///
/// Unknown hosts, extra path parts, other query keys, non-opaque values and
/// links over [maxLength] return a safe message. Expired tokens are detected by
/// the server, not here, and show the same safe message when refused.
class DeepLinkParser {
  const DeepLinkParser._();

  static const int maxLength = 2048;
  static const int _maxOpaqueLength = 256;

  static final RegExp _opaque = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._~-]*$');

  static bool _validOpaque(String value) =>
      value.isNotEmpty &&
      value.length <= _maxOpaqueLength &&
      _opaque.hasMatch(value);

  static DeepLinkResolution _notice({
    DeepLinkTarget? target,
    FeatureLimit? limit,
    required String message,
  }) => DeepLinkResolution._(target: target, limit: limit, message: message);

  static DeepLinkResolution _invalid() => _notice(
    message:
        'This link is not valid or has expired. Open the screen manually.',
  );

  /// Parses [raw] into a route, or returns a safe notice.
  static DeepLinkResolution parse(String raw, {DeviceOs? deviceOs}) {
    final limit = platformFeatureLimit(deviceOs, PlatformFeature.deepLinks);
    if (limit != null) {
      return _notice(
        limit: limit,
        message: platformFeatureUnavailableMessage(
          PlatformFeature.deepLinks,
          limit,
        ),
      );
    }
    final text = raw.trim();
    if (text.isEmpty || text.length > maxLength) return _invalid();
    final uri = Uri.tryParse(text);
    if (uri == null) return _invalid();
    if (uri.scheme.toLowerCase() != 'campuscore') return _invalid();
    if (uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment) {
      return _invalid();
    }
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments;
    if (host.isEmpty || segments.isEmpty) return _invalid();
    if (segments.any((segment) => !_validOpaque(segment))) return _invalid();
    final query = _singleTokenQuery(uri);
    if (query == null) return _invalid();

    switch (host) {
      case 'students':
        if (segments.length != 1 || query.isNotEmpty) return _invalid();
        final id = segments.single;
        return DeepLinkResolution._(
          target: DeepLinkTarget.student,
          route: '/students/${Uri.encodeComponent(id)}',
          parameters: Map<String, String>.unmodifiable(<String, String>{
            'studentId': id,
          }),
        );
      case 'receipts':
        if (segments.length != 1 || query.isNotEmpty) return _invalid();
        final id = segments.single;
        return DeepLinkResolution._(
          target: DeepLinkTarget.receipt,
          route: '/fees?receipt=${Uri.encodeComponent(id)}',
          parameters: Map<String, String>.unmodifiable(<String, String>{
            'receiptId': id,
          }),
        );
      case 'academics':
        if (segments.length != 3 ||
            segments[0] != 'report-cards' ||
            segments[1] != 'verify' ||
            query.isNotEmpty) {
          return _invalid();
        }
        final token = segments[2];
        return DeepLinkResolution._(
          target: DeepLinkTarget.reportCardVerification,
          route: '/academics?verify=${Uri.encodeComponent(token)}',
          parameters: Map<String, String>.unmodifiable(<String, String>{
            'token': token,
          }),
        );
      case 'verify':
        if (segments.length != 4 ||
            segments[0] != 'certificate' ||
            query['token'] == null) {
          return _invalid();
        }
        final tenant = segments[1];
        final branch = segments[2];
        final serial = segments[3];
        final token = query['token']!;
        final route = Uri(
          path: '/public',
          queryParameters: <String, String>{
            'tenant': tenant,
            'branch': branch,
            'serial': serial,
            'token': token,
          },
        ).toString();
        return DeepLinkResolution._(
          target: DeepLinkTarget.certificateVerification,
          route: route,
          parameters: Map<String, String>.unmodifiable(<String, String>{
            'tenant': tenant,
            'branch': branch,
            'serial': serial,
            'token': token,
          }),
        );
      default:
        return _invalid();
    }
  }

  /// Returns the allowed `token` query map, or null when another key, a
  /// duplicate token or an empty token is present.
  static Map<String, String>? _singleTokenQuery(Uri uri) {
    if (uri.query.isEmpty) return const <String, String>{};
    final values = uri.queryParametersAll;
    if (values.length != 1 || !values.containsKey('token')) return null;
    final tokens = values['token']!;
    if (tokens.length != 1 || !_validOpaque(tokens.single)) return null;
    return <String, String>{'token': tokens.single};
  }
}
