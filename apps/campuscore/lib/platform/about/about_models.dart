import 'package:flutter/foundation.dart';

/// Version, build, channel and licence shown by the About dialog (AP-04).
@immutable
class AppBuildInfo {
  const AppBuildInfo({
    this.appName = 'CampusCore',
    this.version = '9.0.0',
    this.build = '1',
    this.channel = defaultChannel,
    this.licence = 'CampusCore commercial licence',
  });

  static const String defaultChannel =
      String.fromEnvironment('CAMPUSCORE_CHANNEL', defaultValue: 'stable');

  final String appName;
  final String version;
  final String build;
  final String channel;
  final String licence;

  String get versionLabel => '$appName $version (build $build)';
}

/// Canonical trial states from docs/architecture/TRIAL_AND_LICENSING.md.
enum AboutTrialState {
  invited,
  active,
  expiring,
  paused,
  grace,
  locked,
  revoked,
  converted,
  purgeScheduled,
  purged,
}

AboutTrialState aboutTrialStateFromWire(String raw) {
  final normalized = raw.trim().toLowerCase().replaceAll('_', '');
  for (final state in AboutTrialState.values) {
    if (state.name.toLowerCase() == normalized) return state;
  }
  return AboutTrialState.invited;
}

String aboutTrialStateWire(AboutTrialState state) {
  if (state == AboutTrialState.purgeScheduled) return 'purge_scheduled';
  return state.name;
}

String aboutTrialStateLabel(AboutTrialState state) {
  switch (state) {
    case AboutTrialState.invited:
      return 'Invited';
    case AboutTrialState.active:
      return 'Active';
    case AboutTrialState.expiring:
      return 'Expiring soon';
    case AboutTrialState.paused:
      return 'Paused';
    case AboutTrialState.grace:
      return 'Grace period';
    case AboutTrialState.locked:
      return 'Locked';
    case AboutTrialState.revoked:
      return 'Revoked';
    case AboutTrialState.converted:
      return 'Converted to paid';
    case AboutTrialState.purgeScheduled:
      return 'Purge scheduled';
    case AboutTrialState.purged:
      return 'Purged';
  }
}

@immutable
class AboutTrialInfo {
  const AboutTrialInfo({
    required this.state,
    required this.mode,
    required this.endsAt,
    required this.graceDays,
    required this.daysLeft,
    required this.version,
  });

  final AboutTrialState state;
  final String mode;
  final DateTime endsAt;
  final int graceDays;
  final int daysLeft;
  final int version;

  String get label {
    if (state == AboutTrialState.converted) return 'Converted to paid';
    if (state == AboutTrialState.purged) return 'Data purged';
    if (state == AboutTrialState.revoked) return 'Revoked';
    if (state == AboutTrialState.paused) return 'Paused';
    if (state == AboutTrialState.locked) return 'Locked';
    if (state == AboutTrialState.grace) {
      return 'Grace period · ${daysLeft <= 0 ? 'ends today' : '$daysLeft day(s) left'}';
    }
    if (daysLeft <= 0) return '${aboutTrialStateLabel(state)} · no days left';
    return '${aboutTrialStateLabel(state)} · $daysLeft day(s) left';
  }

  String get detail {
    return 'Ends ${endsAt.toUtc().toIso8601String().split('T').first} · '
        'grace $graceDays day(s) · ${mode.replaceAll('_', ' ')} · v$version';
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'state': aboutTrialStateWire(state),
        'mode': mode,
        'endsAt': endsAt.toUtc().toIso8601String(),
        'graceDays': graceDays,
        'daysLeft': daysLeft,
        'version': version,
      };

  static AboutTrialInfo? fromJson(Map<String, Object?> raw) {
    final ends = DateTime.tryParse('${raw['endsAt'] ?? ''}');
    if (ends == null) return null;
    return AboutTrialInfo(
      state: aboutTrialStateFromWire('${raw['state'] ?? ''}'),
      mode: '${raw['mode'] ?? 'read_write'}',
      endsAt: ends.toUtc(),
      graceDays: (raw['graceDays'] as num?)?.toInt() ?? 0,
      daysLeft: (raw['daysLeft'] as num?)?.toInt() ?? 0,
      version: (raw['version'] as num?)?.toInt() ?? 0,
    );
  }
}

enum AboutUpdateStatus { upToDate, updateAvailable, offline, unknown }

@immutable
class AboutUpdateInfo {
  const AboutUpdateInfo({
    required this.status,
    required this.currentVersion,
    this.latestVersion,
    this.channel = AppBuildInfo.defaultChannel,
    this.detail = '',
  });

  final AboutUpdateStatus status;
  final String currentVersion;
  final String? latestVersion;
  final String channel;
  final String detail;

  String get label {
    switch (status) {
      case AboutUpdateStatus.upToDate:
        return 'Up to date · $currentVersion on $channel';
      case AboutUpdateStatus.updateAvailable:
        return 'Update available · ${latestVersion ?? 'newer version'} on $channel';
      case AboutUpdateStatus.offline:
        return 'Update check unavailable offline';
      case AboutUpdateStatus.unknown:
        return detail.isEmpty ? 'Update status unknown' : detail;
    }
  }

  static const AboutUpdateInfo unknownDefault = AboutUpdateInfo(
    status: AboutUpdateStatus.unknown,
    currentVersion: '9.0.0',
  );
}

enum AboutWorkspaceHealth { healthy, degraded, unavailable }

@immutable
class AboutWorkspaceHealthInfo {
  const AboutWorkspaceHealthInfo({
    required this.level,
    this.databaseOk = false,
    this.pendingOutbox = 0,
    this.lastSyncAt,
    this.detail = '',
  });

  final AboutWorkspaceHealth level;
  final bool databaseOk;
  final int pendingOutbox;
  final DateTime? lastSyncAt;
  final String detail;

  String get label {
    switch (level) {
      case AboutWorkspaceHealth.healthy:
        final waiting = pendingOutbox == 0
            ? 'no work waiting to sync'
            : '$pendingOutbox item(s) waiting to sync';
        return 'Healthy · database ok · $waiting';
      case AboutWorkspaceHealth.degraded:
        return detail.isEmpty ? 'Degraded' : 'Degraded · $detail';
      case AboutWorkspaceHealth.unavailable:
        return detail.isEmpty
            ? 'Workspace not open on this device'
            : detail;
    }
  }

  static const AboutWorkspaceHealthInfo unavailableDefault =
      AboutWorkspaceHealthInfo(level: AboutWorkspaceHealth.unavailable);
}

/// Everything the About dialog shows. It holds no token, PIN or personal data.
@immutable
class AboutInfo {
  AboutInfo({
    required this.build,
    required this.trial,
    required this.update,
    required this.health,
    Uri? supportUri,
    Uri? privacyUri,
    this.trialUnavailableReason = '',
  })  : supportUri = supportUri ?? defaultSupportUri,
        privacyUri = privacyUri ?? defaultPrivacyUri;

  static final Uri defaultSupportUri = Uri.parse('https://campuscore.app/support');
  static final Uri defaultPrivacyUri = Uri.parse('https://campuscore.app/privacy');

  final AppBuildInfo build;
  final AboutTrialInfo? trial;
  final AboutUpdateInfo update;
  final AboutWorkspaceHealthInfo health;
  final Uri supportUri;
  final Uri privacyUri;
  final String trialUnavailableReason;

  String get trialLabel {
    final value = trial;
    if (value != null) return value.label;
    return trialUnavailableReason.isEmpty
        ? 'Trial state unavailable'
        : trialUnavailableReason;
  }

  String get trialDetail => trial?.detail ?? '';

  /// Copy-to-clipboard system summary with no secrets or personal data.
  String get summaryText => <String>[
        build.versionLabel,
        'Channel: ${build.channel}',
        'Licence: ${build.licence}',
        'Trial: $trialLabel${trialDetail.isEmpty ? '' : ' ($trialDetail)'}',
        'Update: ${update.label}',
        'Workspace: ${health.label}',
        'Support: $supportUri',
        'Privacy: $privacyUri',
      ].join('\n');
}
