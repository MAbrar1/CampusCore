import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'admission_enquiry_detail_screen.dart';
import 'admission_rules_screen.dart';
import 'admissions_models.dart';
import 'admissions_repository.dart';
import 'contact_actions.dart';
import 'enquiry_form_screen.dart';
import 'stage_change_dialog.dart';

enum _BannerKind { saved, queuedOffline, flushDone, flushError }

/// FAM-01 admissions workspace: enquiry inbox, stage pipeline board and merit
/// list. Offline captures wait in the queue with stable operation ids.
class AdmissionsScreen extends StatefulWidget {
  const AdmissionsScreen({
    super.key,
    required this.repository,
    this.queue,
    this.canWrite = false,
    this.deviceId = '',
    this.quoteCache,
    this.contactActions,
    this.printService,
    this.tenant,
  });

  final AdmissionsRepository repository;
  final AdmissionsQueue? queue;
  final bool canWrite;
  final String deviceId;
  final AdmissionsQuoteCache? quoteCache;
  final AdmissionsContactActions? contactActions;
  final ReceiptPrintService? printService;
  final TenantIdentity? tenant;

  @override
  State<AdmissionsScreen> createState() => _AdmissionsScreenState();
}

class _AdmissionsScreenState extends State<AdmissionsScreen> {
  final TextEditingController _search = TextEditingController();
  late final AdmissionsQuoteCache _quoteCache = widget.quoteCache ?? AdmissionsQuoteCache();
  List<AdmissionEnquiry> _items = const [];
  List<AdmissionMeritRow> _merit = const [];
  List<AdmissionReminder> _reminders = const [];
  bool _loading = true;
  bool _offline = false;
  bool _meritLoading = false;
  String? _error;
  String? _meritError;
  int _tab = 0;
  String _query = '';
  int _pending = 0;
  bool _sending = false;
  _BannerKind? _banner;
  String? _bannerError;

  @override
  void initState() {
    super.initState();
    _pending = widget.queue?.pendingCount ?? 0;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final items = await widget.repository.listEnquiries(query: _query);
      List<AdmissionReminder> reminders = const [];
      try {
        reminders = await widget.repository.reminders();
      } catch (_) {
        // Reminders are a nudge layer; the inbox still works without them.
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _reminders = reminders;
        _loading = false;
        _offline = false;
      });
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      if (error.isOffline && _items.isNotEmpty) {
        setState(() {
          _loading = false;
          _offline = true;
        });
        return;
      }
      setState(() {
        _loading = false;
        _offline = error.isOffline;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _loadMerit() async {
    setState(() {
      _meritLoading = true;
      _meritError = null;
    });
    try {
      final rows = await widget.repository.merit();
      if (!mounted) return;
      setState(() {
        _merit = rows;
        _meritLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _meritLoading = false;
        _meritError = '$error';
      });
    }
  }

  Future<void> _selectTab(int tab) async {
    setState(() => _tab = tab);
    if (tab == 2) await _loadMerit();
  }

  Future<void> _newEnquiry() async {
    final result = await Navigator.of(context).push<AdmissionsSubmitResult>(
      MaterialPageRoute(
        builder: (_) => AdmissionEnquiryFormScreen(
          repository: widget.repository,
          queue: widget.queue,
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _pending = widget.queue?.pendingCount ?? 0;
      _banner = result.queued ? _BannerKind.queuedOffline : _BannerKind.saved;
    });
    if (!result.queued) await _load();
  }

  Future<void> _sendWaiting() async {
    final queue = widget.queue;
    if (queue == null) return;
    setState(() {
      _sending = true;
      _banner = null;
      _bannerError = null;
    });
    final result = await queue.flush();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _pending = result.pending;
      _banner = result.sent > 0 ? _BannerKind.flushDone : _BannerKind.flushError;
      _bannerError = result.lastError;
    });
    await _load();
  }

  Future<void> _openEnquiry(AdmissionEnquiry enquiry) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdmissionEnquiryDetailScreen(
          repository: widget.repository,
          enquiry: enquiry,
          canWrite: widget.canWrite,
          quoteCache: _quoteCache,
          deviceId: widget.deviceId,
          contactActions: widget.contactActions,
          printService: widget.printService,
          tenant: widget.tenant,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isUrdu = l10n.localeName.startsWith('ur');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.admissionsTitle, style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 2),
                      Text(l10n.admissionsSubtitle, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                if (!widget.canWrite)
                  Padding(
                    padding: const EdgeInsets.only(right: CampusCoreSpacing.x2),
                    child: Chip(label: Text(l10n.admissionsNoWrite)),
                  ),
                IconButton(
                  tooltip: l10n.admissionsRetry,
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
                if (widget.canWrite)
                  FilledButton.icon(
                    key: const ValueKey('admissions-new-enquiry'),
                    onPressed: _newEnquiry,
                    icon: const Icon(Icons.person_add_alt_1_outlined),
                    label: Text(l10n.admissionsNewEnquiry),
                  ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            SegmentedButton<int>(
              segments: [
                ButtonSegment(
                  value: 0,
                  icon: const Icon(Icons.inbox_outlined),
                  label: Text(l10n.admissionsTabInbox, key: const ValueKey('admissions-tab-inbox')),
                ),
                ButtonSegment(
                  value: 1,
                  icon: const Icon(Icons.view_kanban_outlined),
                  label: Text(l10n.admissionsTabPipeline, key: const ValueKey('admissions-tab-pipeline')),
                ),
                ButtonSegment(
                  value: 2,
                  icon: const Icon(Icons.leaderboard_outlined),
                  label: Text(l10n.admissionsTabMerit, key: const ValueKey('admissions-tab-merit')),
                ),
                ButtonSegment(
                  value: 3,
                  icon: const Icon(Icons.rule_outlined),
                  label: Text(isUrdu ? 'قواعد' : 'Rules', key: const ValueKey('admissions-tab-rules')),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (selection) => _selectTab(selection.first),
            ),
            if (_pending > 0) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Material(
                color: theme.colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: CampusCoreSpacing.x3, vertical: CampusCoreSpacing.x1),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${l10n.admissionsOfflinePending}: $_pending',
                          key: const ValueKey('admissions-pending-count'),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('admissions-send-waiting'),
                        onPressed: _sending ? null : _sendWaiting,
                        child: Text(l10n.admissionsSendWaiting),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_banner != null || _offline) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                switch (_banner) {
                  _BannerKind.saved => l10n.admissionsSaved,
                  _BannerKind.queuedOffline => l10n.admissionsSavedOffline,
                  _BannerKind.flushDone => l10n.admissionsSaved,
                  _BannerKind.flushError =>
                    '${l10n.admissionsOfflinePending}: ${_pending}${_bannerError == null ? '' : ' · $_bannerError'}',
                  null => l10n.admissionsOfflineReadOnly,
                },
                key: const ValueKey('admissions-banner'),
              ),
            ],
            if (_reminders.isNotEmpty) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                '${l10n.admissionsReminders}: ${_reminders.length} · '
                '${_reminders.where((r) => r.overdue).length} ${l10n.admissionsSlaOverdue}',
                key: const ValueKey('admissions-reminders-summary'),
              ),
            ],
            const SizedBox(height: CampusCoreSpacing.x3),
            Expanded(
              child: switch (_tab) {
                1 => _pipeline(context, isUrdu, l10n),
                2 => _meritView(context, l10n),
                3 => widget.repository is AdmissionsRulesRepository
                    ? AdmissionRulesPanel(
                        repository: widget.repository as AdmissionsRulesRepository,
                        enquiries: _items,
                        canWrite: widget.canWrite,
                        queue: widget.queue,
                        onPendingChanged: () {
                          if (mounted) setState(() => _pending = widget.queue?.pendingCount ?? 0);
                        },
                      )
                    : Center(child: Text(isUrdu ? 'قواعد کی سہولت دستیاب نہیں۔' : 'Admissions rules are not connected.')),
                _ => _inbox(context, l10n),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _inbox(BuildContext context, AppLocalizations l10n) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return CampusCoreEmptyState(
        title: l10n.admissionsErrorTitle,
        description: _error!,
        icon: Icons.cloud_off_outlined,
        action: FilledButton(
          key: const ValueKey('admissions-retry'),
          onPressed: _load,
          child: Text(l10n.admissionsRetry),
        ),
      );
    }
    return Column(
      children: [
        TextField(
          key: const ValueKey('admissions-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: l10n.admissionsSearchHint,
          ),
          onSubmitted: (value) {
            _query = value;
            _load();
          },
        ),
        const SizedBox(height: CampusCoreSpacing.x2),
        Expanded(
          child: _items.isEmpty
              ? CampusCoreEmptyState(
                  key: const ValueKey('admissions-empty'),
                  title: l10n.admissionsEmptyTitle,
                  description: l10n.admissionsEmptyBody,
                  icon: Icons.assignment_outlined,
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: CampusCoreSpacing.x1),
                    itemBuilder: (context, index) {
                      final e = _items[index];
                      return Card(
                        key: ValueKey('admissions-enquiry-card-${e.reference}'),
                        child: ListTile(
                          onTap: () => _openEnquiry(e),
                          leading: CircleAvatar(
                            child: Text(e.childName.trim().isEmpty ? '?' : e.childName.trim().substring(0, 1)),
                          ),
                          title: Text(e.childName),
                          subtitle: Text('${e.reference} · ${e.guardianPhone} · ${e.source.labelFor(l10n.localeName.startsWith('ur'))}'),
                          trailing: Chip(label: Text(e.stage.labelFor(l10n.localeName.startsWith('ur')))),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _handleDrop(AdmissionEnquiry enquiry, AdmissionStage target) async {
    if (!widget.canWrite) return;
    if (!admissionStageOptions(enquiry.stage).contains(target)) return;
    final changed = await showAdmissionStageDialog(
      context,
      repository: widget.repository,
      enquiry: enquiry,
      initialTarget: target,
    );
    if (changed != null && mounted) await _load();
  }

  Widget _boardCard(AdmissionEnquiry e, AppLocalizations l10n) {
    final overdue = _reminders.any((r) => r.enquiryId == e.id && r.overdue);
    Widget card({Key? key}) => Card(
          key: key,
          child: ListTile(
            dense: true,
            onTap: () => _openEnquiry(e),
            leading: overdue ? Tooltip(message: l10n.admissionsSlaOverdue, child: const Icon(Icons.alarm, color: Colors.red)) : null,
            title: Text(e.childName),
            subtitle: Text('${e.classLabel} · ${e.reference}'),
          ),
        );
    return Draggable<AdmissionEnquiry>(
      data: e,
      feedback: Material(
        elevation: 4,
        child: SizedBox(width: 230, child: card()),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: card()),
      child: card(key: ValueKey('admissions-board-card-${e.reference}')),
    );
  }

  Widget _pipeline(BuildContext context, bool isUrdu, AppLocalizations l10n) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return CampusCoreEmptyState(
        title: l10n.admissionsErrorTitle,
        description: _error!,
        icon: Icons.cloud_off_outlined,
        action: FilledButton(onPressed: _load, child: Text(l10n.admissionsRetry)),
      );
    }
    final stages = [...admissionPipeline, AdmissionStage.lost];
    final followed = _items.where((e) => e.followUpAt != null).toList()
      ..sort((a, b) => a.followUpAt!.compareTo(b.followUpAt!));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.admissionsDragHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                height: constraints.maxHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final stage in stages)
                      SizedBox(
                        key: ValueKey('admissions-stage-${stage.wire}'),
                        width: 250,
                        child: Padding(
                          padding: const EdgeInsets.only(right: CampusCoreSpacing.x2),
                          child: DragTarget<AdmissionEnquiry>(
                            key: ValueKey('admissions-drop-${stage.wire}'),
                            onWillAcceptWithDetails: (details) =>
                                widget.canWrite && admissionStageOptions(details.data.stage).contains(stage),
                            onAcceptWithDetails: (details) => _handleDrop(details.data, stage),
                            builder: (context, candidates, rejected) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        stage.labelFor(isUrdu),
                                        style: Theme.of(context).textTheme.titleMedium,
                                      ),
                                    ),
                                    Chip(
                                      key: ValueKey('admissions-stage-count-${stage.wire}'),
                                      label: Text('${_items.where((e) => e.stage == stage).length}'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Expanded(
                                  child: ListView(
                                    children: [
                                      for (final e in _items.where((e) => e.stage == stage))
                                        _boardCard(e, l10n),
                                      if (_items.every((e) => e.stage != stage))
                                        Padding(
                                          padding: const EdgeInsets.all(CampusCoreSpacing.x2),
                                          child: Text('—', style: Theme.of(context).textTheme.bodySmall),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      key: const ValueKey('admissions-column-follow-up'),
                      width: 250,
                      child: Padding(
                        padding: const EdgeInsets.only(right: CampusCoreSpacing.x2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.admissionsFollowUpColumn,
                                    style: Theme.of(context).textTheme.titleMedium,
                                  ),
                                ),
                                Chip(label: Text('${followed.length}')),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Expanded(
                              child: ListView(
                                children: [
                                  for (final e in followed)
                                    Card(
                                      key: ValueKey('admissions-followup-card-${e.reference}'),
                                      child: ListTile(
                                        dense: true,
                                        onTap: () => _openEnquiry(e),
                                        leading: _reminders.any((r) => r.enquiryId == e.id && r.overdue)
                                            ? Tooltip(
                                                message: l10n.admissionsSlaOverdue,
                                                child: const Icon(Icons.alarm, color: Colors.red),
                                              )
                                            : null,
                                        title: Text(e.childName),
                                        subtitle: Text(
                                          '${_formatFollowUp(e.followUpAt)} · ${e.reference}'
                                          '${e.followUpNote.isEmpty ? '' : ' · ${e.followUpNote}'}',
                                        ),
                                      ),
                                    ),
                                  if (followed.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.all(CampusCoreSpacing.x2),
                                      child: Text(l10n.admissionsNoReminders, style: Theme.of(context).textTheme.bodySmall),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _formatFollowUp(DateTime? utc) {
    if (utc == null) return '';
    final local = utc.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  Widget _meritView(BuildContext context, AppLocalizations l10n) {
    if (_meritLoading) return const Center(child: CircularProgressIndicator());
    if (_meritError != null) {
      return CampusCoreEmptyState(
        title: l10n.admissionsErrorTitle,
        description: _meritError!,
        icon: Icons.cloud_off_outlined,
        action: FilledButton(onPressed: _loadMerit, child: Text(l10n.admissionsRetry)),
      );
    }
    if (_merit.isEmpty) {
      return CampusCoreEmptyState(
        title: l10n.admissionsMeritEmpty,
        description: l10n.admissionsSubtitle,
        icon: Icons.leaderboard_outlined,
      );
    }
    return ListView.separated(
      itemCount: _merit.length,
      separatorBuilder: (_, __) => const SizedBox(height: CampusCoreSpacing.x1),
      itemBuilder: (context, index) {
        final row = _merit[index];
        return Card(
          child: ListTile(
            leading: CircleAvatar(child: Text('${index + 1}')),
            title: Text(row.childName),
            subtitle: Text(
              '${row.reference} · ${l10n.admissionsScoreTest} ${(row.testAvgX100 / 100).toStringAsFixed(2)} · '
              '${l10n.admissionsScoreInterview} ${(row.interviewAvgX100 / 100).toStringAsFixed(2)} · '
              '${row.entries}',
            ),
            trailing: Text(
              (row.totalX100 / 100).toStringAsFixed(2),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            onTap: () {
              final match = _items.where((e) => e.id == row.enquiryId);
              if (match.isEmpty) return;
              _openEnquiry(match.first);
            },
          ),
        );
      },
    );
  }
}
