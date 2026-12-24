int _asInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

class LibraryBook {
  const LibraryBook({
    required this.id,
    required this.title,
    this.author = '',
    required this.qrCode,
    required this.totalCopies,
    this.availableQty = 0,
  });

  final String id;
  final String title;
  final String author;
  final String qrCode;
  final int totalCopies;
  final int availableQty;

  factory LibraryBook.fromJson(Map<String, Object?> json) => LibraryBook(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        author: '${json['author'] ?? ''}',
        qrCode: '${json['qrCode'] ?? ''}',
        totalCopies: _asInt(json['totalCopies']),
        availableQty: _asInt(json['availableQty']),
      );
}

class LibraryLoan {
  const LibraryLoan({
    required this.id,
    required this.bookId,
    required this.studentId,
    required this.guardianId,
    this.issuedAt = '',
    this.dueAt = '',
    this.returnedAt = '',
    this.overdueRemindedAt = '',
  });

  final String id;
  final String bookId;
  final String studentId;
  final String guardianId;
  final String issuedAt;
  final String dueAt;
  final String returnedAt;
  final String overdueRemindedAt;

  bool get isOpen => returnedAt.isEmpty;

  factory LibraryLoan.fromJson(Map<String, Object?> json) => LibraryLoan(
        id: '${json['id'] ?? ''}',
        bookId: '${json['bookId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        issuedAt: '${json['issuedAt'] ?? ''}',
        dueAt: '${json['dueAt'] ?? ''}',
        returnedAt: '${json['returnedAt'] ?? ''}',
        overdueRemindedAt: '${json['overdueRemindedAt'] ?? ''}',
      );
}

class LibraryFine {
  const LibraryFine({
    required this.id,
    required this.loanId,
    required this.bookId,
    required this.studentId,
    required this.amountPaisa,
    this.reason = '',
    this.createdAt = '',
  });

  final String id;
  final String loanId;
  final String bookId;
  final String studentId;
  final int amountPaisa;
  final String reason;
  final String createdAt;

  factory LibraryFine.fromJson(Map<String, Object?> json) => LibraryFine(
        id: '${json['id'] ?? ''}',
        loanId: '${json['loanId'] ?? ''}',
        bookId: '${json['bookId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        amountPaisa: _asInt(json['amountPaisa']),
        reason: '${json['reason'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class LibraryReminder {
  const LibraryReminder({required this.id, required this.loanId, required this.studentId, required this.guardianId, this.message = ''});

  final String id;
  final String loanId;
  final String studentId;
  final String guardianId;
  final String message;

  factory LibraryReminder.fromJson(Map<String, Object?> json) => LibraryReminder(
        id: '${json['id'] ?? ''}',
        loanId: '${json['loanId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        message: '${json['message'] ?? ''}',
      );
}

class LibraryPolicy {
  const LibraryPolicy({
    this.loanDays = 14,
    this.graceDays = 0,
    this.finePerDayPaisa = 0,
    this.maxFinePaisa = 0,
    this.updatedAt = '',
  });

  final int loanDays;
  final int graceDays;
  final int finePerDayPaisa;
  final int maxFinePaisa;
  final String updatedAt;

  factory LibraryPolicy.fromJson(Map<String, Object?> json) => LibraryPolicy(
        loanDays: _asInt(json['loanDays']),
        graceDays: _asInt(json['graceDays']),
        finePerDayPaisa: _asInt(json['finePerDayPaisa']),
        maxFinePaisa: _asInt(json['maxFinePaisa']),
        updatedAt: '${json['updatedAt'] ?? ''}',
      );
}

class LibraryVisit {
  const LibraryVisit({
    required this.id,
    required this.passCode,
    required this.visitorName,
    this.visitorContact = '',
    required this.hostName,
    this.purpose = '',
    this.studentId = '',
    this.guardianId = '',
    this.guardianAuthorized = false,
    this.idChecked = false,
    this.status = 'pre_registered',
    this.createdAt = '',
    this.checkedInAt = '',
    this.checkedOutAt = '',
  });

  final String id;
  final String passCode;
  final String visitorName;
  final String visitorContact;
  final String hostName;
  final String purpose;
  final String studentId;
  final String guardianId;
  final bool guardianAuthorized;
  final bool idChecked;
  final String status;
  final String createdAt;
  final String checkedInAt;
  final String checkedOutAt;

  factory LibraryVisit.fromJson(Map<String, Object?> json) => LibraryVisit(
        id: '${json['id'] ?? ''}',
        passCode: '${json['passCode'] ?? ''}',
        visitorName: '${json['visitorName'] ?? ''}',
        visitorContact: '${json['visitorContact'] ?? ''}',
        hostName: '${json['hostName'] ?? ''}',
        purpose: '${json['purpose'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        guardianAuthorized: json['guardianAuthorized'] == true,
        idChecked: json['idChecked'] == true,
        status: '${json['status'] ?? 'pre_registered'}',
        createdAt: '${json['createdAt'] ?? ''}',
        checkedInAt: '${json['checkedInAt'] ?? ''}',
        checkedOutAt: '${json['checkedOutAt'] ?? ''}',
      );
}

class LibraryHostNotice {
  const LibraryHostNotice({required this.id, required this.visitId, required this.hostName, this.message = ''});

  final String id;
  final String visitId;
  final String hostName;
  final String message;

  factory LibraryHostNotice.fromJson(Map<String, Object?> json) => LibraryHostNotice(
        id: '${json['id'] ?? ''}',
        visitId: '${json['visitId'] ?? ''}',
        hostName: '${json['hostName'] ?? ''}',
        message: '${json['message'] ?? ''}',
      );
}

class LibraryBlocklistEntry {
  const LibraryBlocklistEntry({required this.id, required this.name, this.contact = '', this.reason = ''});

  final String id;
  final String name;
  final String contact;
  final String reason;

  factory LibraryBlocklistEntry.fromJson(Map<String, Object?> json) => LibraryBlocklistEntry(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        contact: '${json['contact'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class LibraryOverview {
  const LibraryOverview({
    this.books = const <LibraryBook>[],
    this.loans = const <LibraryLoan>[],
    this.fines = const <LibraryFine>[],
    this.reminders = const <LibraryReminder>[],
    this.policy = const LibraryPolicy(),
    this.visits = const <LibraryVisit>[],
    this.hostNotices = const <LibraryHostNotice>[],
    this.blocklist = const <LibraryBlocklistEntry>[],
    this.auditCount = 0,
  });

  final List<LibraryBook> books;
  final List<LibraryLoan> loans;
  final List<LibraryFine> fines;
  final List<LibraryReminder> reminders;
  final LibraryPolicy policy;
  final List<LibraryVisit> visits;
  final List<LibraryHostNotice> hostNotices;
  final List<LibraryBlocklistEntry> blocklist;
  final int auditCount;

  factory LibraryOverview.fromJson(Map<String, Object?> json) => LibraryOverview(
        books: [for (final item in _mapList(json['books'])) LibraryBook.fromJson(item)],
        loans: [for (final item in _mapList(json['loans'])) LibraryLoan.fromJson(item)],
        fines: [for (final item in _mapList(json['fines'])) LibraryFine.fromJson(item)],
        reminders: [for (final item in _mapList(json['reminders'])) LibraryReminder.fromJson(item)],
        policy: json['policy'] is Map ? LibraryPolicy.fromJson(Map<String, Object?>.from(json['policy'] as Map)) : const LibraryPolicy(),
        visits: [for (final item in _mapList(json['visits'])) LibraryVisit.fromJson(item)],
        hostNotices: [for (final item in _mapList(json['hostNotices'])) LibraryHostNotice.fromJson(item)],
        blocklist: [for (final item in _mapList(json['blocklist'])) LibraryBlocklistEntry.fromJson(item)],
        auditCount: _asInt(json['auditCount']),
      );
}
