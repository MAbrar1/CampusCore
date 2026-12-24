import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'admissions_models.dart';
import 'admissions_repository.dart';

/// FAM-02: documents and OCR confirmation, editable merit rules, seat capacity
/// with timed waitlist offers, and duplicate/fraud screening. English and Urdu
/// strings are chosen from the active locale without new generated keys.
class AdmissionRulesPanel extends StatefulWidget {
  const AdmissionRulesPanel({
    super.key,
    required this.repository,
    required this.enquiries,
    this.canWrite = false,
    this.queue,
    this.onPendingChanged,
  });

  final AdmissionsRulesRepository repository;
  final List<AdmissionEnquiry> enquiries;
  final bool canWrite;
  final AdmissionsQueue? queue;
  final VoidCallback? onPendingChanged;

  @override
  State<AdmissionRulesPanel> createState() => _AdmissionRulesPanelState();
}

class _AdmissionRulesPanelState extends State<AdmissionRulesPanel> {
  int _section = 0;
  bool _loading = true;
  String? _error;
  String? _status;

  AdmissionMeritRule _rule = const AdmissionMeritRule();
  AdmissionPublishedMerit? _published;
  List<AdmissionMeritRow> _merit = const [];
  List<AdmissionSeatSummary> _seats = const [];
  List<AdmissionScreeningResult> _screenings = const [];
  AdmissionDocumentChecklist? _checklist;
  AdmissionScreeningResult? _lastScreen;
  String _enquiryId = '';

  final TextEditingController _testWeight = TextEditingController(text: '50');
  final TextEditingController _interviewWeight = TextEditingController(text: '50');
  final TextEditingController _seatClass = TextEditingController();
  final TextEditingController _seatCount = TextEditingController();
  final TextEditingController _docKind = TextEditingController(text: 'b_form');
  final TextEditingController _docName = TextEditingController(text: 'b_form.jpg');
  final TextEditingController _docHash = TextEditingController();
  late final TextEditingController _ocrName;
  late final TextEditingController _ocrGuardian;
  final TextEditingController _dob = TextEditingController();
  final TextEditingController _noteName = TextEditingController();
  final TextEditingController _noteDob = TextEditingController();
  late final TextEditingController _notePhone;
  final TextEditingController _noteDetail = TextEditingController();
  bool _blind = false;
  String _docOp = 'doc-${DateTime.now().toUtc().microsecondsSinceEpoch}';
  String _waitlistOp = 'wl-${DateTime.now().toUtc().microsecondsSinceEpoch}';
  String _screenOp = 'screen-${DateTime.now().toUtc().microsecondsSinceEpoch}';
  final Map<String, String> _offerOps = {};
  bool _ocrNameConfirmed = false;
  bool _ocrGuardianConfirmed = false;
  bool _docChecked = false;
  String _noteKind = 'expulsion';
  String _tieBreakValue = 'name_reference';

  @override
  void initState() {
    super.initState();
    if (widget.enquiries.isNotEmpty) {
      _enquiryId = widget.enquiries.first.id;
      _ocrName = TextEditingController(text: widget.enquiries.first.childName);
      _ocrGuardian = TextEditingController(text: widget.enquiries.first.guardianName);
      _notePhone = TextEditingController(text: widget.enquiries.first.guardianPhone);
    } else {
      _ocrName = TextEditingController();
      _ocrGuardian = TextEditingController();
      _notePhone = TextEditingController();
    }
    final day = DateTime.now().toUtc();
    _dob.text = '${day.year - 10}-01-01';
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _testWeight, _interviewWeight, _seatClass, _seatCount, _docKind,
      _docName, _docHash, _ocrName, _ocrGuardian, _dob, _noteName, _noteDob, _notePhone, _noteDetail,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _isUrdu => AppLocalizations.of(context).localeName.startsWith('ur');
  String _t(String en, String ur) => _isUrdu ? ur : en;
  AdmissionsQueue? get _queue => widget.queue?.rulesRepository != null ? widget.queue : null;

  Future<AdmissionDocumentRecord?> _sendDocument({
    required String kind,
    required String fileName,
    required String fileHash,
    required List<AdmissionOcrField> ocrFields,
    required bool checked,
  }) async {
    final queue = _queue;
    if (queue != null) {
      return queue.confirmDocument(
        _enquiryId,
        kind: kind,
        fileName: fileName,
        fileHash: fileHash,
        ocrFields: ocrFields,
        checked: checked,
        operationId: _docOp,
      );
    }
    return widget.repository.confirmDocument(
      _enquiryId,
      kind: kind,
      fileName: fileName,
      fileHash: fileHash,
      ocrFields: ocrFields,
      checked: checked,
      operationId: _docOp,
    );
  }

  Future<AdmissionWaitlistEntry?> _sendWaitlistAdd() async {
    final queue = _queue;
    if (queue != null) {
      return queue.addToWaitlist(widget.enquiries.first.id, operationId: _waitlistOp);
    }
    return widget.repository.addToWaitlist(widget.enquiries.first.id, operationId: _waitlistOp);
  }

  Future<AdmissionWaitlistEntry?> _sendAccept(String entryId) async {
    final operationId = _offerOperationId(entryId, 'wl-accept');
    final queue = _queue;
    if (queue != null) return queue.acceptOffer(entryId, operationId: operationId);
    return widget.repository.acceptOffer(entryId);
  }

  Future<AdmissionWaitlistEntry?> _sendDecline(String entryId) async {
    final operationId = _offerOperationId(entryId, 'wl-decline');
    final queue = _queue;
    if (queue != null) return queue.declineOffer(entryId, operationId: operationId);
    return widget.repository.declineOffer(entryId);
  }

  Future<AdmissionScreeningResult?> _sendScreen(AdmissionEnquiry enquiry) async {
    final queue = _queue;
    if (queue != null) {
      return queue.screen(
        enquiryId: _enquiryId,
        childName: enquiry.childName,
        childDob: _dob.text.trim(),
        guardianPhone: enquiry.guardianPhone,
        familyId: enquiry.familyId,
        operationId: _screenOp,
      );
    }
    return widget.repository.screen(
      enquiryId: _enquiryId,
      childName: enquiry.childName,
      childDob: _dob.text.trim(),
      guardianPhone: enquiry.guardianPhone,
      familyId: enquiry.familyId,
      operationId: _screenOp,
    );
  }

  String _offerOperationId(String entryId, String prefix) =>
      _offerOps.putIfAbsent(entryId, () => '$prefix-${DateTime.now().toUtc().microsecondsSinceEpoch}');

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rule = await widget.repository.meritRule();
      final published = await widget.repository.publishedMerit();
      final merit = await widget.repository.merit();
      final seats = await widget.repository.seats();
      final screenings = await widget.repository.listScreenings();
      AdmissionDocumentChecklist? checklist;
      if (_enquiryId.isNotEmpty) {
        checklist = await widget.repository.documentChecklist(_enquiryId);
      }
      if (!mounted) return;
      setState(() {
        _rule = rule;
        _testWeight.text = '${rule.testWeight}';
        _interviewWeight.text = '${rule.interviewWeight}';
        _blind = rule.blindMarking;
        _tieBreakValue = rule.tieBreak;
        _published = published;
        _merit = merit;
        _seats = seats;
        _screenings = screenings;
        _checklist = checklist;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _run(Future<bool> Function() action, String done, {String? queued}) async {
    setState(() {
      _status = null;
      _error = null;
    });
    try {
      final isQueued = await action();
      if (!mounted) return;
      setState(() => _status = isQueued
          ? (queued ??
              _t('Saved on this device. It will send when the connection returns.',
                  'اسی ڈیوائس پر محفوظ ہو گیا۔ کنکشن آنے پر بھیج دیا جائے گا۔'))
          : done);
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in [
              (0, _t('Documents', 'دستاویزات'), Icons.folder_copy_outlined),
              (1, _t('Merit rules', 'میرٹ قواعد'), Icons.rule_outlined),
              (2, _t('Seats & waitlist', 'نشستیں اور ویٹ لسٹ'), Icons.event_seat_outlined),
              (3, _t('Screening', 'جانچ'), Icons.policy_outlined),
            ])
              ChoiceChip(
                key: ValueKey('admission-rules-section-${entry.$1}'),
                selected: _section == entry.$1,
                avatar: Icon(entry.$3, size: 18),
                label: Text(entry.$2),
                onSelected: (_) => setState(() => _section = entry.$1),
              ),
            IconButton(
              key: const ValueKey('admission-rules-refresh'),
              tooltip: _t('Refresh', 'تازہ کریں'),
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_status != null) ...[
          const SizedBox(height: 8),
          Text(_status!, key: const ValueKey('admission-rules-status'), style: TextStyle(color: theme.colorScheme.primary)),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, key: const ValueKey('admission-rules-error'), style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: CampusCoreSpacing.x2),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _section == 0
                  ? _documents(context)
                  : _section == 1
                      ? _meritRules(context)
                      : _section == 2
                          ? _seatSection(context)
                          : _screening(context),
        ),
      ],
    );
  }

  Widget _enquiryPicker() {
    if (widget.enquiries.isEmpty) {
      return Text(_t('No enquiries yet.', 'ابھی کوئی انکوائری نہیں۔'));
    }
    return DropdownButtonFormField<String>(
      key: const ValueKey('admission-rules-enquiry'),
      initialValue: widget.enquiries.any((e) => e.id == _enquiryId) ? _enquiryId : widget.enquiries.first.id,
      decoration: InputDecoration(labelText: _t('Applicant', 'درخواست دہندہ')),
      items: [
        for (final e in widget.enquiries)
          DropdownMenuItem(value: e.id, child: Text('${e.childName} · ${e.reference}')),
      ],
      onChanged: (value) async {
        if (value == null) return;
        final picked = widget.enquiries.firstWhere((e) => e.id == value);
        setState(() {
          _enquiryId = value;
          _ocrName.text = picked.childName;
          _ocrGuardian.text = picked.guardianName;
          _notePhone.text = picked.guardianPhone;
        });
        await _run(() async {
          final list = await widget.repository.documentChecklist(value);
          if (mounted) setState(() => _checklist = list);
          return false;
        }, _t('Checklist loaded', 'فہرست لوڈ ہو گئی'));
      },
    );
  }

  Widget _documents(BuildContext context) {
    final checklist = _checklist;
    return ListView(
      children: [
        _enquiryPicker(),
        const SizedBox(height: CampusCoreSpacing.x3),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_t('Document checklist', 'دستاویزات کی فہرست'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (checklist == null)
                  Text(_t('Select an applicant to see the checklist.', 'فہرست دیکھنے کے لیے درخواست دہندہ منتخب کریں۔'))
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in checklist.items)
                        Chip(
                          key: ValueKey('admission-doc-item-${item.kind}'),
                          avatar: Icon(item.present ? Icons.check_circle : Icons.radio_button_unchecked,
                              color: item.present ? Colors.green : null, size: 18),
                          label: Text('${item.kind}${item.present ? '' : ' · ${_t('missing', 'غیر حاضر')}'}'),
                        ),
                    ],
                  ),
                if (checklist != null && checklist.complete)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_t('All required documents are present.', 'تمام مطلوبہ دستاویزات موجود ہیں۔'),
                        style: TextStyle(color: Theme.of(context).colorScheme.primary)),
                  ),
              ],
            ),
          ),
        ),
        if (widget.canWrite) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_t('Confirm document & OCR fields', 'دستاویز اور او سی آر خانے کی تصدیق'),
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-doc-kind'),
                    controller: _docKind,
                    decoration: InputDecoration(labelText: _t('Document kind', 'دستاویز کی قسم')),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-doc-name'),
                    controller: _docName,
                    decoration: InputDecoration(labelText: _t('File name', 'فائل کا نام')),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-doc-hash'),
                    controller: _docHash,
                    decoration: InputDecoration(labelText: _t('File hash (hex)', 'فائل ہیش (ہیکس)')),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-doc-ocr-name'),
                    controller: _ocrName,
                    decoration: InputDecoration(
                      labelText: _t('OCR child name (confidence 82%)', 'او سی آر بچے کا نام (اعتماد 82%)'),
                    ),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('admission-doc-confirm-name'),
                    contentPadding: EdgeInsets.zero,
                    value: _ocrNameConfirmed,
                    title: Text(_t('I checked the child name', 'میں نے بچے کا نام جانچ لیا')),
                    onChanged: (v) => setState(() => _ocrNameConfirmed = v ?? false),
                  ),
                  TextField(
                    key: const ValueKey('admission-doc-ocr-guardian'),
                    controller: _ocrGuardian,
                    decoration: InputDecoration(
                      labelText: _t('OCR guardian name (confidence 58%)', 'او سی آر سرپرست کا نام (اعتماد 58%)'),
                    ),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('admission-doc-confirm-guardian'),
                    contentPadding: EdgeInsets.zero,
                    value: _ocrGuardianConfirmed,
                    title: Text(_t('I checked the guardian name', 'میں نے سرپرست کا نام جانچ لیا')),
                    onChanged: (v) => setState(() => _ocrGuardianConfirmed = v ?? false),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('admission-doc-confirm-checked'),
                    contentPadding: EdgeInsets.zero,
                    value: _docChecked,
                    title: Text(_t('I checked this document', 'میں نے یہ دستاویز جانچ لی')),
                    onChanged: (v) => setState(() => _docChecked = v ?? false),
                  ),
                  FilledButton(
                    key: const ValueKey('admission-doc-save'),
                    onPressed: _enquiryId.isEmpty || !_docChecked || !_ocrNameConfirmed || !_ocrGuardianConfirmed
                        ? null
                        : () => _run(() async {
                              final record = await _sendDocument(
                                kind: _docKind.text.trim(),
                                fileName: _docName.text.trim(),
                                fileHash: _docHash.text.trim(),
                                ocrFields: [
                                  AdmissionOcrField(field: 'childName', value: _ocrName.text.trim(), confidence: 82, confirmed: _ocrNameConfirmed),
                                  AdmissionOcrField(field: 'guardianName', value: _ocrGuardian.text.trim(), confidence: 58, confirmed: _ocrGuardianConfirmed),
                                ],
                                checked: _docChecked,
                              );
                              if (record == null) {
                                widget.onPendingChanged?.call();
                                return true;
                              }
                              final list = await widget.repository.documentChecklist(_enquiryId);
                              if (mounted) {
                                setState(() {
                                  _checklist = list;
                                  _docOp = 'doc-${DateTime.now().toUtc().microsecondsSinceEpoch}';
                                });
                              }
                              return false;
                            }, _t('Document confirmed', 'دستاویز کی تصدیق ہو گئی')),
                    child: Text(_t('Confirm document', 'دستاویز کی تصدیق کریں')),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (checklist != null && checklist.documents.isNotEmpty) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(_t('Accepted documents', 'قبول شدہ دستاویزات'), style: Theme.of(context).textTheme.titleMedium),
          for (final d in checklist.documents)
            Card(
              key: ValueKey('admission-doc-record-${d.kind}'),
              child: ListTile(
                leading: const Icon(Icons.verified_outlined),
                title: Text('${d.kind} · ${d.fileName}'),
                subtitle: Text('${_t('confirmed by', 'تصدیق کنندہ')} ${d.confirmedBy} · ${d.fileHash.substring(0, d.fileHash.length.clamp(0, 12))}'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _meritRules(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_t('Merit formula rule', 'میرٹ فارمولا قاعدہ'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('admission-merit-test-weight'),
                        controller: _testWeight,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: _t('Test weight %', 'ٹیسٹ وزن %')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('admission-merit-interview-weight'),
                        controller: _interviewWeight,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: _t('Interview weight %', 'انٹرویو وزن %')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const ValueKey('admission-merit-tiebreak'),
                  initialValue: _tieBreakValue,
                  decoration: InputDecoration(labelText: _t('Tie-break rule', 'برابری کا قاعدہ')),
                  items: [
                    DropdownMenuItem(value: 'name_reference', child: Text(_t('Name, then reference', 'نام، پھر حوالہ'))),
                    DropdownMenuItem(value: 'test_score', child: Text(_t('Higher test score', 'زیادہ ٹیسٹ نمبر'))),
                    DropdownMenuItem(value: 'interview_score', child: Text(_t('Higher interview score', 'زیادہ انٹرویو نمبر'))),
                    DropdownMenuItem(value: 'reference', child: Text(_t('Reference number', 'حوالہ نمبر'))),
                  ],
                  onChanged: (v) => setState(() => _tieBreakValue = v ?? 'name_reference'),
                ),
                SwitchListTile(
                  key: const ValueKey('admission-merit-blind'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(_t('Blind marking before publication', 'اشاعت سے پہلے خفیہ جانچ')),
                  value: _blind,
                  onChanged: widget.canWrite ? (v) => setState(() => _blind = v) : null,
                ),
                Text(_t('Revision ${_rule.revision}', 'نظرثانی ${_rule.revision}')),
                if (_rule.published)
                  Text(_t('Published', 'شائع شدہ') + ' · ${_rule.publishedBy}'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (widget.canWrite)
                      FilledButton(
                        key: const ValueKey('admission-merit-save'),
                        onPressed: () => _run(() async {
                          final saved = await widget.repository.saveMeritRule(AdmissionMeritRule(
                            testWeight: int.tryParse(_testWeight.text.trim()) ?? 50,
                            interviewWeight: int.tryParse(_interviewWeight.text.trim()) ?? 50,
                            tieBreak: _tieBreakValue,
                            blindMarking: _blind,
                          ));
                          final merit = await widget.repository.merit();
                          if (mounted) {
                            setState(() {
                              _rule = saved;
                              _merit = merit;
                            });
                          }
                          return false;
                        }, _t('Merit rule saved', 'میرٹ قاعدہ محفوظ ہو گیا')),
                        child: Text(_t('Save rule', 'قاعدہ محفوظ کریں')),
                      ),
                    if (widget.canWrite)
                      OutlinedButton(
                        key: const ValueKey('admission-merit-publish'),
                        onPressed: () => _run(() async {
                          final snap = await widget.repository.publishMerit();
                          final rule = await widget.repository.meritRule();
                          if (mounted) {
                            setState(() {
                              _published = snap;
                              _rule = rule;
                            });
                          }
                          return false;
                        }, _t('Merit list published', 'میرٹ لسٹ شائع ہو گئی')),
                        child: Text(_t('Publish merit list', 'میرٹ لسٹ شائع کریں')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        if (_published != null)
          Card(
            key: const ValueKey('admission-merit-published'),
            child: ListTile(
              leading: const Icon(Icons.verified_outlined),
              title: Text('${_t('Published merit', 'شائع شدہ میرٹ')} v${_published!.version}'),
              subtitle: Text('${_published!.publishedBy} · ${_published!.rows.length} ${_t('rows', 'قطاریں')}'),
            ),
          ),
        if (_merit.isEmpty)
          Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Text(_t('No scores yet.', 'ابھی کوئی نمبر نہیں۔')),
          )
        else
          for (var i = 0; i < _merit.length; i++)
            Card(
              key: ValueKey('admission-merit-row-${_merit[i].enquiryId}'),
              child: ListTile(
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Row(
                  children: [
                    Expanded(child: Text(_merit[i].childName)),
                    if (_merit[i].blind)
                      Chip(label: Text(_t('blind', 'خفیہ'))),
                  ],
                ),
                subtitle: Text('${_merit[i].reference} · ${_t('test', 'ٹیسٹ')} ${(_merit[i].testAvgX100 / 100).toStringAsFixed(2)} · '
                    '${_t('interview', 'انٹرویو')} ${(_merit[i].interviewAvgX100 / 100).toStringAsFixed(2)}'),
                trailing: Text('${(_merit[i].totalX100 / 100).toStringAsFixed(2)}',
                    style: theme.textTheme.titleMedium),
              ),
            ),
      ],
    );
  }

  Widget _seatSection(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      children: [
        if (widget.canWrite)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_t('Set class capacity', 'کلاس کی گنجائش مقرر کریں'), style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('admission-seat-class'),
                          controller: _seatClass,
                          decoration: InputDecoration(labelText: _t('Class', 'کلاس')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('admission-seat-count'),
                          controller: _seatCount,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: _t('Seats', 'نشستیں')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const ValueKey('admission-seat-save'),
                    onPressed: () => _run(() async {
                      await widget.repository.setSeatCapacity(
                        _seatClass.text.trim(),
                        int.tryParse(_seatCount.text.trim()) ?? 0,
                      );
                      final seats = await widget.repository.seats();
                      if (mounted) setState(() => _seats = seats);
                      return false;
                    }, _t('Capacity saved', 'گنجائش محفوظ ہو گئی')),
                    child: Text(_t('Save capacity', 'گنجائش محفوظ کریں')),
                  ),
                ],
              ),
            ),
          ),
        if (widget.canWrite && widget.enquiries.isNotEmpty) ...[
          const SizedBox(height: CampusCoreSpacing.x2),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Row(
                children: [
                  Expanded(child: Text(_t('Add an applicant to the class waitlist', 'درخواست دہندہ کو ویٹ لسٹ میں شامل کریں'))),
                  FilledButton(
                    key: const ValueKey('admission-waitlist-add'),
                    onPressed: () => _run(() async {
                      final entry = await _sendWaitlistAdd();
                      if (entry == null) {
                        widget.onPendingChanged?.call();
                        return true;
                      }
                      final seats = await widget.repository.seats();
                      if (mounted) {
                        setState(() {
                          _seats = seats;
                          _waitlistOp = 'wl-${DateTime.now().toUtc().microsecondsSinceEpoch}';
                        });
                      }
                      return false;
                    }, _t('Added to waitlist', 'ویٹ لسٹ میں شامل ہو گیا')),
                    child: Text(_t('Add to waitlist', 'ویٹ لسٹ میں شامل کریں')),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: CampusCoreSpacing.x2),
        if (_seats.isEmpty)
          Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Text(_t('No class seats configured.', 'کوئی کلاس گنجائش مقرر نہیں۔')),
          )
        else
          for (final s in _seats)
            Card(
              key: ValueKey('admission-seat-${s.classLabel}'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(s.classLabel, style: theme.textTheme.titleMedium)),
                        Text('${_t('Seats', 'نشستیں')} ${s.occupied}/${s.capacity} · ${_t('free', 'خالی')} ${s.available}'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (s.waitlist.isEmpty)
                      Text(_t('Waitlist is empty.', 'ویٹ لسٹ خالی ہے۔'), style: theme.textTheme.bodySmall),
                    for (final w in s.waitlist)
                      ListTile(
                        key: ValueKey('admission-waitlist-${w.id}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${w.childName} · ${w.reference}'),
                        subtitle: Text('${w.status}${w.expiresAt == null ? '' : ' · ${_t('expires', 'ختم')} ${w.expiresAt!.toLocal()}'}'),
                        trailing: w.activeOffer && widget.canWrite
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    key: ValueKey('admission-offer-accept-${w.id}'),
                                    onPressed: () => _run(() async {
                                      final entry = await _sendAccept(w.id);
                                      if (entry == null) {
                                        widget.onPendingChanged?.call();
                                        return true;
                                      }
                                      _offerOps.remove(w.id);
                                      final seats = await widget.repository.seats();
                                      if (mounted) setState(() => _seats = seats);
                                      return false;
                                    }, _t('Offer accepted', 'پیشکش قبول')),
                                    child: Text(_t('Accept', 'قبول')),
                                  ),
                                  TextButton(
                                    key: ValueKey('admission-offer-decline-${w.id}'),
                                    onPressed: () => _run(() async {
                                      final entry = await _sendDecline(w.id);
                                      if (entry == null) {
                                        widget.onPendingChanged?.call();
                                        return true;
                                      }
                                      _offerOps.remove(w.id);
                                      final seats = await widget.repository.seats();
                                      if (mounted) setState(() => _seats = seats);
                                      return false;
                                    }, _t('Offer declined', 'پیشکش مسترد')),
                                    child: Text(_t('Decline', 'مسترد')),
                                  ),
                                ],
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Widget _screening(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_t('Duplicate & fraud screening', 'نقل اور فراڈ کی جانچ'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                _enquiryPicker(),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('admission-screen-dob'),
                  controller: _dob,
                  decoration: InputDecoration(labelText: _t('Child date of birth', 'بچے کی تاریخ پیدائش')),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('admission-screen-class'),
                        controller: _seatClass,
                        decoration: InputDecoration(labelText: _t('Class for seats (optional)', 'نشستوں کے لیے کلاس (اختیاری)')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const ValueKey('admission-screen-run'),
                  onPressed: _enquiryId.isEmpty
                      ? null
                      : () => _run(() async {
                            final e = widget.enquiries.firstWhere((x) => x.id == _enquiryId);
                            final result = await _sendScreen(e);
                            if (result == null) {
                              widget.onPendingChanged?.call();
                              return true;
                            }
                            final list = await widget.repository.listScreenings();
                            if (mounted) {
                              setState(() {
                                _lastScreen = result;
                                _screenings = list;
                                _screenOp = 'screen-${DateTime.now().toUtc().microsecondsSinceEpoch}';
                              });
                            }
                            return false;
                          }, _t('Screening complete', 'جانچ مکمل')),
                  icon: const Icon(Icons.search),
                  label: Text(_t('Run screening', 'جانچ چلائیں')),
                ),
                if (_lastScreen != null) ...[
                  const SizedBox(height: 8),
                  Text(_lastScreen!.flags.isEmpty
                      ? _t('No flags found.', 'کوئی نشان نہیں ملا۔')
                      : '${_lastScreen!.flags.length} ${_t('flags', 'نشانات')} · ${_t('risk', 'خطرہ')} ${_lastScreen!.riskScore}'),
                  for (final f in _lastScreen!.flags)
                    ListTile(
                      key: ValueKey('admission-screen-flag-${f.code}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.flag_outlined,
                          color: f.severity == 'high' ? theme.colorScheme.error : Colors.orange),
                      title: Text('${f.code} · ${f.severity}'),
                      subtitle: Text('${f.message}${f.evidence.isEmpty ? '' : ' · ${f.evidence}'}'),
                    ),
                ],
              ],
            ),
          ),
        ),
        if (widget.canWrite) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_t('Add verified inter-school note', 'تصدیق شدہ بین المدارس نوٹ شامل کریں'), style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-note-name'),
                    controller: _noteName,
                    decoration: InputDecoration(labelText: _t('Child name', 'بچے کا نام')),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-note-dob'),
                    controller: _noteDob,
                    decoration: InputDecoration(labelText: _t('Date of birth (optional)', 'تاریخ پیدائش (اختیاری)')),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-note-phone'),
                    controller: _notePhone,
                    decoration: InputDecoration(labelText: _t('Guardian phone (optional)', 'سرپرست کا فون (اختیاری)')),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('admission-note-kind'),
                    initialValue: _noteKind,
                    decoration: InputDecoration(labelText: _t('Note kind', 'نوٹ کی قسم')),
                    items: [
                      DropdownMenuItem(value: 'expulsion', child: Text(_t('Prior expulsion', 'سابقہ اخراج'))),
                      DropdownMenuItem(value: 'dues', child: Text(_t('Prior dues', 'سابقہ واجبات'))),
                    ],
                    onChanged: (v) => setState(() => _noteKind = v ?? 'expulsion'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('admission-note-detail'),
                    controller: _noteDetail,
                    maxLines: 2,
                    decoration: InputDecoration(labelText: _t('Verified detail', 'تصدیق شدہ تفصیل')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const ValueKey('admission-note-save'),
                    onPressed: () => _run(() async {
                      await widget.repository.addSchoolNote(
                        childName: _noteName.text.trim(),
                        childDob: _noteDob.text.trim(),
                        guardianPhone: _notePhone.text.trim(),
                        kind: _noteKind,
                        detail: _noteDetail.text.trim(),
                      );
                      _noteName.clear();
                      _noteDob.clear();
                      _noteDetail.clear();
                      return false;
                    }, _t('Verified note saved', 'تصدیق شدہ نوٹ محفوظ ہو گیا')),
                    child: Text(_t('Save verified note', 'تصدیق شدہ نوٹ محفوظ کریں')),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_screenings.isNotEmpty) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(_t('Recent screenings', 'حالیہ جانچ'), style: theme.textTheme.titleMedium),
          for (final r in _screenings.reversed.take(10))
            Card(
              key: ValueKey('admission-screening-${r.id}'),
              child: ListTile(
                leading: Icon(Icons.shield_outlined,
                    color: r.flags.isEmpty ? Colors.green : theme.colorScheme.error),
                title: Text(r.childName),
                subtitle: Text('${r.flags.isEmpty ? _t('Clean', 'صاف') : r.flags.map((f) => f.code).join(', ')} · ${r.checkedBy}'),
                trailing: Text('${r.riskScore}'),
              ),
            ),
        ],
      ],
    );
  }
}
