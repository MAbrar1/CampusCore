import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'admission_pack_screen.dart';
import 'admissions_models.dart';
import 'admissions_repository.dart';
import 'contact_actions.dart';
import 'quote_panel.dart';
import 'stage_change_dialog.dart';

/// Enquiry detail: stage history, stage change with a reason, test/interview
/// scores, fees quote and admission pack.
class AdmissionEnquiryDetailScreen extends StatefulWidget {
  const AdmissionEnquiryDetailScreen({
    super.key,
    required this.repository,
    required this.enquiry,
    this.canWrite = true,
    this.quoteCache,
    this.deviceId = '',
    this.contactActions,
    this.printService,
    this.tenant,
  });

  final AdmissionsRepository repository;
  final AdmissionEnquiry enquiry;
  final bool canWrite;
  final AdmissionsQuoteCache? quoteCache;
  final String deviceId;
  final AdmissionsContactActions? contactActions;
  final ReceiptPrintService? printService;
  final TenantIdentity? tenant;

  @override
  State<AdmissionEnquiryDetailScreen> createState() => _AdmissionEnquiryDetailScreenState();
}

class _AdmissionEnquiryDetailScreenState extends State<AdmissionEnquiryDetailScreen> {
  late AdmissionEnquiry _enquiry = widget.enquiry;
  late final AdmissionsQuoteCache _quoteCache = widget.quoteCache ?? AdmissionsQuoteCache();
  List<AdmissionStageEvent> _history = const [];
  List<AdmissionScoreEntry> _scores = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final history = await widget.repository.stageHistory(_enquiry.id);
      final scores = await widget.repository.listScores(_enquiry.id);
      if (!mounted) return;
      setState(() {
        _history = history;
        _scores = scores;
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

  Future<void> _openStageDialog() async {
    final changed = await showAdmissionStageDialog(
      context,
      repository: widget.repository,
      enquiry: _enquiry,
    );
    if (changed != null && mounted) {
      setState(() => _enquiry = changed);
      await _reload();
    }
  }

  Future<void> _openFollowUpDialog() async {
    final l10n = AppLocalizations.of(context);
    final note = TextEditingController(text: _enquiry.followUpNote);
    var choice = 'tomorrow';
    String? dialogError;
    var saving = false;
    final saved = await showDialog<AdmissionEnquiry>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(l10n.admissionsSetFollowUp),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('admissions-followup-choice'),
                initialValue: choice,
                decoration: InputDecoration(labelText: l10n.admissionsFollowUp),
                items: [
                  DropdownMenuItem(value: 'today', child: Text(l10n.admissionsFollowUpToday)),
                  DropdownMenuItem(value: 'tomorrow', child: Text(l10n.admissionsFollowUpTomorrow)),
                  DropdownMenuItem(value: 'clear', child: Text(l10n.admissionsFollowUpClear)),
                ],
                onChanged: (value) => setDialogState(() => choice = value ?? 'tomorrow'),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              TextField(
                key: const ValueKey('admissions-followup-note'),
                controller: note,
                maxLines: 2,
                decoration: InputDecoration(labelText: l10n.admissionsFollowUpNote),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                Text(dialogError!, style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.admissionsBack),
            ),
            FilledButton(
              key: const ValueKey('admissions-followup-save'),
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      final now = DateTime.now().toUtc();
                      final due = switch (choice) {
                        'today' => now.add(const Duration(hours: 2)),
                        'tomorrow' => now.add(const Duration(days: 1)),
                        _ => null,
                      };
                      try {
                        final updated = await widget.repository.setFollowUp(
                          _enquiry.id,
                          followUpAt: due,
                          note: note.text.trim(),
                        );
                        if (!dialogContext.mounted) return;
                        Navigator.of(dialogContext).pop(updated);
                      } on AdmissionsRepositoryException catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          saving = false;
                          dialogError = error.message;
                        });
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          saving = false;
                          dialogError = '$error';
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.admissionsSetFollowUp),
            ),
          ],
        ),
      ),
    );
    if (saved != null && mounted) {
      setState(() => _enquiry = saved);
      await _reload();
    }
  }

  Future<void> _convert() async {
    final l10n = AppLocalizations.of(context);
    try {
      final updated = await widget.repository.convertToAdmission(_enquiry.id);
      if (!mounted) return;
      setState(() => _enquiry = updated);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.admissionsConverted)));
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openContact(Future<void> Function(AdmissionsContactActions actions) action) async {
    try {
      await action(widget.contactActions ?? AdmissionsContactActions());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openQuote() {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => AdmissionsQuotePanel(
        repository: widget.repository,
        initialClass: _enquiry.classLabel,
        cache: _quoteCache,
        printService: widget.printService,
        contactActions: widget.contactActions ?? AdmissionsContactActions(),
        tenant: widget.tenant,
        phone: _enquiry.guardianPhone,
        childName: _enquiry.childName,
        reference: _enquiry.reference,
      ),
    );
  }

  Future<void> _openPack() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AdmissionPackScreen(
        repository: widget.repository,
        classLabel: _enquiry.classLabel,
        enquiryId: _enquiry.id,
        printService: widget.printService,
        tenant: widget.tenant,
      ),
    ));
  }

  Future<void> _openScoreDialog() async {
    final l10n = AppLocalizations.of(context);
    // One operation id per dialog attempt, so a retry of the same entry is a
    // replay on the server and not a second score row.
    final operationId = 'score-${DateTime.now().toUtc().microsecondsSinceEpoch}';
    var kind = 'test';
    final value = TextEditingController();
    String? dialogError;
    var saving = false;

    final added = await showDialog<AdmissionScoreEntry>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(l10n.admissionsAddScore),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: InputDecoration(labelText: l10n.admissionsScoreKind),
                items: [
                  DropdownMenuItem(value: 'test', child: Text(l10n.admissionsScoreTest)),
                  DropdownMenuItem(value: 'interview', child: Text(l10n.admissionsScoreInterview)),
                ],
                onChanged: (value) => setDialogState(() => kind = value ?? 'test'),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              TextField(
                key: const ValueKey('admissions-score-value'),
                controller: value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: l10n.admissionsScoreValue),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                Text(dialogError!, style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.admissionsBack),
            ),
            FilledButton(
              key: const ValueKey('admissions-score-save'),
              onPressed: saving
                  ? null
                  : () async {
                      final parsed = double.tryParse(value.text.trim());
                      if (parsed == null || parsed < 0 || parsed > 100) {
                        setDialogState(() => dialogError = l10n.admissionsScoreValue);
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        final entry = await widget.repository.addScore(
                          _enquiry.id,
                          kind: kind,
                          scoreX100: (parsed * 100).round(),
                          deviceId: widget.deviceId,
                          operationId: operationId,
                        );
                        if (!dialogContext.mounted) return;
                        Navigator.of(dialogContext).pop(entry);
                      } on AdmissionsRepositoryException catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          saving = false;
                          dialogError = error.message;
                        });
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          saving = false;
                          dialogError = '$error';
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.admissionsAddScore),
            ),
          ],
        ),
      ),
    );
    if (added != null && mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isUrdu = l10n.localeName.startsWith('ur');
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.admissionsDetail)),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(_enquiry.childName, style: theme.textTheme.titleLarge),
                          ),
                          Chip(label: Text(_enquiry.stage.labelFor(isUrdu))),
                        ],
                      ),
                      if (_enquiry.childNameUrdu.isNotEmpty)
                        Text(
                          _enquiry.childNameUrdu,
                          textDirection: TextDirection.rtl,
                          style: const TextStyle(fontFamily: 'Noto Nastaliq Urdu', fontSize: 16, height: 1.9),
                        ),
                      const SizedBox(height: 4),
                      Text(_enquiry.reference),
                      Text('${l10n.admissionsClass}: ${_enquiry.classLabel}'),
                      Text('${l10n.admissionsGuardianName}: ${_enquiry.guardianName}'),
                      Text('${l10n.admissionsPhone}: ${_enquiry.guardianPhone}'),
                      Text('${l10n.admissionsSource}: ${_enquiry.source.labelFor(isUrdu)}'),
                      if (_enquiry.notes.isNotEmpty) Text(_enquiry.notes),
                      if (_enquiry.lostReason.isNotEmpty)
                        Text('${l10n.admissionsReasonLabel}: ${_enquiry.lostReason}'),
                      if (_enquiry.followUpAt != null)
                        Text(
                          '${l10n.admissionsFollowUp}: ${_formatTime(_enquiry.followUpAt!)}'
                          '${_enquiry.followUpNote.isEmpty ? '' : ' · ${_enquiry.followUpNote}'}',
                          key: const ValueKey('admissions-followup-current'),
                        ),
                      if (_enquiry.guardianPhone.trim().isNotEmpty) ...[
                        const SizedBox(height: CampusCoreSpacing.x2),
                        Wrap(
                          spacing: CampusCoreSpacing.x2,
                          runSpacing: CampusCoreSpacing.x1,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-call'),
                              onPressed: () => _openContact((a) => a.call(_enquiry.guardianPhone)),
                              icon: const Icon(Icons.call_outlined),
                              label: Text(l10n.admissionsCall),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-whatsapp'),
                              onPressed: () => _openContact((a) => a.whatsApp(
                                    _enquiry.guardianPhone,
                                    '${l10n.admissionsWhatsAppMessage} ${_enquiry.childName} (${_enquiry.classLabel})',
                                  )),
                              icon: const Icon(Icons.chat_outlined),
                              label: Text(l10n.admissionsWhatsApp),
                            ),
                          ],
                        ),
                      ],
                      if (_enquiry.familyId.isNotEmpty) ...[
                        const SizedBox(height: CampusCoreSpacing.x2),
                        Chip(
                          avatar: const Icon(Icons.family_restroom, size: 18),
                          label: Text(l10n.admissionsFamilyShare),
                        ),
                      ],
                      const SizedBox(height: CampusCoreSpacing.x3),
                      Wrap(
                        spacing: CampusCoreSpacing.x2,
                        runSpacing: CampusCoreSpacing.x2,
                        children: [
                          if (widget.canWrite)
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-stage-change'),
                              onPressed: _openStageDialog,
                              icon: const Icon(Icons.swap_horiz),
                              label: Text(l10n.admissionsChangeStage),
                            ),
                          if (widget.canWrite)
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-followup-open'),
                              onPressed: _openFollowUpDialog,
                              icon: const Icon(Icons.event_outlined),
                              label: Text(l10n.admissionsSetFollowUp),
                            ),
                          if (widget.canWrite && _enquiry.stage == AdmissionStage.result)
                            FilledButton.icon(
                              key: const ValueKey('admissions-convert'),
                              onPressed: _convert,
                              icon: const Icon(Icons.how_to_reg_outlined),
                              label: Text(l10n.admissionsConvert),
                            ),
                          if (widget.canWrite)
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-add-score'),
                              onPressed: _openScoreDialog,
                              icon: const Icon(Icons.add),
                              label: Text(l10n.admissionsAddScore),
                            ),
                          OutlinedButton.icon(
                            key: const ValueKey('admissions-quote-open'),
                            onPressed: _openQuote,
                            icon: const Icon(Icons.calculate_outlined),
                            label: Text(l10n.admissionsQuoteTitle),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('admissions-pack-open'),
                            onPressed: _openPack,
                            icon: const Icon(Icons.description_outlined),
                            label: Text(l10n.admissionsPackOpen),
                          ),
                        ],
                      ),
                      if (!widget.canWrite) ...[
                        const SizedBox(height: CampusCoreSpacing.x2),
                        Text(l10n.admissionsNoWrite),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              if (_error != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                    child: Column(
                      children: [
                        Text(_error!),
                        const SizedBox(height: CampusCoreSpacing.x2),
                        OutlinedButton(
                          onPressed: _reload,
                          child: Text(l10n.admissionsRetry),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                Text(l10n.admissionsHistory, style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x1),
                if (_history.isEmpty)
                  const Text('—')
                else
                  for (final event in _history)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.timeline),
                        title: Text(
                          '${AdmissionStage.fromWire(event.fromStage).labelFor(isUrdu)} → '
                          '${AdmissionStage.fromWire(event.toStage).labelFor(isUrdu)}',
                        ),
                        subtitle: Text(
                          '${event.reason} · ${event.actorUserId} · ${_formatTime(event.occurredAt)}',
                        ),
                      ),
                    ),
                const SizedBox(height: CampusCoreSpacing.x3),
                Text(l10n.admissionsScoresTitle, style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x1),
                if (_scores.isEmpty)
                  const Text('—')
                else
                  for (final score in _scores)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.grade_outlined),
                        title: Text(
                          '${score.kind == 'interview' ? l10n.admissionsScoreInterview : l10n.admissionsScoreTest}: '
                          '${(score.scoreX100 / 100).toStringAsFixed(2)}',
                        ),
                        subtitle: Text(
                          '${score.enteredBy}${score.deviceId.isEmpty ? '' : ' · ${score.deviceId}'} · '
                          '${_formatTime(score.enteredAt)}',
                        ),
                      ),
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime utc) {
    final local = utc.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}
