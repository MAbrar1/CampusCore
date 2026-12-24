/// Parent app models (DAY-04, H-01, H-02, H-03 and H-05).
///
/// One login holds every child linked to the guardian. A session only owns the
/// children the office bound to that guardian, so the UI and repository can
/// refuse any other child id before a request is made.
class ParentChild {
  const ParentChild({
    required this.id,
    required this.legalName,
    this.callName = '',
    required this.classLabel,
    required this.sectionLabel,
    required this.admissionNumber,
  });

  factory ParentChild.fromJson(Map<String, Object?> json) => ParentChild(
        id: '${json['id'] ?? ''}',
        legalName: '${json['legalName'] ?? ''}',
        callName: '${json['callName'] ?? ''}',
        classLabel: '${json['classLabel'] ?? ''}',
        sectionLabel: '${json['sectionLabel'] ?? ''}',
        admissionNumber: '${json['admissionNumber'] ?? ''}',
      );

  final String id;
  final String legalName;
  final String callName;
  final String classLabel;
  final String sectionLabel;
  final String admissionNumber;

  String get displayName {
    if (callName.trim().isNotEmpty) return callName.trim();
    if (legalName.trim().isNotEmpty) return legalName.trim();
    return id;
  }

  String get placement {
    final section = sectionLabel.trim();
    return section.isEmpty ? classLabel.trim() : '${classLabel.trim()} · $section';
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'legalName': legalName,
        'callName': callName,
        'classLabel': classLabel,
        'sectionLabel': sectionLabel,
        'admissionNumber': admissionNumber,
      };
}

class ParentSession {
  const ParentSession({
    required this.guardianId,
    required this.guardianName,
    required this.children,
    this.sessionToken = '',
  });

  factory ParentSession.fromJson(Map<String, Object?> json) {
    final rawChildren = json['children'];
    return ParentSession(
      guardianId: '${json['guardianId'] ?? ''}',
      guardianName: '${json['guardianName'] ?? ''}',
      sessionToken: '${json['sessionToken'] ?? json['token'] ?? ''}',
      children: rawChildren is List
          ? rawChildren
              .whereType<Map>()
              .map((item) => ParentChild.fromJson(Map<String, Object?>.from(item)))
              .toList(growable: false)
          : const <ParentChild>[],
    );
  }

  final String guardianId;
  final String guardianName;
  final List<ParentChild> children;

  /// Opaque server session token for home requests. Empty for local fixtures.
  final String sessionToken;

  bool ownsChild(String childId) => children.any((child) => child.id == childId);

  ParentChild? childById(String childId) {
    for (final child in children) {
      if (child.id == childId) return child;
    }
    return null;
  }
}

class ParentFeeItem {
  const ParentFeeItem({
    required this.id,
    required this.title,
    required this.childId,
    required this.amountMinor,
    required this.currency,
    required this.dueOn,
    required this.paymentId,
  });

  factory ParentFeeItem.fromJson(Map<String, Object?> json) => ParentFeeItem(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        childId: '${json['childId'] ?? ''}',
        amountMinor: _intValue(json['amountMinor']),
        currency: '${json['currency'] ?? ''}',
        dueOn: '${json['dueOn'] ?? ''}',
        paymentId: '${json['paymentId'] ?? ''}',
      );

  final String id;
  final String title;
  final String childId;
  final int amountMinor;
  final String currency;
  final String dueOn;
  final String paymentId;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'title': title,
        'childId': childId,
        'amountMinor': amountMinor,
        'currency': currency,
        'dueOn': dueOn,
        'paymentId': paymentId,
      };
}

class ParentAttendanceSummary {
  const ParentAttendanceSummary({
    required this.percent,
    required this.presentDays,
    required this.absentDays,
    required this.lateDays,
  });

  factory ParentAttendanceSummary.fromJson(Map<String, Object?> json) =>
      ParentAttendanceSummary(
        percent: _intValue(json['percent']),
        presentDays: _intValue(json['presentDays']),
        absentDays: _intValue(json['absentDays']),
        lateDays: _intValue(json['lateDays']),
      );

  final int percent;
  final int presentDays;
  final int absentDays;
  final int lateDays;

  Map<String, Object?> toJson() => <String, Object?>{
        'percent': percent,
        'presentDays': presentDays,
        'absentDays': absentDays,
        'lateDays': lateDays,
      };
}

class ParentNotice {
  const ParentNotice({required this.title, required this.body});

  factory ParentNotice.fromJson(Map<String, Object?> json) => ParentNotice(
        title: '${json['title'] ?? ''}',
        body: '${json['body'] ?? ''}',
      );

  final String title;
  final String body;

  Map<String, Object?> toJson() => <String, Object?>{'title': title, 'body': body};
}

class ParentHome {
  const ParentHome({
    required this.guardianId,
    required this.childId,
    required this.feeItems,
    required this.attendance,
    this.notice,
    this.estimatedBytes = 0,
  });

  factory ParentHome.fromJson(Map<String, Object?> json) {
    final rawFees = json['feeItems'];
    final rawAttendance = json['attendance'];
    final rawNotice = json['notice'];
    return ParentHome(
      guardianId: '${json['guardianId'] ?? ''}',
      childId: '${json['childId'] ?? ''}',
      feeItems: rawFees is List
          ? rawFees
              .whereType<Map>()
              .map((item) => ParentFeeItem.fromJson(Map<String, Object?>.from(item)))
              .toList(growable: false)
          : const <ParentFeeItem>[],
      attendance: rawAttendance is Map
          ? ParentAttendanceSummary.fromJson(
              Map<String, Object?>.from(rawAttendance),
            )
          : const ParentAttendanceSummary(
              percent: 0,
              presentDays: 0,
              absentDays: 0,
              lateDays: 0,
            ),
      notice: rawNotice is Map
          ? ParentNotice.fromJson(Map<String, Object?>.from(rawNotice))
          : null,
      estimatedBytes: _intValue(json['estimatedBytes']),
    );
  }

  final String guardianId;
  final String childId;
  final List<ParentFeeItem> feeItems;
  final ParentAttendanceSummary attendance;
  final ParentNotice? notice;

  /// Approximate payload size, shown by the low-data data-usage note.
  final int estimatedBytes;

  int get outstandingMinor {
    var total = 0;
    for (final item in feeItems) {
      total += item.amountMinor;
    }
    return total;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'guardianId': guardianId,
        'childId': childId,
        'feeItems': [for (final item in feeItems) item.toJson()],
        'attendance': attendance.toJson(),
        if (notice != null) 'notice': notice!.toJson(),
        'estimatedBytes': estimatedBytes,
      };
}

class ParentSnapshot {
  const ParentSnapshot({required this.home, required this.cachedAt});

  final ParentHome home;
  final DateTime cachedAt;
}

class ParentHomeResult {
  const ParentHomeResult({
    required this.home,
    required this.cachedAt,
    required this.fromCache,
  });

  final ParentHome home;
  final DateTime cachedAt;
  final bool fromCache;

  Duration ageAt(DateTime now) {
    final age = now.toUtc().difference(cachedAt.toUtc());
    return age.isNegative ? Duration.zero : age;
  }
}

class ParentQuranLog {
  const ParentQuranLog({
    required this.kind,
    required this.portion,
    this.entryDate = '',
    this.arabicText = '',
  });

  factory ParentQuranLog.fromJson(Map<String, Object?> json) => ParentQuranLog(
        kind: '${json['kind'] ?? ''}',
        portion: '${json['portion'] ?? ''}',
        entryDate: '${json['entryDate'] ?? ''}',
        arabicText: '${json['arabicText'] ?? ''}',
      );

  final String kind;
  final String portion;
  final String entryDate;
  final String arabicText;
}

/// The approved Quran summary for one child, as the parent session may see it.
class ParentQuranSummary {
  const ParentQuranSummary({
    required this.studentId,
    this.visibility = 'summary',
    this.visible = false,
    this.track = '',
    this.progressPercent = 0,
    this.streakDays = 0,
    this.sabaqCount = 0,
    this.sabqiCount = 0,
    this.manzilCount = 0,
    this.revisionDebt = 0,
    this.remark = '',
    this.logs = const <ParentQuranLog>[],
  });

  factory ParentQuranSummary.fromJson(Map<String, Object?> json) {
    final rawLogs = json['logs'];
    return ParentQuranSummary(
      studentId: '${json['studentId'] ?? ''}',
      visibility: '${json['visibility'] ?? ''}',
      visible: json['visible'] == true,
      track: '${json['track'] ?? ''}',
      progressPercent: _intValue(json['progressPercent']),
      streakDays: _intValue(json['streakDays']),
      sabaqCount: _intValue(json['sabaqCount']),
      sabqiCount: _intValue(json['sabqiCount']),
      manzilCount: _intValue(json['manzilCount']),
      revisionDebt: _intValue(json['revisionDebt']),
      remark: '${json['remark'] ?? ''}',
      logs: rawLogs is List
          ? rawLogs
              .whereType<Map>()
              .map((item) => ParentQuranLog.fromJson(Map<String, Object?>.from(item)))
              .toList(growable: false)
          : const <ParentQuranLog>[],
    );
  }

  final String studentId;
  final String visibility;
  final bool visible;
  final String track;
  final int progressPercent;
  final int streakDays;
  final int sabaqCount;
  final int sabqiCount;
  final int manzilCount;
  final int revisionDebt;
  final String remark;
  final List<ParentQuranLog> logs;
}

/// Profiles activated on one shared phone. Each profile keeps its own child
/// list, so switching profile never widens the visible children.
class ParentProfileBook {
  final List<ParentSession> _profiles = <ParentSession>[];

  List<ParentSession> get profiles => List<ParentSession>.unmodifiable(_profiles);

  ParentSession? find(String guardianId) {
    for (final profile in _profiles) {
      if (profile.guardianId == guardianId) return profile;
    }
    return null;
  }

  void add(ParentSession session) {
    final index = _profiles.indexWhere((profile) => profile.guardianId == session.guardianId);
    if (index >= 0) {
      _profiles[index] = session;
    } else {
      _profiles.add(session);
    }
  }
}

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

String formatMinorAmount(int amountMinor, String currency) {
  final whole = amountMinor ~/ 100;
  final digits = whole.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  final prefix = currency.toUpperCase() == 'PKR' ? 'Rs' : currency.toUpperCase();
  return '$prefix $buffer';
}
