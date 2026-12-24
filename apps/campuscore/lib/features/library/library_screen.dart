import 'package:material_ui/material_ui.dart';

import 'library_models.dart';
import 'library_repository.dart';

/// Library catalogue, QR circulation, fines and visitor management screen
/// (FAM-12: N-01, N-02).
///
/// Every change queues offline under a stable operation id and replays on
/// retry. It handles loading, empty, error/retry, offline pending, conflict,
/// read-only and Urdu/RTL states.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.canVisitors = true,
    this.canVisitorWrite = true,
    this.forceUrdu,
  });

  final LibraryRepository repository;
  final bool canWrite;
  final bool canVisitors;
  final bool canVisitorWrite;
  final bool? forceUrdu;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  bool _guardianAuthorized = false;
  bool _idChecked = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  LibraryOverview _overview = const LibraryOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'bookTitle', 'bookAuthor', 'bookQr', 'bookCopies',
    'issueQr', 'issueStudent', 'issueGuardian',
    'returnLoan',
    'policyDays', 'policyGrace', 'policyFine', 'policyMax',
    'visitorName', 'visitorContact', 'visitorHost', 'visitorPurpose', 'visitorStudent', 'visitorGuardian',
    'checkinVisit', 'checkinPass',
    'checkoutVisit',
    'blockName', 'blockContact', 'blockReason',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'bookCopies': '1', 'policyDays': '14', 'policyGrace': '0', 'policyFine': '0', 'policyMax': '0',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on LibraryRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Library records did not load. Check the connection and try again.', 'لائبریری کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    LibraryFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) {
      _ops.clear();
      await _load(silent: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued library changes synced.', 'قطار میں موجود لائبریری تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final libraryError = error is LibraryRepositoryException ? error : null;
    setState(() {
      if (libraryError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = libraryError?.message ?? _t(context, 'The library action failed. Try again.', 'لائبریری کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = libraryError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  int _number(String name, {int fallback = 0}) {
    final raw = _ctl(name).text.trim().replaceAll(',', '');
    if (raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || value < 0) {
      throw const LibraryRepositoryException('invalid_request', 'Enter whole numbers for days, copies and paisa.');
    }
    return value;
  }

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  String _money(int paisa) => 'PKR ${(paisa ~/ 100)}.${(paisa % 100).abs().toString().padLeft(2, '0')}';

  String _bookTitle(String id) {
    for (final book in _overview.books) {
      if (book.id == id) return book.title;
    }
    return id;
  }

  Widget _catalogueSection(BuildContext context) {
    return _section(_t(context, 'Catalogue, loans and fines', 'کیٹلاگ، ادھار اور جرمانے'), <Widget>[
      if (_overview.books.isEmpty) Text(_t(context, 'No library books yet.', 'ابھی کوئی لائبریری کتاب نہیں۔')),
      for (final book in _overview.books)
        SizedBox(
          width: double.infinity,
          child: Card(
            key: Key('library-book-card-${book.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${book.title}${book.author.isEmpty ? '' : ' · ${book.author}'}'),
                  Text('${_t(context, 'QR', 'کیو آر')}: ${book.qrCode} · ${_t(context, 'available', 'دستیاب')}: ${book.availableQty} / ${book.totalCopies}'),
                ],
              ),
            ),
          ),
        ),
      if (_overview.loans.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Loans', 'ادھار'), style: Theme.of(context).textTheme.titleSmall),
        for (final loan in _overview.loans)
          Text('${_bookTitle(loan.bookId)} · ${loan.studentId} · ${_t(context, 'due', 'تاریخ')}: ${loan.dueAt}'
              '${loan.isOpen ? '' : ' · ${_t(context, 'returned', 'واپس')}'}'
              '${loan.overdueRemindedAt.isEmpty ? '' : ' · ${_t(context, 'reminded', 'یاد دہانی')}'}'),
      ],
      if (_overview.fines.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Fines', 'جرمانے'), style: Theme.of(context).textTheme.titleSmall),
        for (final fine in _overview.fines) Text('${fine.studentId} · ${_money(fine.amountPaisa)} · ${fine.reason}'),
      ],
      if (_overview.reminders.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Overdue reminders', 'تاخیر کی یاد دہانیاں'), style: Theme.of(context).textTheme.titleSmall),
        for (final reminder in _overview.reminders) Text('${reminder.guardianId}: ${reminder.message}', key: Key('library-reminder-${reminder.id}')),
      ],
      Text('${_t(context, 'Policy', 'پالیسی')}: ${_overview.policy.loanDays} ${_t(context, 'days', 'دن')} · '
          '${_t(context, 'grace', 'رعایت')} ${_overview.policy.graceDays} · '
          '${_t(context, 'fine per day', 'روزانہ جرمانہ')} ${_money(_overview.policy.finePerDayPaisa)} · '
          '${_t(context, 'maximum fine', 'زیادہ سے زیادہ جرمانہ')} ${_money(_overview.policy.maxFinePaisa)}'),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Add book', 'کتاب شامل کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-book-title', 'bookTitle', _t(context, 'Title', 'عنوان'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-book-author', 'bookAuthor', _t(context, 'Author', 'مصنف'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('library-book-qr', 'bookQr', _t(context, 'QR code', 'کیو آر کوڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-book-copies', 'bookCopies', _t(context, 'Copies', 'نقول'))),
        ]),
        FilledButton(
          key: const Key('library-book-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('library-book');
                      await widget.repository.addBook(
                        operationId: op,
                        title: _ctl('bookTitle').text.trim(),
                        author: _ctl('bookAuthor').text.trim(),
                        qrCode: _ctl('bookQr').text.trim(),
                        totalCopies: _number('bookCopies', fallback: 1),
                      );
                      _ops.remove('library-book');
                    },
                    'Book saved.',
                    'کتاب محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Save book', 'کتاب محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Issue book by QR', 'کیو آر سے کتاب جاری کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-issue-qr', 'issueQr', _t(context, 'QR code', 'کیو آر کوڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-issue-student', 'issueStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-issue-guardian', 'issueGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
        ]),
        FilledButton(
          key: const Key('library-issue-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('library-issue');
                      await widget.repository.issueBook(
                        operationId: op,
                        qrCode: _ctl('issueQr').text.trim(),
                        studentId: _ctl('issueStudent').text.trim(),
                        guardianId: _ctl('issueGuardian').text.trim(),
                      );
                      _ops.remove('library-issue');
                    },
                    'Book issued.',
                    'کتاب جاری ہو گئی۔',
                  ),
          child: Text(_t(context, 'Issue book', 'کتاب جاری کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Return loan', 'ادھار واپس کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-return-loan', 'returnLoan', _t(context, 'Loan id', 'ادھار آئی ڈی'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('library-return-run'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final loanId = _ctl('returnLoan').text.trim();
                        final op = _opId('library-return-$loanId');
                        await widget.repository.returnLoan(loanId, op);
                        _ops.remove('library-return-$loanId');
                      },
                      'Book returned.',
                      'کتاب واپس ہو گئی۔',
                    ),
            child: Text(_t(context, 'Return book', 'کتاب واپس کریں')),
          ),
        ]),
        const SizedBox(height: 8),
        Text(_t(context, 'Loan and fine policy', 'ادھار اور جرمانے کی پالیسی'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-policy-days', 'policyDays', _t(context, 'Loan days', 'ادھار دن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-policy-grace', 'policyGrace', _t(context, 'Grace days', 'رعایت دن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-policy-fine', 'policyFine', _t(context, 'Fine per day (paisa)', 'روزانہ جرمانہ (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-policy-max', 'policyMax', _t(context, 'Maximum fine (paisa)', 'زیادہ سے زیادہ جرمانہ (پیسے)'))),
        ]),
        Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
          FilledButton(
            key: const Key('library-policy-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('library-policy');
                        await widget.repository.setPolicy(
                          operationId: op,
                          loanDays: _number('policyDays', fallback: 14),
                          graceDays: _number('policyGrace'),
                          finePerDayPaisa: _number('policyFine'),
                          maxFinePaisa: _number('policyMax'),
                        );
                        _ops.remove('library-policy');
                      },
                      'Loan and fine policy saved.',
                      'ادھار اور جرمانے کی پالیسی محفوظ ہو گئی۔',
                    ),
            child: Text(_t(context, 'Save policy', 'پالیسی محفوظ کریں')),
          ),
          OutlinedButton(
            key: const Key('library-overdue-run'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('library-overdue');
                        await widget.repository.runOverdue(op);
                        _ops.remove('library-overdue');
                      },
                      'Overdue check done. Each overdue loan gets one reminder and a fine only if the policy sets one.',
                      'تاخیر کی جانچ مکمل۔ ہر تاخیر شدہ ادھار کو ایک یاد دہانی اور پالیسی کے مطابق جرمانہ ملے گا۔',
                    ),
            child: Text(_t(context, 'Run overdue check', 'تاخیر کی جانچ چلائیں')),
          ),
        ]),
      ],
    ]);
  }

  Widget _visitorsSection(BuildContext context) {
    return _section(_t(context, 'Visitors, QR passes and blocklist', 'زائرین، کیو آر پاس اور بلاک لسٹ'), <Widget>[
      if (_overview.visits.isEmpty) Text(_t(context, 'No visitor visits yet.', 'ابھی کوئی زائرین کا ریکارڈ نہیں۔')),
      for (final visit in _overview.visits)
        Card(
          key: Key('library-visit-card-${visit.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${visit.visitorName} · ${_t(context, 'host', 'میزبان')}: ${visit.hostName} · ${visit.purpose}'),
                Text('${_t(context, 'pass', 'پاس')}: ${visit.passCode} · ${_t(context, visit.status, visit.status)}'
                    '${visit.studentId.isEmpty ? '' : ' · ${_t(context, 'student', 'طالب علم')}: ${visit.studentId}'}'
                    '${visit.guardianAuthorized ? ' · ${_t(context, 'guardian authorized', 'سرپرست کی اجازت')}' : ''}'),
              ],
            ),
          ),
        ),
      if (_overview.hostNotices.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Host notices', 'میزبان کو اطلاعات'), style: Theme.of(context).textTheme.titleSmall),
        for (final notice in _overview.hostNotices) Text('${notice.hostName}: ${notice.message}'),
      ],
      if (_overview.blocklist.isNotEmpty) ...<Widget>[
        const SizedBox(height: 4),
        Text(_t(context, 'Blocklist', 'بلاک لسٹ'), style: Theme.of(context).textTheme.titleSmall),
        for (final entry in _overview.blocklist) Text('${entry.name}${entry.contact.isEmpty ? '' : ' · ${entry.contact}'} · ${entry.reason}'),
      ],
      if (widget.canVisitorWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Pre-register visitor', 'زائر کی پیشگی رجسٹریشن'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-visitor-name', 'visitorName', _t(context, 'Visitor name', 'زائر کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-visitor-contact', 'visitorContact', _t(context, 'Contact (optional)', 'رابطہ (اختیاری)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('library-visitor-host', 'visitorHost', _t(context, 'Host name', 'میزبان کا نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-visitor-purpose', 'visitorPurpose', _t(context, 'Purpose', 'مقصد'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('library-visitor-student', 'visitorStudent', _t(context, 'Student id (for a student visit)', 'طالب علم آئی ڈی (طالب علم ملاقات کے لیے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-visitor-guardian', 'visitorGuardian', _t(context, 'Guardian id', 'سرپرست آئی ڈی'))),
        ]),
        CheckboxListTile(
          key: const Key('library-visitor-authorized'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _guardianAuthorized,
          onChanged: (value) => setState(() => _guardianAuthorized = value ?? false),
          title: Text(_t(context, 'Guardian authorized this student visit', 'سرپرست نے اس طالب علم ملاقات کی اجازت دی')),
        ),
        FilledButton(
          key: const Key('library-visitor-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('library-visitor');
                      await widget.repository.preRegisterVisitor(
                        operationId: op,
                        visitorName: _ctl('visitorName').text.trim(),
                        visitorContact: _ctl('visitorContact').text.trim(),
                        hostName: _ctl('visitorHost').text.trim(),
                        purpose: _ctl('visitorPurpose').text.trim(),
                        studentId: _ctl('visitorStudent').text.trim(),
                        guardianId: _ctl('visitorGuardian').text.trim(),
                        guardianAuthorized: _guardianAuthorized,
                      );
                      _ops.remove('library-visitor');
                      _guardianAuthorized = false;
                    },
                    'Visitor pass created.',
                    'زائر کا پاس بن گیا۔',
                  ),
          child: Text(_t(context, 'Create QR pass', 'کیو آر پاس بنائیں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Check in visitor', 'زائر کو اندر بلائیں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-checkin-visit', 'checkinVisit', _t(context, 'Visit id', 'وزٹ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-checkin-pass', 'checkinPass', _t(context, 'QR pass code', 'کیو آر پاس کوڈ'))),
        ]),
        CheckboxListTile(
          key: const Key('library-checkin-idchecked'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _idChecked,
          onChanged: (value) => setState(() => _idChecked = value ?? false),
          title: Text(_t(context, 'Visitor ID checked', 'زائر کی شناخت چیک ہو گئی')),
        ),
        FilledButton(
          key: const Key('library-checkin-run'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('library-checkin');
                      await widget.repository.checkInVisitor(
                        visitId: _ctl('checkinVisit').text.trim(),
                        operationId: op,
                        passCode: _ctl('checkinPass').text.trim(),
                        idChecked: _idChecked,
                      );
                      _ops.remove('library-checkin');
                      _idChecked = false;
                    },
                    'Visitor checked in. The host was notified.',
                    'زائر اندر آ گیا۔ میزبان کو اطلاع دے دی گئی۔',
                  ),
          child: Text(_t(context, 'Check in', 'اندر بلائیں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Check out visitor', 'زائر کو رخصت کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-checkout-visit', 'checkoutVisit', _t(context, 'Visit id', 'وزٹ آئی ڈی'))),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('library-checkout-run'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final visitId = _ctl('checkoutVisit').text.trim();
                        final op = _opId('library-checkout-$visitId');
                        await widget.repository.checkOutVisitor(visitId, op);
                        _ops.remove('library-checkout-$visitId');
                      },
                      'Visitor checked out.',
                      'زائر رخصت ہو گیا۔',
                    ),
            child: Text(_t(context, 'Check out', 'رخصت کریں')),
          ),
        ]),
        const Divider(),
        Text(_t(context, 'Blocklist a visitor', 'زائر کو بلاک لسٹ کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('library-block-name', 'blockName', _t(context, 'Name', 'نام'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-block-contact', 'blockContact', _t(context, 'Contact (optional)', 'رابطہ (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('library-block-reason', 'blockReason', _t(context, 'Reason', 'وجہ'))),
        ]),
        FilledButton(
          key: const Key('library-block-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('library-block');
                      await widget.repository.addBlocklistEntry(
                        operationId: op,
                        name: _ctl('blockName').text.trim(),
                        contact: _ctl('blockContact').text.trim(),
                        reason: _ctl('blockReason').text.trim(),
                      );
                      _ops.remove('library-block');
                    },
                    'Blocklist entry saved.',
                    'بلاک لسٹ اندراج محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save blocklist entry', 'بلاک لسٹ اندراج محفوظ کریں')),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final readOnly = !widget.canWrite && !widget.canVisitorWrite;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to library records.', 'آپ کو لائبریری کے ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('library-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('library-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('library-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _catalogueSection(context),
                        if (widget.canVisitors) _visitorsSection(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Library and visitors', 'لائبریری اور زائرین'),
                      key: const Key('library-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('library-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (readOnly)
                _banner('library-read-only', _t(context, 'Read-only: your role can view library records but not change them.', 'صرف پڑھنے کے لیے: آپ کا کردار لائبریری ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('library-pending-banner', _t(context, '$_pendingCount library change(s) queued offline. Retry uses the same operation id.', '$_pendingCount لائبریری تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('library-notice', _notice!),
              if (_actionError != null) _banner('library-action-error', _actionError!, error: true),
              if (_conflict) _banner('library-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}
