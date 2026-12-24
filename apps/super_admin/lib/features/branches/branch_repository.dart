import 'dart:async';

/// Thrown when the caller is not allowed to manage branches.
class BranchAccessDeniedException implements Exception {
  const BranchAccessDeniedException([
    this.message = 'A platform operator role is required.',
  ]);

  final String message;

  @override
  String toString() => 'BranchAccessDeniedException: $message';
}

/// Thrown when the tenant entitlement allows no further branch.
class BranchLimitException implements Exception {
  const BranchLimitException(this.message);

  final String message;

  @override
  String toString() => 'BranchLimitException: $message';
}

enum BranchStatus { provisioning, active, retired }

BranchStatus branchStatusFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  for (final status in BranchStatus.values) {
    if (status.name == value) return status;
  }
  return BranchStatus.provisioning;
}

class Branch {
  const Branch({
    required this.id,
    required this.tenantId,
    required this.code,
    required this.name,
    required this.timezoneId,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String tenantId;
  final String code;
  final String name;
  final String timezoneId;
  final BranchStatus status;
  final DateTime createdAt;

  bool get isArchived => status == BranchStatus.retired;
}

enum BranchRequestState { pending, approved, rejected, withdrawn }

BranchRequestState branchRequestStateFromWire(String raw) {
  final value = raw.trim().toLowerCase();
  for (final state in BranchRequestState.values) {
    if (state.name == value) return state;
  }
  return BranchRequestState.pending;
}

class BranchRequest {
  const BranchRequest({
    required this.id,
    required this.tenantId,
    required this.requestedBy,
    required this.name,
    required this.timezoneId,
    required this.rationale,
    required this.state,
    required this.requestedAt,
    this.decisionReason,
  });

  final String id;
  final String tenantId;
  final String requestedBy;
  final String name;
  final String timezoneId;
  final String rationale;
  final BranchRequestState state;
  final DateTime requestedAt;
  final String? decisionReason;
}

/// The outcome of a platform decision: the request plus the branch created on approval.
class BranchDecision {
  const BranchDecision({required this.request, this.branch});

  final BranchRequest request;
  final Branch? branch;
}

abstract interface class BranchRepository {
  Future<List<Branch>> listBranches(String tenantId);

  Future<Branch> provision({
    required String tenantId,
    required String code,
    required String name,
    required String timezoneId,
  });

  Future<Branch> retire({required String tenantId, required String branchId});

  Future<List<BranchRequest>> listRequests({
    String? tenantId,
    BranchRequestState? state,
  });

  Future<BranchDecision> decide({
    required String requestId,
    required bool approve,
    required String reason,
  });
}
