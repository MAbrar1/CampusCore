import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'about_models.dart';
import '../secure_token_storage.dart';

typedef ExternalLinkLauncher = Future<void> Function(Uri uri);
typedef ClipboardWriter = Future<void> Function(String text);

/// Opens an external support or privacy link with the host operating system.
/// Only http and https links are accepted, so a malformed or local-file URI is
/// refused before a host launcher runs.
Future<void> launchExternalUri(Uri uri) async {
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    throw ArgumentError.value(
      uri.scheme,
      'uri',
      'only http and https links can open',
    );
  }
  final String executable;
  final List<String> arguments;
  switch (Platform.operatingSystem) {
    case 'windows':
      executable = 'cmd.exe';
      arguments = <String>['/c', 'start', '', uri.toString()];
    case 'macos':
      executable = 'open';
      arguments = <String>[uri.toString()];
    case 'linux':
      executable = 'xdg-open';
      arguments = <String>[uri.toString()];
    default:
      throw UnsupportedError(
        'no URI launcher for ${Platform.operatingSystem}',
      );
  }
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    throw StateError('launcher exited ${result.exitCode}');
  }
}

/// Thrown when a live source cannot answer. The repository degrades honestly.
class AboutSourceException implements Exception {
  const AboutSourceException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'AboutSourceException($code): $message';
}

abstract interface class TrialStatusSource {
  Future<AboutTrialInfo> fetch();
}

abstract interface class UpdateStatusSource {
  Future<AboutUpdateInfo> check(AppBuildInfo build);
}

abstract interface class WorkspaceHealthSource {
  Future<AboutWorkspaceHealthInfo> probe();
}

abstract interface class AboutCache {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class MemoryAboutCache implements AboutCache {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

/// Stores the last good trial state so the About dialog still shows it offline.
class KeyValueAboutCache implements AboutCache {
  KeyValueAboutCache(this._store);
  final SecureKeyValueStore _store;

  @override
  Future<String?> read(String key) => _store.read(key);

  @override
  Future<void> write(String key, String value) => _store.write(key, value);
}

/// Real tenant trial state from GET /v1/trial/state.
class HttpTrialStatusSource implements TrialStatusSource {
  HttpTrialStatusSource({
    required this.baseUrl,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String Function() _token;
  final HttpClient _client;
  final Duration timeout;

  @override
  Future<AboutTrialInfo> fetch() async {
    try {
      final uri = baseUrl.resolve('/v1/trial/state');
      final request = await _client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final token = _token().trim();
      if (token.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == 404) {
        throw const AboutSourceException(
          'not_provisioned',
          'No trial is provisioned for this school.',
        );
      }
      if (response.statusCode >= 400) {
        throw AboutSourceException(
          response.statusCode == 401 || response.statusCode == 403
              ? 'denied'
              : 'request_failed',
          'Trial state could not be read.',
        );
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const AboutSourceException('bad_response', 'Trial state is unreadable.');
      }
      final trial = AboutTrialInfo.fromJson(Map<String, Object?>.from(decoded));
      if (trial == null) {
        throw const AboutSourceException('bad_response', 'Trial state is unreadable.');
      }
      return trial;
    } on AboutSourceException {
      rethrow;
    } on TimeoutException {
      throw const AboutSourceException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const AboutSourceException('offline', 'This device is offline.');
    } on HttpException {
      throw const AboutSourceException('offline', 'The connection failed.');
    } on FormatException {
      throw const AboutSourceException('bad_response', 'Trial state is unreadable.');
    }
  }
}

/// Real update status from the signed release manifest endpoint.
class HttpUpdateStatusSource implements UpdateStatusSource {
  HttpUpdateStatusSource({
    required this.baseUrl,
    this.tenantId = '',
    HttpClient? client,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? HttpClient();

  final Uri baseUrl;
  final String tenantId;
  final HttpClient _client;
  final Duration timeout;

  @override
  Future<AboutUpdateInfo> check(AppBuildInfo build) async {
    final channel = build.channel.trim().isEmpty ? 'stable' : build.channel.trim();
    final query = <String, String>{
      'component': 'desktop',
      'channel': channel,
      if (tenantId.trim().isNotEmpty) 'tenantId': tenantId.trim(),
    };
    try {
      final uri = baseUrl
          .resolve('/v1/releases/manifest')
          .replace(queryParameters: query);
      final request = await _client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == 404) {
        return AboutUpdateInfo(
          status: AboutUpdateStatus.unknown,
          currentVersion: build.version,
          channel: channel,
          detail: 'No published release found for $channel.',
        );
      }
      if (response.statusCode >= 400) {
        return AboutUpdateInfo(
          status: AboutUpdateStatus.unknown,
          currentVersion: build.version,
          channel: channel,
          detail: 'Update status could not be read.',
        );
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        return AboutUpdateInfo(
          status: AboutUpdateStatus.unknown,
          currentVersion: build.version,
          channel: channel,
        );
      }
      final latest = '${decoded['version'] ?? ''}'.trim();
      if (latest.isEmpty) {
        return AboutUpdateInfo(
          status: AboutUpdateStatus.unknown,
          currentVersion: build.version,
          channel: channel,
        );
      }
      final newer = compareVersions(latest, build.version) > 0;
      return AboutUpdateInfo(
        status: newer
            ? AboutUpdateStatus.updateAvailable
            : AboutUpdateStatus.upToDate,
        currentVersion: build.version,
        latestVersion: latest,
        channel: channel,
      );
    } on TimeoutException {
      return _offline(build, channel);
    } on SocketException {
      return _offline(build, channel);
    } on HttpException {
      return _offline(build, channel);
    } on FormatException {
      return AboutUpdateInfo(
        status: AboutUpdateStatus.unknown,
        currentVersion: build.version,
        channel: channel,
      );
    }
  }

  AboutUpdateInfo _offline(AppBuildInfo build, String channel) =>
      AboutUpdateInfo(
        status: AboutUpdateStatus.offline,
        currentVersion: build.version,
        channel: channel,
      );
}

/// Compares numeric dotted versions. A pre-release suffix sorts before its base.
int compareVersions(String a, String b) {
  List<int> parts(String value) {
    final base = value.trim().split('-').first.split('+').first;
    return base
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }

  String preRelease(String value) {
    final trimmed = value.trim().split('+').first;
    final index = trimmed.indexOf('-');
    return index < 0 ? '' : trimmed.substring(index + 1);
  }

  final left = parts(a);
  final right = parts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final x = i < left.length ? left[i] : 0;
    final y = i < right.length ? right[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  final leftPre = preRelease(a);
  final rightPre = preRelease(b);
  if (leftPre == rightPre) return 0;
  if (leftPre.isEmpty) return 1;
  if (rightPre.isEmpty) return -1;
  return leftPre.compareTo(rightPre);
}

/// Probes the local encrypted workspace: database answer, outbox and last sync.
class DatabaseWorkspaceHealthSource implements WorkspaceHealthSource {
  DatabaseWorkspaceHealthSource({
    required List<Map<String, Object?>> Function(
      String sql, [
      List<Object?> parameters,
    ]) select,
  }) : _select = select;

  final List<Map<String, Object?>> Function(String sql,
      [List<Object?> parameters]) _select;

  @override
  Future<AboutWorkspaceHealthInfo> probe() async {
    try {
      final check = _select('PRAGMA quick_check');
      final verdict = check.isEmpty
          ? ''
          : '${check.first.values.first ?? ''}'.trim().toLowerCase();
      if (verdict != 'ok') {
        return AboutWorkspaceHealthInfo(
          level: AboutWorkspaceHealth.degraded,
          databaseOk: false,
          detail: 'Database check said ${verdict.isEmpty ? 'nothing' : verdict}',
        );
      }
      var pending = 0;
      try {
        final rows = _select(
          "SELECT COUNT(*) AS n FROM outbox WHERE state IN ('pending','in_flight','needs_approval','conflict')",
        );
        pending = int.tryParse('${rows.first['n'] ?? 0}') ?? 0;
      } catch (_) {
        pending = 0;
      }
      DateTime? lastSync;
      try {
        final rows = _select('SELECT MAX(updated_at) AS at FROM sync_cursors');
        if (rows.isNotEmpty) {
          lastSync = DateTime.tryParse('${rows.first['at'] ?? ''}')?.toUtc();
        }
      } catch (_) {
        lastSync = null;
      }
      return AboutWorkspaceHealthInfo(
        level: AboutWorkspaceHealth.healthy,
        databaseOk: true,
        pendingOutbox: pending,
        lastSyncAt: lastSync,
      );
    } catch (_) {
      return AboutWorkspaceHealthInfo(
        level: AboutWorkspaceHealth.unavailable,
        databaseOk: false,
        detail: 'Workspace health could not be checked.',
      );
    }
  }
}

/// Combines real trial, update and workspace health sources for the About dialog.
///
/// Each source degrades separately: a failed trial read falls back to the last
/// saved state, an offline update check says so, and health never blocks the
/// dialog. The dialog therefore works offline.
class AboutInfoRepository {
  AboutInfoRepository({
    AppBuildInfo? build,
    required TrialStatusSource trialSource,
    required UpdateStatusSource updateSource,
    required WorkspaceHealthSource healthSource,
    AboutCache? cache,
    Uri? supportUri,
    Uri? privacyUri,
  })  : build = build ?? const AppBuildInfo(),
        _trialSource = trialSource,
        _updateSource = updateSource,
        _healthSource = healthSource,
        _cache = cache ?? MemoryAboutCache(),
        _supportUri = supportUri,
        _privacyUri = privacyUri;

  factory AboutInfoRepository.offline({
    AppBuildInfo? build,
    WorkspaceHealthSource? healthSource,
  }) {
    return AboutInfoRepository(
      build: build,
      trialSource: _UnavailableTrialSource(),
      updateSource: _OfflineUpdateSource(),
      healthSource: healthSource ?? _UnavailableHealthSource(),
    );
  }

  final AppBuildInfo build;
  final TrialStatusSource _trialSource;
  final UpdateStatusSource _updateSource;
  final WorkspaceHealthSource _healthSource;
  final AboutCache _cache;
  final Uri? _supportUri;
  final Uri? _privacyUri;

  static const String _trialCacheKey = 'campuscore.about.trial.v1';

  Future<AboutInfo> load() async {
    AboutTrialInfo? trial;
    var trialReason = '';
    try {
      trial = await _trialSource.fetch();
      await _cache.write(_trialCacheKey, jsonEncode(trial.toJson()));
    } on AboutSourceException catch (error) {
      trialReason = error.message;
      trial = await _readCachedTrial();
      if (trial != null) {
        trialReason = '';
      }
    } catch (_) {
      trial = await _readCachedTrial();
      trialReason = trial == null ? 'Trial state unavailable' : '';
    }

    AboutUpdateInfo update;
    try {
      update = await _updateSource.check(build);
    } catch (_) {
      update = AboutUpdateInfo(
        status: AboutUpdateStatus.offline,
        currentVersion: build.version,
        channel: build.channel,
      );
    }

    AboutWorkspaceHealthInfo health;
    try {
      health = await _healthSource.probe();
    } catch (_) {
      health = AboutWorkspaceHealthInfo.unavailableDefault;
    }

    return AboutInfo(
      build: build,
      trial: trial,
      update: update,
      health: health,
      trialUnavailableReason: trialReason,
      supportUri: _supportUri ?? AboutInfo.defaultSupportUri,
      privacyUri: _privacyUri ?? AboutInfo.defaultPrivacyUri,
    );
  }

  Future<AboutTrialInfo?> _readCachedTrial() async {
    try {
      final raw = await _cache.read(_trialCacheKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AboutTrialInfo.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      return null;
    }
  }
}

class _UnavailableTrialSource implements TrialStatusSource {
  @override
  Future<AboutTrialInfo> fetch() async {
    throw const AboutSourceException(
      'unavailable',
      'Trial state needs a connected workspace.',
    );
  }
}

class _OfflineUpdateSource implements UpdateStatusSource {
  @override
  Future<AboutUpdateInfo> check(AppBuildInfo build) async => AboutUpdateInfo(
        status: AboutUpdateStatus.offline,
        currentVersion: build.version,
        channel: build.channel,
      );
}

class _UnavailableHealthSource implements WorkspaceHealthSource {
  @override
  Future<AboutWorkspaceHealthInfo> probe() async =>
      AboutWorkspaceHealthInfo.unavailableDefault;
}
