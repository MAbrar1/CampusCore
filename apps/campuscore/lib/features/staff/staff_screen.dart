import 'package:material_ui/material_ui.dart';

import '../../platform/notification_delivery.dart';
import '../../platform/notification_preferences.dart';

import 'staff_models.dart';
import 'staff_repository.dart';

/// Staff records and leave screen (FAM-07: J-01 staff 360, J-02 attendance
/// and leave, J-07 self-service requests).
///
/// Covers loading, empty, error/retry, offline/pending, conflict/refusal and
/// permission states, with English and Urdu labels and right-to-left layout.
class StaffScreen extends StatefulWidget {
  const StaffScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final StaffRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  StaffOverview _overview = const StaffOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'empNo', 'legalName', 'department', 'designation', 'status', 'contractEnd',
    'docStaff', 'docKind', 'docLabel', 'docPlain',
    'attStaff', 'attDate', 'attMethod', 'attStatus', 'attLat', 'attLng',
    'leaveStaff', 'leaveType', 'leaveFrom', 'leaveTo', 'leaveReason',
    'reqStaff', 'reqKind', 'reqNote', 'decisionReason', 'alertDate',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'status': 'active',
    'docKind': 'cnic',
    'attMethod': 'manual',
    'attStatus': 'present',
    'leaveType': 'casual',
    'reqKind': 'salary',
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
    } on StaffRepositoryException catch (error) {
      if (!mounted) return;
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
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Staff records did not load. Check the connection and try again.', 'عملے کے ریکارڈ لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔');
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
    StaffFlushResult result;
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
      await _load(silent: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ کنکشن چیک کریں اور دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued staff changes synced.', 'قطار میں موجود عملے کی تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} قطار میں موجود تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ تبدیلیوں کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final staffError = error is StaffRepositoryException ? error : null;
    setState(() {
      if (staffError?.isOffline ?? false) {
        _actionError = staffError!.message == 'Document upload needs a connection. Try again when online.'
            ? _t(context, 'Document upload needs a connection. Try again when online.', 'دستاویز اپ لوڈ کے لیے کنکشن ضروری ہے۔ آن لائن ہونے پر دوبارہ کوشش کریں۔')
            : _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = staffError?.message ?? _t(context, 'The staff action failed. Try again.', 'عملے کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = staffError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (!widget.canWrite || _busy) return;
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

  Widget _field(String key, String controllerName, String label, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          maxLines: maxLines,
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

  Widget _profilesSection(BuildContext context) {
    return _section(_t(context, 'Staff profiles', 'عملے کے پروفائل'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('staff-emp-no', 'empNo', _t(context, 'Employee number', 'ملازم نمبر'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-legal-name', 'legalName', _t(context, 'Legal name', 'قانونی نام'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('staff-department', 'department', _t(context, 'Department', 'شعبہ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-designation', 'designation', _t(context, 'Designation', 'عہدہ'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('staff-status', 'status', _t(context, 'Status: active, leave, suspended, terminated', 'حالت'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-contract-end', 'contractEnd', _t(context, 'Contract end (YYYY-MM-DD)', 'معاہدے کا اختتام'))),
        ]),
        FilledButton(
          key: const Key('staff-profile-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final number = _ctl('empNo').text.trim();
                      final name = _ctl('legalName').text.trim();
                      if (number.isEmpty || name.isEmpty) {
                        throw const StaffRepositoryException('invalid_request', 'Enter the employee number and legal name.');
                      }
                      final op = _opId('staff-profile');
                      await widget.repository.saveProfile(StaffProfileDraft(
                        operationId: op,
                        employeeNumber: number,
                        legalName: name,
                        department: _ctl('department').text.trim(),
                        designation: _ctl('designation').text.trim(),
                        employmentStatus: _ctl('status').text.trim(),
                        contractEndDate: _ctl('contractEnd').text.trim(),
                      ));
                      _ops.remove('staff-profile');
                    },
                    'Staff profile saved.',
                    'عملے کا پروفائل محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save profile', 'پروفائل محفوظ کریں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.profiles.isEmpty)
        Text(_t(context, 'No staff profiles yet.', 'ابھی عملے کا کوئی پروفائل نہیں۔'), key: const Key('staff-empty-profiles'))
      else
        for (final profile in _overview.profiles)
          ListTile(
            key: Key('staff-profile-${profile.id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${profile.legalName} · ${profile.employeeNumber}'),
            subtitle: Text('${profile.department} · ${profile.designation} · ${profile.employmentStatus}'
                '${profile.contractEndDate.isNotEmpty ? ' · ${profile.contractEndDate}' : ''}'),
          ),
    ]);
  }

  Widget _documentsSection(BuildContext context) {
    return _section(_t(context, 'HR documents (encrypted)', 'ایچ آر دستاویزات (خفیہ کردہ)'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Text(
          _t(context, 'Documents upload online only and are never kept in the offline queue.', 'دستاویزات صرف آن لائن اپ لوڈ ہوتی ہیں اور آف لائن قطار میں محفوظ نہیں رہتیں۔'),
          key: const Key('staff-doc-online-note'),
        ),
        const SizedBox(height: 6),
        Row(children: <Widget>[
          Expanded(child: _field('staff-doc-staff', 'docStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-doc-kind', 'docKind', _t(context, 'Kind: cnic, bank, qualification, contract', 'قسم'))),
        ]),
        _field('staff-doc-label', 'docLabel', _t(context, 'Label', 'لیبل')),
        _field('staff-doc-plain', 'docPlain', _t(context, 'Document content (stored encrypted)', 'دستاویز کا متن'), maxLines: 2),
        FilledButton(
          key: const Key('staff-doc-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('docStaff').text.trim();
                      final label = _ctl('docLabel').text.trim();
                      final plain = _ctl('docPlain').text;
                      if (staffId.isEmpty || label.isEmpty || plain.isEmpty) {
                        throw const StaffRepositoryException('invalid_request', 'Fill the staff id, label and content.');
                      }
                      final op = _opId('staff-doc');
                      await widget.repository.uploadDocument(
                        staffId,
                        StaffDocumentDraft(
                          operationId: op,
                          kind: _ctl('docKind').text.trim(),
                          label: label,
                          plaintext: plain,
                        ),
                      );
                      _ctl('docPlain').clear();
                      _ops.remove('staff-doc');
                    },
                    'Document stored encrypted.',
                    'دستاویز خفیہ شکل میں محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Add document', 'دستاویز شامل کریں')),
        ),
        const SizedBox(height: 8),
        if (_overview.documents.isEmpty)
          Text(_t(context, 'No documents stored yet.', 'ابھی کوئی دستاویز محفوظ نہیں۔'), key: const Key('staff-empty-documents'))
        else
          for (final document in _overview.documents)
            ListTile(
              key: Key('staff-document-${document.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${document.kind} · ${document.label}'),
              subtitle: Text('${document.staffId} · ${document.id}'),
            ),
      ] else
        Text(
          _t(context, 'Documents are visible to HR only.', 'دستاویزات صرف ایچ آر دیکھ سکتا ہے۔'),
          key: const Key('staff-documents-hidden'),
        ),
    ]);
  }

  Widget _attendanceSection(BuildContext context) {
    return _section(_t(context, 'Staff attendance', 'عملے کی حاضری'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('staff-att-staff', 'attStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-att-date', 'attDate', _t(context, 'Date (YYYY-MM-DD)', 'تاریخ'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('staff-att-method', 'attMethod', _t(context, 'Method: qr, geofence, manual', 'طریقہ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-att-status', 'attStatus', _t(context, 'Status: present, absent, late', 'حالت'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('staff-att-lat', 'attLat', _t(context, 'Latitude (geofence)', 'عرض بلد'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-att-lng', 'attLng', _t(context, 'Longitude (geofence)', 'طول بلد'))),
        ]),
        FilledButton(
          key: const Key('staff-att-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('attStaff').text.trim();
                      if (staffId.isEmpty) {
                        throw const StaffRepositoryException('invalid_request', 'Enter the staff id.');
                      }
                      final op = _opId('staff-att');
                      await widget.repository.recordAttendance(StaffAttendanceDraft(
                        operationId: op,
                        staffId: staffId,
                        date: _ctl('attDate').text.trim(),
                        method: _ctl('attMethod').text.trim(),
                        status: _ctl('attStatus').text.trim(),
                        latitude: double.tryParse(_ctl('attLat').text.trim()) ?? 0,
                        longitude: double.tryParse(_ctl('attLng').text.trim()) ?? 0,
                      ));
                      _ops.remove('staff-att');
                    },
                    'Staff attendance recorded.',
                    'عملے کی حاضری درج ہو گئی۔',
                  ),
          child: Text(_t(context, 'Record attendance', 'حاضری درج کریں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.attendance.isEmpty)
        Text(_t(context, 'No attendance records yet.', 'ابھی حاضری کا کوئی ریکارڈ نہیں۔'), key: const Key('staff-empty-attendance'))
      else
        for (final record in _overview.attendance)
          Text('${record.staffId} · ${record.date} · ${record.method} · ${record.status}', key: Key('staff-attendance-${record.id}')),
    ]);
  }

  Widget _leaveSection(BuildContext context) {
    return _section(_t(context, 'Leave and balances', 'چھٹی اور بیلنس'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('staff-leave-staff', 'leaveStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-leave-type', 'leaveType', _t(context, 'Type: casual, sick, earned, unpaid', 'قسم'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('staff-leave-from', 'leaveFrom', _t(context, 'From (YYYY-MM-DD)', 'سے'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-leave-to', 'leaveTo', _t(context, 'To (YYYY-MM-DD)', 'تک'))),
        ]),
        _field('staff-leave-reason', 'leaveReason', _t(context, 'Reason', 'وجہ')),
        FilledButton(
          key: const Key('staff-leave-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('leaveStaff').text.trim();
                      final from = _ctl('leaveFrom').text.trim();
                      final to = _ctl('leaveTo').text.trim();
                      if (staffId.isEmpty || from.isEmpty || to.isEmpty) {
                        throw const StaffRepositoryException('invalid_request', 'Fill the staff id and leave dates.');
                      }
                      final op = _opId('staff-leave');
                      await widget.repository.createLeave(StaffLeaveDraft(
                        operationId: op,
                        staffId: staffId,
                        leaveType: _ctl('leaveType').text.trim(),
                        fromDate: from,
                        toDate: to,
                        reason: _ctl('leaveReason').text.trim(),
                      ));
                      _ops.remove('staff-leave');
                    },
                    'Leave request saved.',
                    'چھٹی کی درخواست محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Request leave', 'چھٹی درخواست کریں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.leaves.isEmpty)
        Text(_t(context, 'No leave requests yet.', 'ابھی چھٹی کی کوئی درخواست نہیں۔'), key: const Key('staff-empty-leaves'))
      else
        for (final leave in _overview.leaves)
          Card(
            key: Key('staff-leave-${leave.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${leave.staffId} · ${leave.leaveType} · ${leave.fromDate}–${leave.toDate} · ${leave.days} ${_t(context, 'days', 'دن')} · ${leave.status}'),
                  if (widget.canWrite && leave.status == 'pending')
                    Row(children: <Widget>[
                      OutlinedButton(
                        key: Key('staff-leave-approve-${leave.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('staff-leave-decide-${leave.id}');
                                    await widget.repository.decideLeave(
                                      leave.id,
                                      StaffDecisionDraft(operationId: op, decision: 'approve', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('staff-leave-decide-${leave.id}');
                                  },
                                  'Leave approved and cover queue updated.',
                                  'چھٹی منظور ہو گئی اور متبادل قطار اپ ڈیٹ ہو گئی۔',
                                ),
                        child: Text(_t(context, 'Approve', 'منظور کریں')),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: Key('staff-leave-reject-${leave.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('staff-leave-decide-${leave.id}');
                                    await widget.repository.decideLeave(
                                      leave.id,
                                      StaffDecisionDraft(operationId: op, decision: 'reject', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('staff-leave-decide-${leave.id}');
                                  },
                                  'Leave rejected.',
                                  'چھٹی مسترد ہو گئی۔',
                                ),
                        child: Text(_t(context, 'Reject', 'مسترد کریں')),
                      ),
                    ]),
                ],
              ),
            ),
          ),
      const SizedBox(height: 6),
      if (_overview.balances.isEmpty)
        Text(_t(context, 'No leave balances yet.', 'ابھی چھٹی کا بیلنس نہیں۔'), key: const Key('staff-empty-balances'))
      else
        for (final balance in _overview.balances)
          Text('${balance.staffId} · ${balance.leaveType}: ${balance.used}/${balance.entitlement} (${balance.remaining})',
              key: Key('staff-balance-${balance.staffId}-${balance.leaveType}')),
      if (_overview.substitutions.isNotEmpty) ...<Widget>[
        const SizedBox(height: 6),
        Text(_t(context, 'Substitution queue', 'متبادل اساتذہ کی قطار'), style: Theme.of(context).textTheme.titleSmall),
        for (final item in _overview.substitutions)
          Text('${item.staffId} · ${item.date} · ${item.note}', key: Key('staff-substitution-${item.id}')),
      ],
    ]);
  }

  Widget _requestsSection(BuildContext context) {
    return _section(_t(context, 'Self-service requests', 'خود خدمت درخواستیں'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('staff-req-staff', 'reqStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('staff-req-kind', 'reqKind', _t(context, 'Kind: leave_letter, experience, salary', 'قسم'))),
        ]),
        _field('staff-req-note', 'reqNote', _t(context, 'Note', 'نوٹ')),
        _field('staff-decision-reason', 'decisionReason', _t(context, 'Decision reason', 'فیصلے کی وجہ')),
        FilledButton(
          key: const Key('staff-req-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('reqStaff').text.trim();
                      if (staffId.isEmpty) {
                        throw const StaffRepositoryException('invalid_request', 'Enter the staff id.');
                      }
                      final op = _opId('staff-req');
                      await widget.repository.createRequest(StaffRequestDraft(
                        operationId: op,
                        staffId: staffId,
                        kind: _ctl('reqKind').text.trim(),
                        note: _ctl('reqNote').text.trim(),
                      ));
                      _ops.remove('staff-req');
                    },
                    'Self-service request saved.',
                    'خود خدمت درخواست محفوظ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Create request', 'درخواست بنائیں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.requests.isEmpty)
        Text(_t(context, 'No self-service requests yet.', 'ابھی کوئی خود خدمت درخواست نہیں۔'), key: const Key('staff-empty-requests'))
      else
        for (final request in _overview.requests)
          Card(
            key: Key('staff-request-${request.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${request.staffId} · ${request.kind} · ${request.status}'),
                  if (request.template.isNotEmpty) SelectableText(request.template),
                  if (widget.canWrite && request.status == 'pending')
                    Row(children: <Widget>[
                      OutlinedButton(
                        key: Key('staff-request-approve-${request.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('staff-request-decide-${request.id}');
                                    await widget.repository.decideRequest(
                                      request.id,
                                      StaffDecisionDraft(operationId: op, decision: 'approve', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('staff-request-decide-${request.id}');
                                  },
                                  'Request approved and letter prepared.',
                                  'درخواست منظور اور خط تیار ہو گیا۔',
                                ),
                        child: Text(_t(context, 'Approve', 'منظور کریں')),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: Key('staff-request-reject-${request.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('staff-request-decide-${request.id}');
                                    await widget.repository.decideRequest(
                                      request.id,
                                      StaffDecisionDraft(operationId: op, decision: 'reject', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('staff-request-decide-${request.id}');
                                  },
                                  'Request rejected.',
                                  'درخواست مسترد ہو گئی۔',
                                ),
                        child: Text(_t(context, 'Reject', 'مسترد کریں')),
                      ),
                    ]),
                ],
              ),
            ),
          ),
    ]);
  }

  Widget _alertsSection(BuildContext context) {
    final delivery = NotificationDeliveryScope.maybeOf(context);
    return _section(_t(context, 'Contract expiry alerts', 'معاہدے کے اختتام کے الرٹس'), <Widget>[
      if (widget.canWrite)
        FilledButton(
          key: const Key('staff-alerts-run'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('staff-alert');
                      final title = _t(context, 'Contract expiry alerts', 'معاہدے کے اختتام کے الرٹس');
                      final alerts = await widget.repository.runContractAlerts(StaffAlertDraft(
                        operationId: op,
                        asOfDate: _ctl('alertDate').text.trim(),
                      ));
                      if (alerts.isNotEmpty) {
                        await delivery?.deliver(
                          category: NotificationCategory.announcements,
                          title: title,
                          body: '${alerts.length} contract expiry alert(s) raised.',
                        );
                      }
                      _ops.remove('staff-alert');
                    },
                    'Contract expiry alerts checked.',
                    'معاہدے کے اختتام کے الرٹس چیک ہو گئے۔',
                  ),
          child: Text(_t(context, 'Run expiry alerts', 'الرٹس چلائیں')),
        ),
      if (_overview.contractAlerts.isEmpty)
        Text(_t(context, 'No contract expiry alerts yet.', 'ابھی کوئی الرٹ نہیں۔'), key: const Key('staff-empty-alerts'))
      else
        for (final alert in _overview.contractAlerts)
          Text('${alert.legalName} (${alert.employeeNumber}) · ${alert.contractEndDate} · ${alert.daysLeft} ${_t(context, 'days left', 'دن باقی')}',
              key: Key('staff-alert-${alert.staffId}')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = <Widget>[
      if (!widget.canWrite)
        _banner('staff-readonly', _t(context, 'Read-only: your role can view staff records but not change them.', 'صرف مطالعہ: آپ کا کردار عملے کے ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔')),
      if (_pendingCount > 0)
        _banner('staff-pending-banner', _t(context, '$_pendingCount staff change(s) queued offline. Retry uses the same operation id.', '$_pendingCount عملے کی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
      if (_notice != null) _banner('staff-notice', _notice!),
      if (_actionError != null) _banner('staff-action-error', _actionError!, error: true),
      if (_conflict)
        _banner('staff-conflict-banner', _t(context, 'Server refused the change. Review the latest state before retrying.', 'سرور نے تبدیلی مسترد کر دی۔ دوبارہ کوشش سے پہلے تازہ حالت دیکھیں۔'), error: true),
      if (_loading)
        const Expanded(child: Center(key: Key('staff-loading'), child: CircularProgressIndicator()))
      else if (_permissionDenied)
        Expanded(child: Center(key: const Key('staff-permission-denied'), child: Text(_t(context, 'You do not have permission to open staff records.', 'آپ کو عملے کے ریکارڈ کھولنے کی اجازت نہیں۔'))))
      else if (_error != null)
        Expanded(
          child: Column(
            key: const Key('staff-load-error'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(_error!),
              const SizedBox(height: 8),
              OutlinedButton(key: const Key('staff-retry'), onPressed: _load, child: Text(_t(context, 'Retry', 'دوبارہ کوشش'))),
            ],
          ),
        )
      else
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _profilesSection(context),
                _documentsSection(context),
                _attendanceSection(context),
                _leaveSection(context),
                _requestsSection(context),
                _alertsSection(context),
              ],
            ),
          ),
        ),
    ];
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
                      _t(context, 'Staff records and leave', 'عملے کے ریکارڈ اور چھٹیاں'),
                      key: const Key('staff-title'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('staff-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync', 'مطابقت')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...body,
            ],
          ),
        ),
      ),
    );
  }
}
