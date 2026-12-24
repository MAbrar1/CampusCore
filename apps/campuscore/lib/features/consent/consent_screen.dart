import 'package:flutter/material.dart';

import 'consent_models.dart';
import 'consent_repository.dart';

/// Consent registry, data-subject request desk, policy library and legal pack
/// screen (FAM-14: O-05, O-06, O-04, O-08).
///
/// Each section is shown only with its own read permission and its forms only
/// with the matching write permission. Changes queue offline under a stable
/// operation id and replay on retry. Consent, acknowledgements and legal
/// templates are append-only on the server.
class ConsentScreen extends StatefulWidget {
  const ConsentScreen({
    super.key,
    required this.repository,
    this.canConsent = true,
    this.canConsentWrite = true,
    this.canDSR = true,
    this.canDSRWrite = true,
    this.canPolicy = true,
    this.canPolicyWrite = true,
    this.canLegal = true,
    this.canLegalWrite = true,
    this.forceUrdu,
  });

  final ConsentRepository repository;
  final bool canConsent;
  final bool canConsentWrite;
  final bool canDSR;
  final bool canDSRWrite;
  final bool canPolicy;
  final bool canPolicyWrite;
  final bool canLegal;
  final bool canLegalWrite;
  final bool? forceUrdu;

  @override
  State<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends State<ConsentScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _actionError;
  bool _conflict = false;
  int _pendingCount = 0;
  ConsentOverview _overview = const ConsentOverview();
  bool _mediaIncluded = false;
  bool _requiresAck = true;
  bool _policyAck = true;

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const Map<String, String> _defaults = <String, String>{
    'cSubjectType': 'student',
    'cDecision': 'granted',
    'cPolicyVersion': 'v1',
    'dSubjectType': 'student',
    'dKind': 'access',
    'eAction': 'note',
    'lKind': 'privacy_notice',
    'rvDecision': 'approved',
  };

  static const List<String> _fieldNames = <String>[
    'cSubjectType', 'cSubjectId', 'cPurpose', 'cScope', 'cPolicyVersion', 'cDecision', 'cProof', 'cExpiresAt',
    'dRequester', 'dContact', 'dSubjectType', 'dSubjectId', 'dKind', 'dDetails', 'dDueAt',
    'eRequestId', 'eAction', 'eNote', 'eExportName',
    'pKey', 'pTitle', 'pBody',
    'lKind', 'lTitle', 'lBody', 'lFields', 'rvTemplateId', 'rvDecision', 'rvNote',
  ];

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

  bool get _readOnly =>
      !widget.canConsentWrite &&
      !widget.canDSRWrite &&
      !widget.canPolicyWrite &&
      !widget.canLegalWrite;

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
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
      });
    } on ConsentRepositoryException catch (error) {
      if (!mounted) return;
      if (silent) {
        setState(() => _pendingCount = widget.repository.pending().pendingCount);
        return;
      }
      setState(() {
        _loading = false;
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
        _error = _t(context, 'Consent records did not load. Check the connection and try again.', 'رضامت کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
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
    ConsentFlushResult result;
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
        _notice = _t(context, 'Queued consent changes synced.', 'قطار میں موجود رضامت کی تبدیلیاں مطابقت پذیر ہو گئیں۔');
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
    final consentError = error is ConsentRepositoryException ? error : null;
    setState(() {
      if (consentError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = consentError?.message ?? _t(context, 'The consent action failed. Try again.', 'رضامت کی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = consentError?.isRuleConflict ?? false;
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

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _check(String key, String label, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
        key: Key(key),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (next) => setState(() => onChanged(next ?? false)),
        title: Text(label),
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

  Widget _consentSection(BuildContext context) {
    return _section(_t(context, 'Consent registry (append-only)', 'رضامت کا رجسٹر (صرف اضافہ)'), <Widget>[
      if (_overview.effectiveConsents.isEmpty) Text(_t(context, 'No consent decisions recorded yet.', 'ابھی کوئی رضامندی درج نہیں۔')),
      for (final item in _overview.effectiveConsents)
        Text('${item.subjectType} ${item.subjectId} · ${item.purpose} · ${item.effective ? _t(context, 'effective', 'نافذ') : _t(context, 'not effective', 'نافذ نہیں')}${item.expiresAt.isNotEmpty ? ' · ${item.expiresAt}' : ''}'),
      if (_overview.consents.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Decision history', 'فیصلوں کی تاریخ'), style: Theme.of(context).textTheme.titleSmall),
        for (final record in _overview.consents.take(20))
          Text('· ${record.recordedAt} · ${record.subjectType} ${record.subjectId} · ${record.purpose} · ${record.decision} · ${_t(context, 'by', 'از')} ${record.recordedBy}${record.mediaIncluded ? ' · media' : ''}'),
      ],
      if (_overview.mediaDeletions.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Media deletion queue', 'میڈیا حذف کرنے کی قطار'), style: Theme.of(context).textTheme.titleSmall),
        for (final deletion in _overview.mediaDeletions)
          Row(
            key: Key('consent-deletion-${deletion.id}'),
            children: <Widget>[
              Expanded(child: Text('${deletion.subjectType} ${deletion.subjectId} · ${deletion.purpose} · ${deletion.status}')),
              if (widget.canConsentWrite && deletion.status != 'completed')
                TextButton(
                  key: Key('consent-media-complete-${deletion.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () async {
                              final op = _opId('consent-media');
                              await widget.repository.completeMediaDeletion(operationId: op, deletionId: deletion.id);
                              _ops.remove('consent-media');
                            },
                            'Media deletion marked complete.',
                            'میڈیا حذف مکمل نشان زد ہو گیا۔',
                          ),
                  child: Text(_t(context, 'Mark deleted', 'حذف شدہ نشان زد کریں')),
                ),
            ],
          ),
      ],
      if (widget.canConsentWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Record consent decision', 'رضامندی کا فیصلہ درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-c-subject-type', 'cSubjectType', _t(context, 'Subject (guardian/student/staff)', 'فریق'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-c-subject-id', 'cSubjectId', _t(context, 'Subject id', 'فریق آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-c-purpose', 'cPurpose', _t(context, 'Purpose', 'مقصد'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('consent-c-scope', 'cScope', _t(context, 'Scope (optional)', 'دائرہ (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-c-policy-version', 'cPolicyVersion', _t(context, 'Policy version', 'پالیسی ورژن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-c-decision', 'cDecision', _t(context, 'Decision (granted/withdrawn)', 'فیصلہ'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('consent-c-proof', 'cProof', _t(context, 'Proof (optional)', 'ثبوت (اختیاری)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-c-expires', 'cExpiresAt', _t(context, 'Expires on (YYYY-MM-DD)', 'اختتام (YYYY-MM-DD)'))),
        ]),
        _check('consent-c-media', _t(context, 'Covers photos or media', 'تصاویر یا میڈیا شامل ہے'), _mediaIncluded, (v) => _mediaIncluded = v),
        FilledButton(
          key: const Key('consent-record-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-record');
                      await widget.repository.recordConsent(
                        operationId: op,
                        subjectType: _ctl('cSubjectType').text.trim(),
                        subjectId: _ctl('cSubjectId').text.trim(),
                        purpose: _ctl('cPurpose').text.trim(),
                        scope: _ctl('cScope').text.trim(),
                        policyVersion: _ctl('cPolicyVersion').text.trim(),
                        decision: _ctl('cDecision').text.trim(),
                        proof: _ctl('cProof').text.trim(),
                        expiresAt: _ctl('cExpiresAt').text.trim(),
                        mediaIncluded: _mediaIncluded,
                      );
                      _ops.remove('consent-record');
                      _mediaIncluded = false;
                    },
                    'Consent decision recorded.',
                    'رضامندی کا فیصلہ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Record consent', 'رضامندی درج کریں')),
        ),
      ],
    ]);
  }

  Widget _dsrSection(BuildContext context) {
    return _section(_t(context, 'Data-subject requests (access logged)', 'ڈیٹا سبجیکٹ درخواستیں (رسائی درج)'), <Widget>[
      if (_overview.dsrRequests.isEmpty) Text(_t(context, 'No data-subject requests yet.', 'ابھی کوئی درخواست نہیں۔')),
      for (final request in _overview.dsrRequests)
        Card(
          key: Key('consent-dsr-card-${request.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${request.kind} · ${request.status} · ${request.subjectType} ${request.subjectId} · ${_t(context, 'due', 'آخری تاریخ')} ${request.dueAt}'),
                Text('${_t(context, 'Requester', 'درخواست دہندہ')}: ${request.requester}${request.requesterContact.isNotEmpty ? ' · ${request.requesterContact}' : ''}'),
                Text(request.details),
                Text('${_t(context, 'Required exports', 'مطلوبہ ایکسپورٹ')}: ${request.requiredExports.join(', ')}'),
                for (final export in request.exports) Text('· ${_t(context, 'export', 'ایکسپورٹ')} ${export.name}${export.note.isNotEmpty ? ': ${export.note}' : ''}'),
                for (final event in request.events) Text('· ${event.action}${event.note.isNotEmpty ? ': ${event.note}' : ''} (${event.by})'),
              ],
            ),
          ),
        ),
      if (widget.canDSRWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Log data-subject request', 'ڈیٹا سبجیکٹ درخواست درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-dsr-requester', 'dRequester', _t(context, 'Requester', 'درخواست دہندہ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-dsr-contact', 'dContact', _t(context, 'Contact (optional)', 'رابطہ (اختیاری)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('consent-dsr-subject-type', 'dSubjectType', _t(context, 'Subject (guardian/student/staff)', 'فریق'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-dsr-subject-id', 'dSubjectId', _t(context, 'Subject id', 'فریق آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-dsr-kind', 'dKind', _t(context, 'Kind (access/correction/deletion)', 'قسم'))),
        ]),
        _field('consent-dsr-details', 'dDetails', _t(context, 'Details', 'تفصیل')),
        _field('consent-dsr-due', 'dDueAt', _t(context, 'Due date (YYYY-MM-DD, optional)', 'آخری تاریخ (اختیاری)')),
        FilledButton(
          key: const Key('consent-dsr-create-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-dsr');
                      await widget.repository.createRequest(
                        operationId: op,
                        requester: _ctl('dRequester').text.trim(),
                        requesterContact: _ctl('dContact').text.trim(),
                        subjectType: _ctl('dSubjectType').text.trim(),
                        subjectId: _ctl('dSubjectId').text.trim(),
                        kind: _ctl('dKind').text.trim(),
                        details: _ctl('dDetails').text.trim(),
                        dueAt: _ctl('dDueAt').text.trim(),
                      );
                      _ops.remove('consent-dsr');
                    },
                    'Data-subject request logged.',
                    'درخواست درج ہو گئی۔',
                  ),
          child: Text(_t(context, 'Log request', 'درخواست درج کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Add request note, export or closure', 'درخواست کا نوٹ، ایکسپورٹ یا اختتام'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-dsr-event-request', 'eRequestId', _t(context, 'Request id', 'درخواست آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-dsr-event-action', 'eAction', _t(context, 'Action (note/export/close/reject)', 'کارروائی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-dsr-event-export', 'eExportName', _t(context, 'Export name (for export)', 'ایکسپورٹ نام'))),
        ]),
        _field('consent-dsr-event-note', 'eNote', _t(context, 'Note', 'نوٹ')),
        FilledButton(
          key: const Key('consent-dsr-event-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-dsr-event');
                      await widget.repository.addRequestEvent(
                        operationId: op,
                        requestId: _ctl('eRequestId').text.trim(),
                        action: _ctl('eAction').text.trim(),
                        note: _ctl('eNote').text.trim(),
                        exportName: _ctl('eExportName').text.trim(),
                      );
                      _ops.remove('consent-dsr-event');
                    },
                    'Request updated.',
                    'درخواست اپ ڈیٹ ہو گئی۔',
                  ),
          child: Text(_t(context, 'Add event', 'ایونٹ شامل کریں')),
        ),
      ],
    ]);
  }

  Widget _policySection(BuildContext context) {
    return _section(_t(context, 'Policy library and acknowledgements', 'پالیسی لائبریری اور تصدیقات'), <Widget>[
      Text(_t(context, 'Unacknowledged policies', 'غیر تصدیق شدہ پالیسیاں'), style: Theme.of(context).textTheme.titleSmall),
      if (_overview.unacknowledged.isEmpty) Text(_t(context, 'No required policies are pending.', 'کوئی لازمی پالیسی باقی نہیں۔')),
      for (final policy in _overview.unacknowledged)
        Row(
          key: Key('consent-unacked-${policy.id}'),
          children: <Widget>[
            Expanded(child: Text('${policy.title} (${policy.policyKey} v${policy.version})')),
            if (widget.canPolicy)
              TextButton(
                key: Key('consent-ack-${policy.id}'),
                onPressed: _busy
                    ? null
                    : () => _run(
                          () async {
                            final op = _opId('consent-ack');
                            await widget.repository.acknowledgePolicy(operationId: op, policyVersionId: policy.id);
                            _ops.remove('consent-ack');
                          },
                          'Policy acknowledged.',
                          'پالیسی کی تصدیق ہو گئی۔',
                        ),
                child: Text(_t(context, 'Acknowledge', 'تصدیق کریں')),
              ),
          ],
        ),
      if (_overview.policies.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Published policy versions', 'شائع شدہ پالیسی ورژن'), style: Theme.of(context).textTheme.titleSmall),
        for (final policy in _overview.policies)
          Text('· ${policy.title} · ${policy.policyKey} v${policy.version}${policy.requiresAck ? ' · ${_t(context, 'ack required', 'تصدیق لازمی')}' : ''} · ${policy.publishedBy}'),
      ],
      if (_overview.acknowledgements.isNotEmpty) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Acknowledgement chain', 'تصدیقات کا سلسلہ'), style: Theme.of(context).textTheme.titleSmall),
        for (final ack in _overview.acknowledgements)
          Text('· ${ack.actor} · ${ack.at} · ${ack.digest.length > 12 ? ack.digest.substring(0, 12) : ack.digest}…'),
      ],
      if (widget.canPolicyWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Publish policy version', 'پالیسی ورژن شائع کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-policy-key', 'pKey', _t(context, 'Policy key', 'پالیسی کی کلید'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('consent-policy-title', 'pTitle', _t(context, 'Title', 'عنوان'))),
        ]),
        _field('consent-policy-body', 'pBody', _t(context, 'Policy text', 'پالیسی متن')),
        _check('consent-policy-requires-ack', _t(context, 'Staff must acknowledge this version', 'عملہ اس ورژن کی تصدیق کرے'), _requiresAck, (v) => _requiresAck = v),
        FilledButton(
          key: const Key('consent-policy-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-policy');
                      await widget.repository.publishPolicy(
                        operationId: op,
                        policyKey: _ctl('pKey').text.trim(),
                        title: _ctl('pTitle').text.trim(),
                        body: _ctl('pBody').text.trim(),
                        requiresAck: _requiresAck,
                      );
                      _ops.remove('consent-policy');
                    },
                    'Policy version published.',
                    'پالیسی ورژن شائع ہو گیا۔',
                  ),
          child: Text(_t(context, 'Publish policy', 'پالیسی شائع کریں')),
        ),
      ],
    ]);
  }

  Widget _legalSection(BuildContext context) {
    return _section(_t(context, 'Legal pack templates (counsel review)', 'قانونی پیک ٹیمپلیٹس (وکیل کا جائزہ)'), <Widget>[
      if (_overview.legalTemplates.isEmpty) Text(_t(context, 'No legal templates yet.', 'ابھی کوئی قانونی ٹیمپلیٹ نہیں۔')),
      for (final template in _overview.legalTemplates)
        Card(
          key: Key('consent-legal-card-${template.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${template.title} · ${template.kind} v${template.version} · ${template.status}'),
                if (template.mergeFields.isNotEmpty) Text('${_t(context, 'Merge fields', 'مرج فیلڈز')}: ${template.mergeFields.join(', ')}'),
                for (final review in template.reviews) Text('· ${review.decision}: ${review.note} (${review.by})'),
              ],
            ),
          ),
        ),
      if (widget.canLegalWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'New legal draft', 'نیا قانونی مسودہ'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-legal-kind', 'lKind', _t(context, 'Kind', 'قسم'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _field('consent-legal-title', 'lTitle', _t(context, 'Title', 'عنوان'))),
        ]),
        _field('consent-legal-body', 'lBody', _t(context, 'Draft text with {{merge_fields}}', 'مسودہ متن')),
        _field('consent-legal-fields', 'lFields', _t(context, 'Merge fields (comma separated)', 'مرج فیلڈز (کوما سے الگ)')),
        FilledButton(
          key: const Key('consent-legal-create-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-legal');
                      await widget.repository.createLegalTemplate(
                        operationId: op,
                        kind: _ctl('lKind').text.trim(),
                        title: _ctl('lTitle').text.trim(),
                        body: _ctl('lBody').text.trim(),
                        mergeFields: _ctl('lFields').text.split(','),
                      );
                      _ops.remove('consent-legal');
                    },
                    'Legal draft saved.',
                    'قانونی مسودہ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save draft', 'مسودہ محفوظ کریں')),
        ),
        const SizedBox(height: 8),
        Text(_t(context, 'Record counsel review', 'وکیل کا جائزہ درج کریں'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('consent-legal-review-template', 'rvTemplateId', _t(context, 'Template id', 'ٹیمپلیٹ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('consent-legal-review-decision', 'rvDecision', _t(context, 'Decision (approved/changes_requested)', 'فیصلہ'))),
        ]),
        _field('consent-legal-review-note', 'rvNote', _t(context, 'Review note', 'جائزے کا نوٹ')),
        FilledButton(
          key: const Key('consent-legal-review-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('consent-legal-review');
                      await widget.repository.reviewLegalTemplate(
                        operationId: op,
                        templateId: _ctl('rvTemplateId').text.trim(),
                        decision: _ctl('rvDecision').text.trim(),
                        note: _ctl('rvNote').text.trim(),
                      );
                      _ops.remove('consent-legal-review');
                    },
                    'Review recorded.',
                    'جائزہ درج ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save review', 'جائزہ محفوظ کریں')),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final sections = <Widget>[
      if (widget.canConsent) _consentSection(context),
      if (widget.canDSR) _dsrSection(context),
      if (widget.canPolicy) _policySection(context),
      if (widget.canLegal) _legalSection(context),
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _t(context, 'Consent and governance', 'رضامیت اور گورننس'),
                  key: const Key('consent-title'),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              OutlinedButton(
                key: const Key('consent-sync'),
                onPressed: _busy || _loading ? null : _sync,
                child: Text('${_t(context, 'Sync', 'مطابقت')} ($_pendingCount)'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_pendingCount > 0)
            _banner(
              'consent-pending',
              _urdu(context)
                  ? '$_pendingCount تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرتی ہے۔'
                  : '$_pendingCount change(s) queued offline. Retry uses the same operation id.',
            ),
          if (_readOnly && !_loading && _error == null)
            _banner(
              'consent-read-only',
              _t(context, 'Read-only: your role can view these records but not change them.', 'صرف پڑھنے کی اجازت: آپ کا کردار ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔'),
            ),
          if (_actionError != null) _banner('consent-action-error', _actionError!, error: true),
          if (_conflict)
            _banner(
              'consent-conflict',
              _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'),
              error: true,
            ),
          if (_notice != null) _banner('consent-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(_error!, key: const Key('consent-error'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('consent-retry'),
                      onPressed: _busy ? null : () => _load(),
                      child: Text(_t(context, 'Retry', 'دوبارہ کوشش')),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: sections.isEmpty
                      ? <Widget>[Text(_t(context, 'No consent section is available for your role.', 'آپ کے کردار کے لیے کوئی سیکشن دستیاب نہیں۔'))]
                      : sections,
                ),
              ),
            )
          else
            const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }
}
