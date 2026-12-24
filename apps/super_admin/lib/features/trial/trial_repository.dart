/// Thrown when the caller may not read or change the trial.
class TrialAccessDeniedException implements Exception {
  const TrialAccessDeniedException([
    this.message = 'A platform operator with trial permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'TrialAccessDeniedException: $message';
}

/// Thrown when the tenant has no trial row yet (the screen offers Start).
class TrialNotFoundException implements Exception {
  const TrialNotFoundException();

  @override
  String toString() => 'TrialNotFoundException';
}

/// Thrown when the transition is not allowed from the current state (409).
class TrialConflictException implements Exception {
  const TrialConflictException(this.message);

  final String message;

  @override
  String toString() => 'TrialConflictException: $message';
}

enum TrialState { invited, active, expiring, paused, grace, locked, revoked, converted, purgeScheduled, purged }

TrialState trialStateFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  if (value == 'purge_scheduled') return TrialState.purgeScheduled;
  for (final state in TrialState.values) {
    if (state.name.toLowerCase() == value.replaceAll('_', '')) return state;
  }
  return TrialState.invited;
}

enum TrialMode { readWrite, readOnly, noAccess }

TrialMode trialModeFromWire(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'read_only':
      return TrialMode.readOnly;
    case 'no_access':
      return TrialMode.noAccess;
    default:
      return TrialMode.readWrite;
  }
}

class TrialEvent {
  const TrialEvent({
    required this.at,
    required this.actor,
    required this.action,
    required this.reason,
    required this.from,
    required this.to,
  });

  final DateTime at;
  final String actor;
  final String action;
  final String reason;
  final TrialState from;
  final TrialState to;
}

/// One trial as the console shows it: state, countdown, allowed actions and history.
class TrialSummary {
  const TrialSummary({
    required this.trialId,
    required this.tenantId,
    required this.state,
    required this.mode,
    required this.endsAt,
    required this.graceDays,
    required this.daysLeft,
    required this.version,
    required this.actions,
    required this.events,
    this.startedAt,
    this.pausedAt,
    this.graceEndsAt,
    this.purgeScheduledAt,
  });

  final String trialId;
  final String tenantId;
  final TrialState state;
  final TrialMode mode;
  final DateTime endsAt;
  final int graceDays;
  final int daysLeft;
  final int version;
  final List<String> actions;
  final List<TrialEvent> events;
  final DateTime? startedAt;
  final DateTime? pausedAt;
  final DateTime? graceEndsAt;
  final DateTime? purgeScheduledAt;

  bool get isTerminal => state == TrialState.converted || state == TrialState.purged;

  String get countdownLabel {
    if (state == TrialState.invited) return 'Not started';
    if (state == TrialState.purged) return 'Data purged';
    if (state == TrialState.converted) return 'Converted to paid';
    if (state == TrialState.revoked) return 'Revoked';
    if (daysLeft <= 0) {
      return state == TrialState.grace ? 'In grace period' : 'No days left';
    }
    return daysLeft == 1 ? '1 day left' : '$daysLeft days left';
  }
}

class TrialChange {
  const TrialChange({
    required this.action,
    required this.reason,
    required this.idempotencyKey,
    this.days,
    this.retentionHours,
    this.exportOffered = false,
  });

  final String action;
  final String reason;
  final String idempotencyKey;
  final int? days;
  final int? retentionHours;
  final bool exportOffered;
}

/// A change plus whether the server recognised the idempotency key and replayed it.
class TrialResult {
  const TrialResult({required this.summary, required this.replayed});

  final TrialSummary summary;
  final bool replayed;
}

abstract interface class TrialRepository {
  Future<TrialSummary> fetch(String tenantId);

  Future<TrialResult> change(String tenantId, TrialChange change);
}
