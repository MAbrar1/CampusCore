import 'dart:async';

/// Thrown when the caller may not manage releases.
class ReleaseAccessDeniedException implements Exception {
  const ReleaseAccessDeniedException([
    this.message = 'A platform operator with release permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'ReleaseAccessDeniedException: $message';
}

enum ReleaseChannel { canary, pilot, stable, lts }

ReleaseChannel releaseChannelFromWire(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'canary':
      return ReleaseChannel.canary;
    case 'pilot':
      return ReleaseChannel.pilot;
    case 'lts':
      return ReleaseChannel.lts;
    default:
      return ReleaseChannel.stable;
  }
}

enum ReleaseComponent { desktop, mobile, console, edge, server }

ReleaseComponent releaseComponentFromWire(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'mobile':
      return ReleaseComponent.mobile;
    case 'console':
      return ReleaseComponent.console;
    case 'edge':
      return ReleaseComponent.edge;
    case 'server':
      return ReleaseComponent.server;
    default:
      return ReleaseComponent.desktop;
  }
}

class Release {
  const Release({
    required this.id,
    required this.component,
    required this.version,
    required this.channel,
    required this.artifactSha256,
    required this.signature,
    required this.killed,
    required this.publishedAt,
  });

  final String id;
  final ReleaseComponent component;
  final String version;
  final ReleaseChannel channel;
  final String artifactSha256;
  final String signature;
  final bool killed;
  final DateTime publishedAt;
}

abstract interface class ReleaseRepository {
  Future<List<Release>> list({
    required ReleaseComponent component,
    required ReleaseChannel channel,
  });

  Future<Release> kill({required String releaseId});

  Future<void> setRollout({
    required String releaseId,
    required String tenantId,
    required int percent,
  });
}
