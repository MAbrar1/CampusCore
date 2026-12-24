/// Models for Student 360 and family records (DAY-01, B-01 to B-04).
///
/// The legal name is the stored identity. The call name and Urdu name are
/// display choices, so changing the display rule never changes the legal name.
library;

enum DisplayNameRule { legal, call, urdu }

enum GuardianChangeKind { pickup, contact, medical, results, fees }

enum IdentityChangeState { pending, approved, rejected }

class GuardianRights {
  const GuardianRights({
    this.fees = false,
    this.results = false,
    this.pickup = false,
    this.emergencyCall = false,
    this.custody = false,
    this.medical = false,
    this.consent = false,
    this.notes = '',
  });

  final bool fees;
  final bool results;
  final bool pickup;
  final bool emergencyCall;
  final bool custody;
  final bool medical;
  final bool consent;
  final String notes;

  /// Mirrors the server rights matrix. Pickup also needs custody; contact
  /// needs emergency-call and consent rights.
  bool canApprove(GuardianChangeKind kind) => switch (kind) {
        GuardianChangeKind.pickup => pickup && custody,
        GuardianChangeKind.contact => emergencyCall && consent,
        GuardianChangeKind.medical => medical || custody,
        GuardianChangeKind.results => results,
        GuardianChangeKind.fees => fees,
      };
}

class Guardian {
  const Guardian({
    required this.id,
    required this.displayName,
    required this.relationship,
    required this.rights,
    this.phoneE164 = '',
    this.isPrimary = false,
  });

  final String id;
  final String displayName;
  final String phoneE164;
  final String relationship;
  final bool isPrimary;
  final GuardianRights rights;
}

class StudentRecord {
  const StudentRecord({
    required this.id,
    required this.admissionNumber,
    required this.legalName,
    required this.profileRevision,
    this.callName = '',
    this.urduName = '',
    this.academicYear = '',
    this.classLabel = '',
    this.sectionLabel = '',
    this.rollNumber = '',
    this.status = 'active',
    this.guardians = const <Guardian>[],
  });

  final String id;
  final String admissionNumber;
  final String legalName;
  final String callName;
  final String urduName;
  final String academicYear;
  final String classLabel;
  final String sectionLabel;
  final String rollNumber;
  final String status;
  final int profileRevision;
  final List<Guardian> guardians;

  /// The name a report or card prints. It falls back to the legal name when the
  /// chosen name is empty.
  String displayName(DisplayNameRule rule) {
    switch (rule) {
      case DisplayNameRule.call:
        if (callName.trim().isNotEmpty) return callName.trim();
      case DisplayNameRule.urdu:
        if (urduName.trim().isNotEmpty) return urduName.trim();
      case DisplayNameRule.legal:
        break;
    }
    return legalName.trim();
  }
}

class IdentityChangeRequest {
  const IdentityChangeRequest({
    required this.id,
    required this.studentId,
    required this.baseRevision,
    required this.reason,
    required this.requestedBy,
    required this.requestedAt,
    this.proposedLegalName,
    this.proposedCallName,
    this.proposedUrduName,
    this.state = IdentityChangeState.pending,
    this.decidedBy = '',
    this.decisionReason = '',
    this.decidedAt,
  });

  final String id;
  final String studentId;
  final int baseRevision;
  final String? proposedLegalName;
  final String? proposedCallName;
  final String? proposedUrduName;
  final String reason;
  final String requestedBy;
  final DateTime requestedAt;
  final IdentityChangeState state;
  final String decidedBy;
  final String decisionReason;
  final DateTime? decidedAt;

  bool get isPending => state == IdentityChangeState.pending;

  List<String> get proposedSummary => <String>[
        if (proposedLegalName != null) 'Legal: $proposedLegalName',
        if (proposedCallName != null) 'Call: $proposedCallName',
        if (proposedUrduName != null) 'Urdu: $proposedUrduName',
      ];
}

/// Raised when two devices edit the same identity revision, or when a review is
/// already waiting. The first edit is never silently merged or overwritten.
class StudentConflictException implements Exception {
  const StudentConflictException(this.message, {this.pendingRequestId = ''});

  final String message;
  final String pendingRequestId;

  @override
  String toString() => 'StudentConflictException: $message';
}

class StudentRepositoryException implements Exception {
  const StudentRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'StudentRepositoryException($code): $message';
}
