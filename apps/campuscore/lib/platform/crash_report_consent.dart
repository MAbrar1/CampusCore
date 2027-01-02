import 'dart:convert';
import 'dart:io';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'crash_report_log.dart';

/// Opt-in crash-report consent state. The future UI asks only while the stored
/// state is [undecided].
enum CrashConsentState { undecided, granted, denied }

/// Raw crash input before redaction.
class CrashEvent {
  const CrashEvent({required this.errorType, required this.stackTrace});

  /// Builds an event from an error object. Only the runtime type name is read;
  /// [Object.toString] is never used because it can contain personal data.
  factory CrashEvent.fromError(Object error, StackTrace stackTrace) =>
      CrashEvent(
        errorType: error.runtimeType.toString(),
        stackTrace: '$stackTrace',
      );

  final String errorType;
  final String stackTrace;
}

/// Allowlisted error categories. Unknown names become `OtherError` so a custom
/// class name cannot carry personal or school data.
const Set<String> crashErrorTypes = <String>{
  'StateError',
  'ArgumentError',
  'FormatException',
  'RangeError',
  'TypeError',
  'UnsupportedError',
  'PlatformException',
  'Exception',
  'OtherError',
};

const int maxCrashStackTraceLength = 4000;

String classifyCrashErrorType(String raw) =>
    crashErrorTypes.contains(raw) ? raw : 'OtherError';

final RegExp _safeBuildIdPattern = RegExp(r'^[A-Za-z0-9._+-]+$');

String _safeBuildId(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.length > 64 ||
      !_safeBuildIdPattern.hasMatch(trimmed)) {
    return 'unknown';
  }
  return trimmed;
}

final RegExp _homeWindows = RegExp(
  r'[A-Za-z]:[\\/]+Users[\\/]+[^\\/:*?"<>|\r\n]+',
  caseSensitive: false,
);
final RegExp _homeUnix = RegExp(r'/(?:home|Users)/[^/\s]+');
final RegExp _secretKeyValue = RegExp(
  r'(Bearer|Token|ApiKey|Secret|Password)\s*[:=]?\s*[A-Za-z0-9._~+/=-]+',
  caseSensitive: false,
);
final RegExp _jwt = RegExp(
  r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
);
final RegExp _tokenLike = RegExp(r'\b[A-Za-z0-9_-]{32,}\b');
final RegExp _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');
final RegExp _query = RegExp(r'[?&][^\s]+');
final RegExp _phone = RegExp(r'\+?\d[\d\s-]{7,}\d');
final RegExp _longNumber = RegExp(r'\b\d{5,}\b');

/// Removes personal, secret and school-data patterns from a stack trace and
/// caps its length. File and line frames stay readable for debugging.
String redactStackTrace(String raw) {
  var text = raw;
  text = text.replaceAll(_homeWindows, '[redacted-home]');
  text = text.replaceAll(_homeUnix, '[redacted-home]');
  text = text.replaceAll(_secretKeyValue, '[redacted-secret]');
  text = text.replaceAll(_jwt, '[redacted-secret]');
  text = text.replaceAll(_tokenLike, '[redacted-secret]');
  text = text.replaceAll(_email, '[redacted-email]');
  text = text.replaceAll(_query, '[redacted-query]');
  text = text.replaceAll(_phone, '[redacted-number]');
  text = text.replaceAll(_longNumber, '[redacted-number]');
  if (text.length > maxCrashStackTraceLength) {
    text = '${text.substring(0, maxCrashStackTraceLength)}...[truncated]';
  }
  return text;
}

/// Redacted crash report tied to a build, never to a person or tenant.
class RedactedCrashReport {
  const RedactedCrashReport({
    required this.buildId,
    required this.errorType,
    required this.stackTrace,
  });

  final String buildId;
  final String errorType;
  final String stackTrace;

  Map<String, Object?> toJson() => <String, Object?>{
    'buildId': buildId,
    'errorType': errorType,
    'stackTrace': stackTrace,
  };
}

/// Redacts [event] and ties the report to a safe build identifier.
RedactedCrashReport redactCrashReport({
  required CrashEvent event,
  required String buildId,
}) => RedactedCrashReport(
  buildId: _safeBuildId(buildId),
  errorType: classifyCrashErrorType(event.errorType),
  stackTrace: redactStackTrace(event.stackTrace),
);

/// Stores consent per user and device in `workspace_meta`.
///
/// A stored decision for another actor or device reads as [undecided], so
/// consent is never reused across people or devices. Corrupted data fails
/// closed as [undecided].
class CrashReportConsentStore {
  CrashReportConsentStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    required String actorScope,
    required String deviceScope,
    DateTime Function()? clock,
  }) : _execute = execute,
       _select = select,
       _actorScope = actorScope,
       _deviceScope = deviceScope,
       _clock = clock ?? DateTime.now;

  static const String key = 'crash_report.consent';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final String _actorScope;
  final String _deviceScope;
  final DateTime Function() _clock;

  CrashConsentState read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return CrashConsentState.undecided;
    try {
      final decoded = jsonDecode('${rows.first['value'] ?? ''}');
      if (decoded is! Map<String, dynamic>) return CrashConsentState.undecided;
      if (decoded['actorScope'] != _actorScope ||
          decoded['deviceScope'] != _deviceScope) {
        return CrashConsentState.undecided;
      }
      final state = decoded['state'];
      if (state == 'granted') return CrashConsentState.granted;
      if (state == 'denied') return CrashConsentState.denied;
      return CrashConsentState.undecided;
    } on FormatException {
      return CrashConsentState.undecided;
    }
  }

  /// Stores a decision. [CrashConsentState.undecided] is refused because it is
  /// the absence of a decision, not a stored choice.
  void record(CrashConsentState state) {
    if (state == CrashConsentState.undecided) {
      throw ArgumentError.value(
        state,
        'state',
        'a consent decision is required',
      );
    }
    final payload = jsonEncode(<String, Object?>{
      'actorScope': _actorScope,
      'deviceScope': _deviceScope,
      'state': state.name,
    });
    final now = _clock().toUtc();
    final timestamp = now.toIso8601String();
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, payload, timestamp],
    );
    // Append an immutable trail entry so earlier consent decisions are kept.
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO NOTHING',
      <Object?>[
        'crash_report.consent_history.${now.microsecondsSinceEpoch}.${state.name}',
        payload,
        timestamp,
      ],
    );
  }
}

/// Sends one redacted report.
typedef CrashReportTransport = Future<void> Function(
  RedactedCrashReport report,
);

const String crashReportFormat = 'campuscore.crash-report';
const int crashReportVersion = 1;
const int maxCrashReportBytes = 16 * 1024;

/// Sends one redacted report as JSON over HTTP POST.
///
/// The body has only the format, version, build id, error type and redacted
/// stack trace. It has no user, tenant, device or actor fields. A bearer token,
/// when supplied, stays in the Authorization header and is never logged. The
/// response body is drained and dropped so server text cannot enter the log.
class HttpCrashReportTransport {
  HttpCrashReportTransport({
    required Uri endpoint,
    String Function()? token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _endpoint = endpoint,
       _token = token,
       _client = client ?? HttpClient();

  final Uri _endpoint;
  final String Function()? _token;
  final HttpClient _client;
  final Duration timeout;

  Future<void> send(RedactedCrashReport report) async {
    final body = jsonEncode(<String, Object?>{
      'format': crashReportFormat,
      'version': crashReportVersion,
      ...report.toJson(),
    });
    if (utf8.encode(body).length > maxCrashReportBytes) {
      throw const FormatException('crash report is too large');
    }
    final request = await _client.postUrl(_endpoint).timeout(timeout);
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final token = (_token?.call() ?? '').trim();
    if (token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    request.add(utf8.encode(body));
    final response = await request.close().timeout(timeout);
    await response.drain<void>().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('crash report upload failed', uri: _endpoint);
    }
  }
}

/// Parses an absolute http(s) endpoint URL, or returns null when it is blank or
/// invalid. Production deployments should use HTTPS.
Uri? parseCrashEndpoint(String endpoint) {
  final trimmed = endpoint.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    return null;
  }
  return uri;
}

/// Builds an HTTP crash transport from an explicit endpoint.
///
/// Returns null when the endpoint is blank or is not an absolute http(s) URL.
/// Production deployments should use HTTPS. The caller keeps the token optional;
/// the report body never contains it.
CrashReportTransport? buildCrashReportTransport({
  required String endpoint,
  String Function()? token,
  HttpClient? client,
}) {
  final uri = parseCrashEndpoint(endpoint);
  if (uri == null) return null;
  final transport = HttpCrashReportTransport(
    endpoint: uri,
    token: token,
    client: client,
  );
  return transport.send;
}

const int maxCrashPolicyBytes = 4096;

/// Fetches the school policy for crash reporting.
///
/// Returns true or false when the server answers with a JSON `allowed` boolean.
/// Returns null on any network, status or format problem, so the caller keeps
/// its local build policy. The bearer token stays in the header and the response
/// body is never logged.
Future<bool?> fetchCrashReportPolicy({
  required Uri endpoint,
  String Function()? token,
  HttpClient? client,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final ownClient = client == null;
  final http = client ?? HttpClient();
  try {
    final request = await http.getUrl(endpoint).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final value = (token?.call() ?? '').trim();
    if (value.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $value');
    }
    final response = await request.close().timeout(timeout);
    final bytes = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      if (bytes.length + chunk.length > maxCrashPolicyBytes) return null;
      bytes.addAll(chunk);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) return null;
    final allowed = decoded['allowed'];
    return allowed is bool ? allowed : null;
  } catch (_) {
    return null;
  } finally {
    if (ownClient) http.close(force: true);
  }
}

/// Records every crash locally and sends only when consent, school policy and
/// a transport all allow it.
///
/// A crash record is always appended to [CrashLog] first. If sending is
/// allowed and succeeds, a visible `sent` entry is appended. Transport errors
/// are caught and logged as `sendFailed` without throwing.
class CrashReportService {
  CrashReportService({
    required CrashReportConsentStore consentStore,
    required CrashLog log,
    required String buildId,
    required bool schoolPolicyAllows,
    Future<void>? schoolPolicyReady,
    CrashReportTransport? transport,
  }) : _consentStore = consentStore,
       _log = log,
       _buildId = buildId,
       _schoolPolicyAllows = schoolPolicyAllows,
       _schoolPolicyReady = schoolPolicyReady ?? Future<void>.value(),
       _transport = transport;

  final CrashReportConsentStore _consentStore;
  final CrashLog _log;
  final String _buildId;
  bool _schoolPolicyAllows;
  final Future<void> _schoolPolicyReady;
  final CrashReportTransport? _transport;

  /// True when the build and any fetched school policy allow sending.
  bool get schoolPolicyAllows => _schoolPolicyAllows;

  /// Updates the school policy at runtime. A fetched false value turns sending
  /// off without a restart; true never overrides a build flag set to false.
  set schoolPolicyAllows(bool value) {
    _schoolPolicyAllows = _schoolPolicyAllows && value;
  }

  CrashLogEntry _entry(
    CrashLogKind kind,
    RedactedCrashReport report, {
    String? reason,
    int? durationMs,
  }) => CrashLogEntry(
    kind: kind,
    buildId: report.buildId,
    errorType: report.errorType,
    stackTrace: report.stackTrace,
    reason: reason,
    durationMs: durationMs,
  );

  Future<void> recordCrash(CrashEvent event) async {
    final report = redactCrashReport(event: event, buildId: _buildId);
    await _log.append(_entry(CrashLogKind.crash, report));
    final transport = _transport;
    if (transport == null) return;
    // Wait for the startup school policy fetch before deciding to upload. A
    // crash during startup must not bypass a school opt-out; the local log is
    // already written above.
    await _schoolPolicyReady;
    if (!_schoolPolicyAllows) return;
    CrashConsentState consent;
    try {
      consent = _consentStore.read();
    } catch (_) {
      return;
    }
    if (consent != CrashConsentState.granted) return;
    final stopwatch = Stopwatch()..start();
    try {
      await transport(report);
      stopwatch.stop();
      await _log.append(
        _entry(
          CrashLogKind.sent,
          report,
          durationMs: stopwatch.elapsedMilliseconds,
        ),
      );
    } catch (_) {
      stopwatch.stop();
      await _log.append(
        _entry(
          CrashLogKind.sendFailed,
          report,
          reason: 'transport_failed',
          durationMs: stopwatch.elapsedMilliseconds,
        ),
      );
    }
  }
}
