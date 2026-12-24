/// Models for staff records and leave (FAM-07: J-01, J-02, J-07).
library;

String _text(Object? value) => value == null ? '' : '$value';
List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];
int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

class StaffProfile {
  const StaffProfile({
    required this.id,
    required this.employeeNumber,
    required this.legalName,
    this.department = '',
    this.designation = '',
    this.employmentStatus = 'active',
    this.contractEndDate = '',
    this.phone = '',
  });

  factory StaffProfile.fromJson(Map<String, Object?> json) => StaffProfile(
        id: _text(json['id']),
        employeeNumber: _text(json['employeeNumber']),
        legalName: _text(json['legalName']),
        department: _text(json['department']),
        designation: _text(json['designation']),
        employmentStatus: _text(json['employmentStatus']),
        contractEndDate: _text(json['contractEndDate']),
        phone: _text(json['phone']),
      );

  final String id;
  final String employeeNumber;
  final String legalName;
  final String department;
  final String designation;
  final String employmentStatus;
  final String contractEndDate;
  final String phone;
}

class StaffDocument {
  const StaffDocument({
    required this.id,
    required this.staffId,
    required this.kind,
    required this.label,
  });

  factory StaffDocument.fromJson(Map<String, Object?> json) => StaffDocument(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        kind: _text(json['kind']),
        label: _text(json['label']),
      );

  final String id;
  final String staffId;
  final String kind;
  final String label;
}

class StaffAttendance {
  const StaffAttendance({
    required this.id,
    required this.staffId,
    required this.date,
    this.method = '',
    this.status = '',
  });

  factory StaffAttendance.fromJson(Map<String, Object?> json) => StaffAttendance(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        date: _text(json['date']),
        method: _text(json['method']),
        status: _text(json['status']),
      );

  final String id;
  final String staffId;
  final String date;
  final String method;
  final String status;
}

class StaffLeave {
  const StaffLeave({
    required this.id,
    required this.staffId,
    required this.leaveType,
    required this.fromDate,
    required this.toDate,
    required this.days,
    this.status = 'pending',
    this.reason = '',
  });

  factory StaffLeave.fromJson(Map<String, Object?> json) => StaffLeave(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        leaveType: _text(json['leaveType']),
        fromDate: _text(json['fromDate']),
        toDate: _text(json['toDate']),
        days: _int(json['days']),
        status: _text(json['status']),
        reason: _text(json['reason']),
      );

  final String id;
  final String staffId;
  final String leaveType;
  final String fromDate;
  final String toDate;
  final int days;
  final String status;
  final String reason;
}

class StaffBalance {
  const StaffBalance({
    required this.staffId,
    required this.leaveType,
    required this.entitlement,
    required this.used,
    required this.remaining,
  });

  factory StaffBalance.fromJson(Map<String, Object?> json) => StaffBalance(
        staffId: _text(json['staffId']),
        leaveType: _text(json['leaveType']),
        entitlement: _int(json['entitlement']),
        used: _int(json['used']),
        remaining: _int(json['remaining']),
      );

  final String staffId;
  final String leaveType;
  final int entitlement;
  final int used;
  final int remaining;
}

class StaffSubstitution {
  const StaffSubstitution({
    required this.id,
    required this.staffId,
    required this.date,
    this.note = '',
  });

  factory StaffSubstitution.fromJson(Map<String, Object?> json) => StaffSubstitution(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        date: _text(json['date']),
        note: _text(json['note']),
      );

  final String id;
  final String staffId;
  final String date;
  final String note;
}

class StaffRequest {
  const StaffRequest({
    required this.id,
    required this.staffId,
    required this.kind,
    this.status = 'pending',
    this.note = '',
    this.template = '',
  });

  factory StaffRequest.fromJson(Map<String, Object?> json) => StaffRequest(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        kind: _text(json['kind']),
        status: _text(json['status']),
        note: _text(json['note']),
        template: _text(json['template']),
      );

  final String id;
  final String staffId;
  final String kind;
  final String status;
  final String note;
  final String template;
}

class StaffContractAlert {
  const StaffContractAlert({
    required this.staffId,
    required this.employeeNumber,
    required this.legalName,
    required this.contractEndDate,
    required this.daysLeft,
  });

  factory StaffContractAlert.fromJson(Map<String, Object?> json) => StaffContractAlert(
        staffId: _text(json['staffId']),
        employeeNumber: _text(json['employeeNumber']),
        legalName: _text(json['legalName']),
        contractEndDate: _text(json['contractEndDate']),
        daysLeft: _int(json['daysLeft']),
      );

  final String staffId;
  final String employeeNumber;
  final String legalName;
  final String contractEndDate;
  final int daysLeft;
}

class StaffOverview {
  const StaffOverview({
    this.profiles = const <StaffProfile>[],
    this.documents = const <StaffDocument>[],
    this.attendance = const <StaffAttendance>[],
    this.leaves = const <StaffLeave>[],
    this.balances = const <StaffBalance>[],
    this.requests = const <StaffRequest>[],
    this.substitutions = const <StaffSubstitution>[],
    this.contractAlerts = const <StaffContractAlert>[],
  });

  final List<StaffProfile> profiles;
  final List<StaffDocument> documents;
  final List<StaffAttendance> attendance;
  final List<StaffLeave> leaves;
  final List<StaffBalance> balances;
  final List<StaffRequest> requests;
  final List<StaffSubstitution> substitutions;
  final List<StaffContractAlert> contractAlerts;

  factory StaffOverview.fromJson(Map<String, Object?> json) => StaffOverview(
        profiles: [for (final item in _maps(json['profiles'])) StaffProfile.fromJson(item)],
        documents: [for (final item in _maps(json['documents'])) StaffDocument.fromJson(item)],
        attendance: [for (final item in _maps(json['attendance'])) StaffAttendance.fromJson(item)],
        leaves: [for (final item in _maps(json['leaves'])) StaffLeave.fromJson(item)],
        balances: [for (final item in _maps(json['balances'])) StaffBalance.fromJson(item)],
        requests: [for (final item in _maps(json['requests'])) StaffRequest.fromJson(item)],
        substitutions: [for (final item in _maps(json['substitutions'])) StaffSubstitution.fromJson(item)],
        contractAlerts: [for (final item in _maps(json['contractAlerts'])) StaffContractAlert.fromJson(item)],
      );
}
