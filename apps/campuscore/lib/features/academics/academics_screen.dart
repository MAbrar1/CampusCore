import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'academics_models.dart';
import 'academics_repository.dart';
import 'report_batch_screen.dart';
import 'report_card_preview_screen.dart';

class _MarkReadDialog extends StatefulWidget {
  const _MarkReadDialog({required this.urdu});

  final bool urdu;

  @override
  State<_MarkReadDialog> createState() => _MarkReadDialogState();
}

class _RevisionInput {
  const _RevisionInput({required this.reason, required this.remarks});
  final String reason;
  final String remarks;
}

class _ReviseReportDialog extends StatefulWidget {
  const _ReviseReportDialog({required this.urdu, required this.initialRemarks});
  final bool urdu;
  final String initialRemarks;

  @override
  State<_ReviseReportDialog> createState() => _ReviseReportDialogState();
}

class _ReviseReportDialogState extends State<_ReviseReportDialog> {
  final _reason = TextEditingController();
  late final TextEditingController _remarks;
  String? _error;

  @override
  void initState() {
    super.initState();
    _remarks = TextEditingController(text: widget.initialRemarks);
  }

  @override
  void dispose() {
    _reason.dispose();
    _remarks.dispose();
    super.dispose();
  }

  String _t(String en, String ur) => widget.urdu ? ur : en;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_t('Revise report card', 'رپورٹ کارڈ کی نظرثانی')),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('academics-revise-reason'),
                controller: _reason,
                decoration: InputDecoration(labelText: _t('Reason (required)', 'وجہ (لازمی)')),
              ),
              TextField(
                key: const Key('academics-revise-remarks'),
                controller: _remarks,
                decoration: InputDecoration(labelText: _t('Remarks', 'تبصرے')),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t('Cancel', 'منسوخ')),
          ),
          FilledButton(
            key: const Key('academics-revise-confirm'),
            onPressed: () {
              final reason = _reason.text.trim();
              if (reason.isEmpty) {
                setState(() => _error = _t('A revision reason is required.', 'نظرثانی کی وجہ لازمی ہے۔'));
                return;
              }
              Navigator.of(context).pop(_RevisionInput(reason: reason, remarks: _remarks.text.trim()));
            },
            child: Text(_t('Save revision', 'نظرثانی محفوظ کریں')),
          ),
        ],
      );
}

class _MarkReadDialogState extends State<_MarkReadDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _t(String en, String ur) => widget.urdu ? ur : en;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_t('Mark diary as read', 'ڈائری پڑھی ہوئی نشان زد کریں')),
        content: TextField(
          key: const Key('academics-read-student'),
          controller: _controller,
          decoration: InputDecoration(labelText: _t('Student id', 'طالب علم آئی ڈی')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t('Cancel', 'منسوخ')),
          ),
          FilledButton(
            key: const Key('academics-read-confirm'),
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
            child: Text(_t('Save', 'محفوظ کریں')),
          ),
        ],
      );
}

class _EditBandsDialog extends StatefulWidget {
  const _EditBandsDialog({required this.initialBands});

  final List<GradeBand> initialBands;

  @override
  State<_EditBandsDialog> createState() => _EditBandsDialogState();
}

class _EditBandsDialogState extends State<_EditBandsDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialBands
          .map((band) => '${band.grade},${(band.minPercentX100 / 100).toStringAsFixed(2)},${(band.gpaX100 / 100).toStringAsFixed(2)}')
          .join('\n'),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _urdu(BuildContext context) => Localizations.maybeLocaleOf(context)?.languageCode == 'ur';

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  void _apply() {
    final parsed = <GradeBand>[];
    for (final line in _controller.text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(',');
      if (parts.length != 3) {
        setState(() => _error = _t(context, 'Use grade,min %,GPA on every line.', 'ہر سطر میں گریڈ، فیصد، GPA لکھیں۔'));
        return;
      }
      final min = double.tryParse(parts[1].trim());
      final gpa = double.tryParse(parts[2].trim());
      if (parts[0].trim().isEmpty || min == null || gpa == null || min < 0 || min > 100 || gpa < 0 || gpa > 10) {
        setState(() => _error = _t(context, 'A band value is outside the allowed range.', 'بینڈ کی قدر درست نہیں ہے۔'));
        return;
      }
      parsed.add(GradeBand(
        grade: parts[0].trim(),
        minPercentX100: (min * 100).round(),
        gpaX100: (gpa * 100).round(),
      ));
    }
    if (parsed.isEmpty) {
      setState(() => _error = _t(context, 'Add at least one band.', 'کم از کم ایک بینڈ شامل کریں۔'));
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_t(context, 'Edit grading bands', 'گریڈنگ بینڈ میں ترمیم')),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(context, 'One line per band: grade,min %,GPA', 'ہر بینڈ ایک سطر میں: گریڈ، کم از کم فیصد، GPA')),
              const SizedBox(height: 8),
              TextField(
                key: const Key('academics-bands-input'),
                controller: _controller,
                maxLines: 7,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t(context, 'Cancel', 'منسوخ')),
          ),
          FilledButton(
            key: const Key('academics-bands-apply'),
            onPressed: _apply,
            child: Text(_t(context, 'Apply', 'لاگو کریں')),
          ),
        ],
      );
}

/// Academics family screen (FAM-03: E-01 diary, E-03 grading, E-04 report cards).
///
/// The screen has loading, empty, error, offline/pending and permission-denied
/// states. English and Urdu labels switch with the app locale and the layout is
/// right-to-left in Urdu. No school identity is hard-coded: report cards show
/// only data returned by the server.
class AcademicsScreen extends StatefulWidget {
  const AcademicsScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
    this.printService,
    this.tenant,
    this.initialVerificationToken = '',
  });

  final AcademicsRepository repository;
  final bool canWrite;
  final bool? forceUrdu;
  final ReceiptPrintService? printService;
  final TenantIdentity? tenant;

  /// Verification token from a deep link. When set, the Reports tab opens and
  /// the token is verified without requiring the report card list to load.
  final String initialVerificationToken;

  @override
  State<AcademicsScreen> createState() => _AcademicsScreenState();
}

class _AcademicsScreenState extends State<AcademicsScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  int _tab = 0;

  GradingView? _grading;
  List<DiaryEntry> _diary = const <DiaryEntry>[];
  List<HomeworkLoadWarning> _loadWarnings = const <HomeworkLoadWarning>[];
  List<DiaryReminder> _reminders = const <DiaryReminder>[];
  List<ReportCard> _reports = const <ReportCard>[];
  AcademicsOutbox _pending = AcademicsOutbox();
  Verification? _verification;
  String? _verifyError;
  int _verifyRequest = 0;

  String _preset = 'punjab';
  String _scale = 'percentage';
  List<GradeBand> _bands = const <GradeBand>[];
  String? _diaryOp;
  String? _gradingOp;

  final _diaryClass = TextEditingController();
  final _diarySubject = TextEditingController();
  final _diaryTitle = TextEditingController();
  final _diaryBody = TextEditingController();
  final _diaryDue = TextEditingController();
  final _diaryAttachments = TextEditingController();
  final _diaryVoice = TextEditingController();
  final _previewInput = TextEditingController(text: '85');

  @override
  void initState() {
    super.initState();
    final token = widget.initialVerificationToken.trim();
    if (token.isNotEmpty) {
      _tab = 2;
      unawaited(_verifyToken(token));
    }
    _load();
  }

  @override
  void didUpdateWidget(covariant AcademicsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final token = widget.initialVerificationToken.trim();
    if (token == oldWidget.initialVerificationToken.trim()) return;
    _verifyRequest++;
    _verification = null;
    _verifyError = null;
    if (token.isNotEmpty) {
      _tab = 2;
      unawaited(_verifyToken(token));
    }
  }

  @override
  void dispose() {
    _diaryClass.dispose();
    _diarySubject.dispose();
    _diaryTitle.dispose();
    _diaryBody.dispose();
    _diaryDue.dispose();
    _diaryAttachments.dispose();
    _diaryVoice.dispose();
    _previewInput.dispose();
    super.dispose();
  }

  bool _urdu(BuildContext context) =>
      widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final grading = await widget.repository.loadGrading();
      final diaryPage = await widget.repository.loadDiary();
      var reminders = const <DiaryReminder>[];
      try {
        reminders = await widget.repository.loadDiaryReminders();
      } catch (_) {
        // Reminders are best effort; the diary list still works offline.
      }
      final reports = await widget.repository.listReportCards();
      if (!mounted) return;
      setState(() {
        _grading = grading;
        _preset = grading.config.preset;
        _scale = grading.config.scale;
        _bands = List<GradeBand>.from(grading.config.bands);
        _diary = diaryPage.items;
        _loadWarnings = diaryPage.loadWarnings;
        _reminders = reminders;
        _reports = reports;
        _pending = widget.repository.pending();
        _loading = false;
      });
    } on AcademicsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t(context, 'Academics did not load. Check the connection and try again.', 'تعلیمی معلومات لوڈ نہیں ہوئیں۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _reloadLists() async {
    try {
      final diaryPage = await widget.repository.loadDiary();
      var reminders = _reminders;
      try {
        reminders = await widget.repository.loadDiaryReminders();
      } catch (_) {}
      final reports = await widget.repository.listReportCards();
      if (!mounted) return;
      setState(() {
        _diary = diaryPage.items;
        _loadWarnings = diaryPage.loadWarnings;
        _reminders = reminders;
        _reports = reports;
      });
    } catch (_) {
      // Keep the last loaded list while offline.
    }
  }

  Future<void> _markRead(DiaryEntry entry) async {
    if (!widget.canWrite || entry.pending) return;
    final studentId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _MarkReadDialog(urdu: _urdu(dialogContext)),
    );
    if (studentId == null || studentId.isEmpty || !mounted) return;
    try {
      await widget.repository.markDiaryRead(
        entry.id,
        studentId: studentId,
        operationId: newAcademicsOperationId(),
      );
      if (!mounted) return;
      setState(() => _notice = _t(context, 'Read receipt saved.', 'پڑھنے کی تصدیق محفوظ ہو گئی۔'));
      await _reloadLists();
    } on AcademicsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _notice = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _notice = _t(context, 'The read receipt was not saved.', 'پڑھنے کی تصدیق محفوظ نہیں ہوئی۔'));
    }
  }

  Future<void> _openBatch() async {
    if (!widget.canWrite) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ReportBatchScreen(
          repository: widget.repository,
          canWrite: widget.canWrite,
          forceUrdu: widget.forceUrdu,
        ),
      ),
    );
    if (created == true && mounted) {
      setState(() => _pending = widget.repository.pending());
      await _reloadLists();
    }
  }

  Future<void> _reportAction(ReportCard card, String action) async {
    if (!widget.canWrite || _busy) return;
    setState(() {
      _busy = true;
      _verifyError = null;
    });
    try {
      await widget.repository.actOnReportCard(
        card.id,
        action,
        operationId: 'wf-${card.id}-$action-${DateTime.now().microsecondsSinceEpoch}',
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = _t(context, 'Report card $action completed.', 'رپورٹ کارڈ کا عمل مکمل ہو گیا۔');
      });
      await _reloadLists();
    } on AcademicsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _verifyError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _verifyError = _t(context, 'The report card action failed.', 'رپورٹ کارڈ کا عمل ناکام ہو گیا۔');
      });
    }
  }

  Future<void> _reviseReport(ReportCard card) async {
    if (!widget.canWrite || _busy) return;
    final input = await showDialog<_RevisionInput>(
      context: context,
      builder: (_) => _ReviseReportDialog(urdu: _urdu(context), initialRemarks: card.remarks),
    );
    if (input == null || !mounted) return;
    setState(() {
      _busy = true;
      _verifyError = null;
    });
    try {
      await widget.repository.reviseReportCard(
        card.id,
        operationId: 'rev-${card.id}-${DateTime.now().microsecondsSinceEpoch}',
        reason: input.reason,
        student: card.toRevisionInput(remarks: input.remarks),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = _t(context, 'Revision saved as a new draft. Publish it after approval.', 'نظرثانی نیا ڈرافٹ بن گئی۔ منظوری کے بعد شائع کریں۔');
      });
      await _reloadLists();
    } on AcademicsRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _verifyError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _verifyError = _t(context, 'The revision was not saved.', 'نظرثانی محفوظ نہیں ہوئی۔');
      });
    }
  }

  Future<AcademicsFlushResult> _syncPending() async {
    setState(() => _busy = true);
    final result = await widget.repository.syncPending();
    if (!mounted) return result;
    setState(() {
      _pending = widget.repository.pending();
      _busy = false;
      if (result.lastError != null) {
        _notice = _urdu(context)
            ? 'کچھ آئٹمز ابھی بھی محفوظ ہیں اور دوبارہ کوشش کریں گے۔'
            : 'Some items are still queued and will retry.';
      } else {
        _notice = _urdu(context) ? 'قطار بھیج دی گئی۔' : 'Queue synced.';
      }
    });
    if (result.sent > 0) await _reloadLists();
    return result;
  }

  Future<void> _postDiary() async {
    if (!widget.canWrite || _busy) return;
    final classLabel = _diaryClass.text.trim();
    final subject = _diarySubject.text.trim();
    final title = _diaryTitle.text.trim();
    if (classLabel.isEmpty || subject.isEmpty || title.isEmpty) {
      setState(() {
        _notice = _t(context, 'Class, subject and title are required.', 'کلاس، مضمون اور عنوان لازمی ہیں۔');
      });
      return;
    }
    final operationId = _diaryOp ??= newAcademicsOperationId();
    final attachments = _diaryAttachments.text
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    final draft = DiaryEntryDraft(
      operationId: operationId,
      classLabel: classLabel,
      subject: subject,
      title: title,
      body: _diaryBody.text.trim(),
      dueDate: _diaryDue.text.trim(),
      attachments: attachments,
      voiceNoteRef: _diaryVoice.text.trim(),
    );
    await widget.repository.queueDiary(draft);
    if (!mounted) return;
    final stillQueued = widget.repository.pending().diary.any((item) => item.operationId == operationId);
    setState(() {
      _pending = widget.repository.pending();
      if (stillQueued) {
        _notice = _t(context, 'Saved offline. It will sync when the server is reachable.', 'آف لائن محفوظ ہو گیا۔ سرور دستیاب ہونے پر sync ہوگا۔');
      } else {
        _diaryOp = null;
        _diaryTitle.clear();
        _diaryBody.clear();
        _diaryAttachments.clear();
        _diaryVoice.clear();
        _notice = _t(context, 'Diary post published.', 'ڈائری پوسٹ شائع ہو گئی۔');
      }
    });
    if (!stillQueued) await _reloadLists();
  }

  Future<void> _saveGrading() async {
    if (!widget.canWrite || _busy) return;
    if (_bands.isEmpty) {
      setState(() => _notice = _t(context, 'Add at least one grading band.', 'کم از کم ایک گریڈ بینڈ شامل کریں۔'));
      return;
    }
    final operationId = _gradingOp ??= newAcademicsOperationId();
    final config = GradingConfig(preset: _preset, scale: _scale, bands: List<GradeBand>.from(_bands));
    await widget.repository.queueGrading(config, operationId: operationId);
    if (!mounted) return;
    final stillQueued = widget.repository.pending().grading.any((item) => item.operationId == operationId);
    setState(() {
      _pending = widget.repository.pending();
      if (stillQueued) {
        _notice = _t(context, 'Grading scheme saved offline and will sync later.', 'گریڈنگ اسکیم آف لائن محفوظ ہو گئی۔');
      } else {
        _gradingOp = null;
        _notice = _t(context, 'Grading scheme saved.', 'گریڈنگ اسکیم محفوظ ہو گئی۔');
      }
    });
    if (!stillQueued) {
      try {
        final view = await widget.repository.loadGrading();
        if (mounted) {
          setState(() {
            _grading = view;
            _preset = view.config.preset;
            _scale = view.config.scale;
            _bands = List<GradeBand>.from(view.config.bands);
          });
        }
      } catch (_) {}
    }
  }

  void _previewGrade() {
    final raw = _previewInput.text.trim();
    final percent = double.tryParse(raw);
    if (percent == null || percent < 0 || percent > 100) {
      setState(() => _notice = _t(context, 'Enter a percentage between 0 and 100.', '0 سے 100 کے درمیان فیصد درج کریں۔'));
      return;
    }
    final pctX100 = (percent * 100).round();
    final band = gradeForBands(_bands, pctX100);
    setState(() {
      _notice = _t(
        context,
        'Preview: ${percent.toStringAsFixed(1)}% gives grade ${band.grade} (GPA ${(band.gpaX100 / 100).toStringAsFixed(2)}).',
        'پیش نظارہ: ${percent.toStringAsFixed(1)}% پر گریڈ ${band.grade} (GPA ${(band.gpaX100 / 100).toStringAsFixed(2)})۔',
      );
    });
  }

  Future<void> _editBands() async {
    if (!widget.canWrite) return;
    final result = await showDialog<List<GradeBand>>(
      context: context,
      builder: (_) => _EditBandsDialog(initialBands: _bands),
    );
    if (result != null && mounted) {
      setState(() {
        _bands = result;
        _preset = 'custom';
        _notice = _t(context, 'Bands updated. Save to keep them.', 'بینڈ تبدیل ہو گئے۔ محفوظ کرنے کے لیے Save دبائیں۔');
      });
    }
  }

  Future<void> _verify(ReportCard card) => _verifyToken(card.verificationToken);

  Future<void> _verifyToken(String token) async {
    final value = token.trim();
    if (value.isEmpty) return;
    final request = ++_verifyRequest;
    setState(() {
      _verification = null;
      _verifyError = null;
    });
    try {
      final result = await widget.repository.verifyReportCard(value);
      if (!mounted || request != _verifyRequest) return;
      setState(() => _verification = result);
    } on AcademicsRepositoryException catch (error) {
      if (!mounted || request != _verifyRequest) return;
      setState(() => _verifyError = error.message);
    } catch (_) {
      if (!mounted || request != _verifyRequest) return;
      setState(() => _verifyError = _t(context, 'The report card could not be verified.', 'رپورٹ کارڈ کی تصدیق نہیں ہو سکی۔'));
    }
  }

  Widget? _verificationStatus(BuildContext context) {
    if (_verification == null && _verifyError == null) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_verification != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _t(
                context,
                'Verified: ${_verification!.studentName}, ${_verification!.grade}, ${formatX100(_verification!.percentageX100)}%',
                'تصدیق شدہ: ${_verification!.studentName}، ${_verification!.grade}، ${formatX100(_verification!.percentageX100)}%',
              ),
              key: const Key('academics-verification-result'),
            ),
          ),
        if (_verifyError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _verifyError!,
              key: const Key('academics-verification-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final theme = Theme.of(context);
    final body = Scaffold(
      appBar: AppBar(
        title: Text(_t(context, 'Academics', 'تعلیمات'), key: const Key('academics-title')),
        actions: [
          if (_pending.pendingCount > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text(
                  _t(context, '${_pending.pendingCount} waiting to sync', '${_pending.pendingCount} sync کے منتظر'),
                  key: const Key('academics-pending-label'),
                ),
              ),
            ),
          IconButton(
            key: const Key('academics-refresh'),
            tooltip: _t(context, 'Refresh', 'تازہ کریں'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(key: const Key('academics-loading')))
          : _error != null
              ? Column(
                  children: [
                    if (_verificationStatus(context) != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                        child: _verificationStatus(context),
                      ),
                    Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_off_outlined, size: 40, color: theme.colorScheme.error),
                              const SizedBox(height: 12),
                              Text(_error!, key: const Key('academics-load-error'), textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                key: const Key('academics-retry'),
                                onPressed: _load,
                                child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    if (!widget.canWrite)
                      Container(
                        key: const Key('academics-readonly'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Row(
                          children: [
                            const Icon(Icons.lock_outline, size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_t(context, 'Read only: your role cannot change academics records.', 'صرف مطالعہ: آپ کا کردار تعلیمی ریکارڈ تبدیل نہیں کر سکتا۔'))),
                          ],
                        ),
                      ),
                    if (_pending.pendingCount > 0)
                      Container(
                        key: const Key('academics-pending-banner'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        color: theme.colorScheme.tertiaryContainer,
                        child: Row(
                          children: [
                            const Icon(Icons.cloud_upload_outlined, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_t(context, 'Offline changes are queued and safe on this device.', 'آف لائن تبدیلیاں قطار میں محفوظ ہیں۔')),
                            ),
                            TextButton(
                              key: const Key('academics-sync'),
                              onPressed: _busy ? null : _syncPending,
                              child: Text(_t(context, 'Sync now', 'ابھی sync کریں')),
                            ),
                          ],
                        ),
                      ),
                    if (_notice != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Align(
                          alignment: urdu ? Alignment.centerRight : Alignment.centerLeft,
                          child: Text(_notice!, key: const Key('academics-notice')),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          _tabChip(context, 0, 'academics-tab-diary', _t(context, 'Diary', 'ڈائری'), Icons.menu_book_outlined),
                          const SizedBox(width: 8),
                          _tabChip(context, 1, 'academics-tab-grading', _t(context, 'Grading', 'گریڈنگ'), Icons.grading_outlined),
                          const SizedBox(width: 8),
                          _tabChip(context, 2, 'academics-tab-reports', _t(context, 'Report cards', 'رپورٹ کارڈز'), Icons.assignment_outlined),
                        ],
                      ),
                    ),
                    Expanded(
                      child: switch (_tab) {
                        0 => _buildDiary(context),
                        1 => _buildGrading(context),
                        _ => _buildReports(context),
                      },
                    ),
                  ],
                ),
    );
    return Directionality(
      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
      child: body,
    );
  }

  Widget _tabChip(BuildContext context, int index, String key, String label, IconData icon) {
    final selected = _tab == index;
    return Expanded(
      child: OutlinedButton.icon(
        key: Key(key),
        onPressed: () => setState(() => _tab = index),
        icon: Icon(icon, size: 18),
        label: Text(label, overflow: TextOverflow.ellipsis),
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? Theme.of(context).colorScheme.primaryContainer : null,
          minimumSize: const Size(44, 44),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context, String key, String text, IconData icon) => Center(
        key: Key(key),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40),
            const SizedBox(height: 8),
            Text(text),
          ],
        ),
      );

  Widget _buildDiary(BuildContext context) {
    final pendingEntries = [
      for (final draft in _pending.diary) DiaryEntry.pendingFromDraft(draft),
    ];
    final entries = [...pendingEntries, ..._diary];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        if (_loadWarnings.isNotEmpty)
          Container(
            key: const Key('academics-load-warning'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final warning in _loadWarnings)
                  Text(
                    _t(
                      context,
                      '${warning.classLabel}: ${warning.count} homework posts due on ${warning.dueDate} (limit ${warning.limit}).',
                      '${warning.classLabel}: ${warning.dueDate} کو ${warning.count} ہوم ورک (حد ${warning.limit})۔',
                    ),
                  ),
              ],
            ),
          ),
        if (_reminders.isNotEmpty)
          Card(
            key: const Key('academics-reminders'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_t(context, 'Homework reminders', 'ہوم ورک یاد دہانیاں'), style: Theme.of(context).textTheme.titleSmall),
                  for (final reminder in _reminders)
                    ListTile(
                      key: Key('academics-reminder-${reminder.id}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(reminder.overdue ? Icons.warning_amber_outlined : Icons.alarm_outlined),
                      title: Text('${reminder.title} · ${reminder.subject}'),
                      subtitle: Text([
                        reminder.classLabel,
                        reminder.dueDate,
                        reminder.overdue
                            ? _t(context, 'Overdue', 'تاخیر')
                            : _t(context, 'Due in ${reminder.daysUntilDue} days', '${reminder.daysUntilDue} دن میں'),
                        '${_t(context, 'Read by', 'پڑھنے والے')}: ${reminder.readCount}',
                      ].join(' · ')),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 4),
        if (widget.canWrite)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_t(context, 'New diary or homework', 'نئی ڈائری یا ہوم ورک'), style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('academics-diary-class'),
                    controller: _diaryClass,
                    decoration: InputDecoration(labelText: _t(context, 'Class', 'کلاس')),
                  ),
                  TextField(
                    key: const Key('academics-diary-subject'),
                    controller: _diarySubject,
                    decoration: InputDecoration(labelText: _t(context, 'Subject', 'مضمون')),
                  ),
                  TextField(
                    key: const Key('academics-diary-title'),
                    controller: _diaryTitle,
                    decoration: InputDecoration(labelText: _t(context, 'Title', 'عنوان')),
                  ),
                  TextField(
                    key: const Key('academics-diary-body'),
                    controller: _diaryBody,
                    maxLines: 2,
                    decoration: InputDecoration(labelText: _t(context, 'Details', 'تفصیل')),
                  ),
                  TextField(
                    key: const Key('academics-diary-due'),
                    controller: _diaryDue,
                    decoration: InputDecoration(labelText: _t(context, 'Due date (YYYY-MM-DD)', 'آخری تاریخ (YYYY-MM-DD)')),
                  ),
                  TextField(
                    key: const Key('academics-diary-attachments'),
                    controller: _diaryAttachments,
                    decoration: InputDecoration(labelText: _t(context, 'Attachment references (comma separated)', 'منسلکات (کوما سے الگ)')),
                  ),
                  TextField(
                    key: const Key('academics-diary-voice'),
                    controller: _diaryVoice,
                    decoration: InputDecoration(labelText: _t(context, 'Voice note reference', 'وائس نوٹ کا حوالہ')),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('academics-diary-post'),
                    onPressed: _busy ? null : _postDiary,
                    icon: const Icon(Icons.send_outlined),
                    label: Text(_t(context, 'Post diary', 'ڈائری پوسٹ کریں')),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        if (entries.isEmpty)
          SizedBox(
            height: 180,
            child: _empty(context, 'academics-empty-diary', _t(context, 'No diary posts yet.', 'ابھی کوئی ڈائری پوسٹ نہیں۔'), Icons.menu_book_outlined),
          )
        else
          for (final entry in entries)
            Card(
              key: Key('academics-diary-${entry.id}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: Icon(entry.pending ? Icons.cloud_upload_outlined : Icons.menu_book_outlined),
                    title: Text('${entry.title} · ${entry.subject}'),
                    subtitle: Text([
                      entry.classLabel,
                      if (entry.body.isNotEmpty) entry.body,
                      if (entry.dueDate.isNotEmpty) '${_t(context, 'Due', 'آخری تاریخ')}: ${entry.dueDate}',
                      if (entry.attachments.isNotEmpty) '${_t(context, 'Attachments', 'منسلکات')}: ${entry.attachments.length}',
                      if (entry.voiceNoteRef.isNotEmpty) _t(context, 'Voice note attached', 'وائس نوٹ منسلک'),
                      '${_t(context, 'Read by', 'پڑھنے والے')}: ${entry.reads.length}',
                      if (entry.pending) _t(context, 'Waiting to sync', 'sync کے منتظر'),
                    ].join(' · ')),
                  ),
                  if (widget.canWrite && !entry.pending)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: OutlinedButton.icon(
                          key: Key('academics-mark-read-${entry.id}'),
                          onPressed: () => _markRead(entry),
                          icon: const Icon(Icons.done_all_outlined, size: 18),
                          label: Text(_t(context, 'Mark read', 'پڑھا ہوا نشان زد کریں')),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGrading(BuildContext context) {
    final presets = _grading?.presets ?? const <GradingPreset>[];
    final selectedPreset = presets.any((preset) => preset.code == _preset) ? _preset : null;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_t(context, 'Board preset and grading scale', 'بورڈ پریسیٹ اور گریڈنگ اسکیل'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const Key('academics-grading-preset'),
                  initialValue: selectedPreset,
                  decoration: InputDecoration(labelText: _t(context, 'Preset', 'پریسیٹ')),
                  items: [
                    for (final preset in presets)
                      DropdownMenuItem<String>(value: preset.code, child: Text(preset.label)),
                  ],
                  onChanged: widget.canWrite
                      ? (value) {
                          if (value == null) return;
                          GradingPreset? chosen;
                          for (final preset in presets) {
                            if (preset.code == value) chosen = preset;
                          }
                          if (chosen == null) return;
                          setState(() {
                            _preset = chosen!.code;
                            _scale = chosen.scale;
                            _bands = List<GradeBand>.from(chosen.bands);
                          });
                        }
                      : null,
                ),
                const SizedBox(height: 8),
                Text('${_t(context, 'Scale', 'اسکیل')}: $_scale'),
                const SizedBox(height: 8),
                for (final band in _bands)
                  ListTile(
                    key: Key('academics-band-${band.grade}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(band.grade),
                    trailing: Text('${formatX100(band.minPercentX100)}% · GPA ${formatX100(band.gpaX100)}'),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('academics-preview-input'),
                        controller: _previewInput,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: _t(context, 'Percentage', 'فیصد')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: const Key('academics-preview-button'),
                      onPressed: _previewGrade,
                      child: Text(_t(context, 'Preview', 'پیش نظارہ')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('academics-edit-bands'),
                      onPressed: widget.canWrite ? _editBands : null,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(_t(context, 'Edit bands', 'بینڈ میں ترمیم')),
                    ),
                    FilledButton.icon(
                      key: const Key('academics-save-grading'),
                      onPressed: widget.canWrite && !_busy ? _saveGrading : null,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: Text(_t(context, 'Save scheme', 'اسکیم محفوظ کریں')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        ],
      ),
    );
  }

  Widget _buildReports(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        if (_verificationStatus(context) != null) _verificationStatus(context)!,
        if (widget.canWrite)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                key: const Key('academics-new-batch'),
                onPressed: _busy ? null : _openBatch,
                icon: const Icon(Icons.playlist_add_outlined),
                label: Text(_t(context, 'New report card batch', 'نیا رپورٹ کارڈ بیچ')),
              ),
            ),
          ),
        if (_reports.isEmpty)
          SizedBox(
            height: 180,
            child: _empty(
              context,
              'academics-empty-reports',
              _t(context, 'No report cards published yet.', 'ابھی کوئی رپورٹ کارڈ شائع نہیں ہوا۔'),
              Icons.assignment_outlined,
            ),
          )
        else
        for (final card in _reports)
          Card(
            key: Key('academics-report-${card.id}'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Directionality(
                textDirection: card.template == 'ur' ? TextDirection.rtl : TextDirection.ltr,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            card.studentName,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        QrImageView(data: card.qrPayload, size: 64),
                      ],
                    ),
                    Text('${card.classLabel} · ${card.term} · ${_t(context, 'Roll', 'رول')} ${card.rollNumber}'),
                    Text(
                      '${_t(context, 'Status', 'حالت')}: ${card.status} · v${card.version}${card.reason.isEmpty ? '' : ' · ${_t(context, 'Reason', 'وجہ')}: ${card.reason}'}',
                      key: Key('academics-report-status-${card.id}'),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_t(context, 'Total', 'کل')}: ${formatX100(card.totalMarksX100)}/${formatX100(card.maxMarksX100)} · '
                      '${_t(context, 'Percentage', 'فیصد')}: ${formatX100(card.percentageX100)}% · '
                      '${_t(context, 'Grade', 'گریڈ')}: ${card.grade} · '
                      '${_t(context, 'Rank', 'پوزیشن')}: ${card.rank}',
                      key: Key('academics-report-totals-${card.id}'),
                    ),
                    Text('${_t(context, 'Attendance', 'حاضری')}: ${card.attendancePresent}/${card.attendanceTotal}'),
                    if (card.remarks.isNotEmpty)
                      Text('${_t(context, 'Remarks', 'تبصرے')}: ${card.remarks}'),
                    const SizedBox(height: 6),
                    for (final subject in card.subjects)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          subject.status == 'present'
                              ? '${subject.name}: ${formatX100(subject.marksX100)}/${formatX100(subject.maxMarksX100)} (${formatX100(subject.percentageX100)}% · ${subject.grade})'
                              : '${subject.name}: ${_t(context, subject.status == 'exempt' ? 'Exempt' : 'Absent', subject.status == 'exempt' ? 'مستثنیٰ' : 'غیر حاضر')} — ${subject.reason}',
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: Key('academics-report-preview-${card.id}'),
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => ReportCardPreviewScreen(
                                card: card,
                                tenant: widget.tenant,
                                printService: widget.printService,
                                forceUrdu: widget.forceUrdu,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.print_outlined, size: 18),
                          label: Text(_t(context, 'Preview / print', 'پیش نظارہ / پرنٹ')),
                        ),
                        if (card.status == 'published' && card.verificationToken.isNotEmpty)
                          OutlinedButton.icon(
                            key: Key('academics-verify-${card.id}'),
                            onPressed: () => _verify(card),
                            icon: const Icon(Icons.verified_outlined, size: 18),
                            label: Text(_t(context, 'Verify QR', 'QR تصدیق کریں')),
                          ),
                        if (widget.canWrite && card.status == 'draft')
                          OutlinedButton.icon(
                            key: Key('academics-report-submit-${card.id}'),
                            onPressed: _busy ? null : () => _reportAction(card, 'submit'),
                            icon: const Icon(Icons.send_outlined, size: 18),
                            label: Text(_t(context, 'Submit', 'جمع کریں')),
                          ),
                        if (widget.canWrite && card.status == 'submitted')
                          OutlinedButton.icon(
                            key: Key('academics-report-moderate-${card.id}'),
                            onPressed: _busy ? null : () => _reportAction(card, 'moderate'),
                            icon: const Icon(Icons.rate_review_outlined, size: 18),
                            label: Text(_t(context, 'Moderate', 'جائزہ لیں')),
                          ),
                        if (widget.canWrite && card.status == 'moderated')
                          OutlinedButton.icon(
                            key: Key('academics-report-approve-${card.id}'),
                            onPressed: _busy ? null : () => _reportAction(card, 'approve'),
                            icon: const Icon(Icons.fact_check_outlined, size: 18),
                            label: Text(_t(context, 'Approve', 'منظور کریں')),
                          ),
                        if (widget.canWrite && card.status == 'approved')
                          OutlinedButton.icon(
                            key: Key('academics-report-publish-${card.id}'),
                            onPressed: _busy ? null : () => _reportAction(card, 'publish'),
                            icon: const Icon(Icons.publish_outlined, size: 18),
                            label: Text(_t(context, 'Publish', 'شائع کریں')),
                          ),
                        if (widget.canWrite && card.status == 'published')
                          OutlinedButton.icon(
                            key: Key('academics-report-revise-${card.id}'),
                            onPressed: _busy ? null : () => _reviseReport(card),
                            icon: const Icon(Icons.edit_note_outlined, size: 18),
                            label: Text(_t(context, 'Revise', 'نظرثانی')),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
