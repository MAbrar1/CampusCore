const voidPending = 'pending';
const voidApproved = 'approved';
const voidRejected = 'rejected';

/// The void trail and the server policy that applies to it.
class VoidTrail {
  const VoidTrail({required this.items, this.policy = const VoidPolicy()});

  final List<VoidRequestModel> items;
  final VoidPolicy policy;
}

/// One receipt void request and its decision trail (C-35). The receipt itself
/// is never changed; an approved void points at the mirrored reversal.
class VoidRequestModel {
  const VoidRequestModel({
    required this.id,
    required this.receiptKey,
    required this.receiptReference,
    required this.studentId,
    required this.amountMinor,
    required this.currency,
    required this.reason,
    required this.requestedBy,
    required this.requestedAt,
    this.state = voidPending,
    this.decidedBy = '',
    this.decisionReason = '',
    this.decidedAt,
    this.reversalReference = '',
  });

  final String id;
  final String receiptKey;
  final String receiptReference;
  final String studentId;
  final int amountMinor;
  final String currency;
  final String reason;
  final String requestedBy;
  final DateTime requestedAt;
  final String state;
  final String decidedBy;
  final String decisionReason;
  final DateTime? decidedAt;
  final String reversalReference;

  bool get isPending => state == voidPending;
  bool get isApproved => state == voidApproved;
  bool get isRejected => state == voidRejected;

  VoidRequestModel copyWith({
    String? state,
    String? decidedBy,
    String? decisionReason,
    DateTime? decidedAt,
    String? reversalReference,
  }) =>
      VoidRequestModel(
        id: id,
        receiptKey: receiptKey,
        receiptReference: receiptReference,
        studentId: studentId,
        amountMinor: amountMinor,
        currency: currency,
        reason: reason,
        requestedBy: requestedBy,
        requestedAt: requestedAt,
        state: state ?? this.state,
        decidedBy: decidedBy ?? this.decidedBy,
        decisionReason: decisionReason ?? this.decisionReason,
        decidedAt: decidedAt ?? this.decidedAt,
        reversalReference: reversalReference ?? this.reversalReference,
      );
}

/// Server policy for void approvals. [ownerApprovalOnly] restricts approval to
/// the Owner or Super Admin; [flagThreshold] approved voids by one user in
/// [windowDays] raise the anomaly flag.
class VoidPolicy {
  const VoidPolicy({
    this.ownerApprovalOnly = false,
    this.flagThreshold = 3,
    this.windowDays = 30,
  });

  final bool ownerApprovalOnly;
  final int flagThreshold;
  final int windowDays;
}

class VoidApproverIdentity {
  const VoidApproverIdentity({
    required this.userId,
    this.roles = const <String>[],
    this.platformSuperAdmin = false,
  });

  final String userId;
  final List<String> roles;
  final bool platformSuperAdmin;
}

bool isOwnerOrSuperAdmin(VoidApproverIdentity approver) {
  if (approver.platformSuperAdmin) return true;
  for (final raw in approver.roles) {
    switch (raw.trim().toLowerCase()) {
      case 'owner':
      case 'tenant_owner':
      case 'tenant_admin':
      case 'super_admin':
        return true;
    }
  }
  return false;
}

/// The UI check mirrors the server rule. The server still decides.
bool canApproveVoid(
  VoidPolicy policy,
  VoidRequestModel request,
  VoidApproverIdentity approver,
) =>
    voidApprovalHint(policy, request, approver) == null;

/// Why this person cannot decide this request, or null when the UI may offer
/// the approve and reject actions. The server still decides.
String? voidApprovalHint(
  VoidPolicy policy,
  VoidRequestModel request,
  VoidApproverIdentity approver,
) {
  if (!request.isPending) return null;
  if (approver.userId.isEmpty) return 'Sign in as an approver to decide this request.';
  if (approver.userId == request.requestedBy) {
    return 'Another person must approve this request.';
  }
  if (policy.ownerApprovalOnly && !isOwnerOrSuperAdmin(approver)) {
    return 'Only the Owner or Super Admin may approve this request.';
  }
  return null;
}

class VoidUserCount {
  const VoidUserCount({
    required this.userId,
    required this.count,
    required this.approvedCount,
    required this.flagged,
  });

  final String userId;
  final int count;
  final int approvedCount;
  final bool flagged;
}

class VoidReasonCount {
  const VoidReasonCount({required this.reason, required this.count});

  final String reason;
  final int count;
}

class VoidReportData {
  const VoidReportData({
    required this.total,
    required this.pending,
    required this.approved,
    required this.rejected,
    required this.voidedMinor,
    required this.byUser,
    required this.byReason,
    required this.flaggedUsers,
  });

  final int total;
  final int pending;
  final int approved;
  final int rejected;
  final int voidedMinor;
  final List<VoidUserCount> byUser;
  final List<VoidReasonCount> byReason;
  final List<String> flaggedUsers;
}

VoidReportData buildVoidReport(
  List<VoidRequestModel> requests, {
  DateTime? now,
  VoidPolicy policy = const VoidPolicy(),
}) {
  final at = (now ?? DateTime.now()).toUtc();
  final since = at.subtract(Duration(days: policy.windowDays));
  final users = <String, List<VoidRequestModel>>{};
  final reasons = <String, int>{};
  var pending = 0, approved = 0, rejected = 0;
  var voidedMinor = 0;
  for (final request in requests) {
    if (request.isPending) pending++;
    if (request.isRejected) rejected++;
    if (request.isApproved) {
      approved++;
      voidedMinor += request.amountMinor.abs();
    }
    if (request.requestedBy.isNotEmpty) {
      (users[request.requestedBy] ??= <VoidRequestModel>[]).add(request);
    }
    final reason = request.reason.trim();
    if (reason.isNotEmpty) reasons[reason] = (reasons[reason] ?? 0) + 1;
  }
  final byUser = <VoidUserCount>[];
  final flagged = <String>[];
  final userIds = users.keys.toList()..sort();
  for (final id in userIds) {
    final rows = users[id]!;
    var approvedInWindow = 0;
    for (final row in rows) {
      final decided = row.decidedAt;
      if (row.isApproved &&
          decided != null &&
          !decided.toUtc().isBefore(since) &&
          !decided.toUtc().isAfter(at)) {
        approvedInWindow++;
      }
    }
    final isFlagged = approvedInWindow >= policy.flagThreshold;
    if (isFlagged) flagged.add(id);
    byUser.add(VoidUserCount(
      userId: id,
      count: rows.length,
      approvedCount: approvedInWindow,
      flagged: isFlagged,
    ));
  }
  final byReason = [
    for (final entry in reasons.entries) VoidReasonCount(reason: entry.key, count: entry.value),
  ]..sort((a, b) => a.count != b.count ? b.count.compareTo(a.count) : a.reason.compareTo(b.reason));
  return VoidReportData(
    total: requests.length,
    pending: pending,
    approved: approved,
    rejected: rejected,
    voidedMinor: voidedMinor,
    byUser: byUser,
    byReason: byReason,
    flaggedUsers: flagged,
  );
}
