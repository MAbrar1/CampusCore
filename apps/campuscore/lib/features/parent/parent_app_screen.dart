import 'dart:async';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'parent_diary_view.dart';
import 'parent_models.dart';
import 'parent_repository.dart';
import 'parent_strings.dart';

/// Guardian app shell (DAY-04, H-01, H-02, H-03 and H-05).
///
/// Activation collects the school code, single-use activation code and PIN.
/// One login switches between the guardian's children, and a shared phone can
/// hold several guardian profiles. Each profile only sees its own children.
class ParentAppScreen extends StatefulWidget {
  const ParentAppScreen({
    super.key,
    required this.repository,
    this.initialSession,
    this.initialProfileBook,
    this.clock,
    this.initialLanguage = 'en',
    this.initialLowData = false,
  });

  final ParentRepository repository;
  final ParentSession? initialSession;
  final ParentProfileBook? initialProfileBook;
  final DateTime Function()? clock;
  final String initialLanguage;
  final bool initialLowData;

  @override
  State<ParentAppScreen> createState() => _ParentAppScreenState();
}

class _ParentAppScreenState extends State<ParentAppScreen> {
  late final ParentProfileBook _book;
  final TextEditingController _schoolCode = TextEditingController();
  final TextEditingController _activationCode = TextEditingController();
  final TextEditingController _pin = TextEditingController();

  ParentSession? _session;
  String? _activeChildId;
  ParentHomeResult? _result;
  ParentQuranSummary? _quran;
  bool _quranLoading = false;
  String? _quranError;
  String? _error;
  String? _activationError;
  bool _loading = false;
  bool _activating = false;
  bool _activatingNewProfile = false;
  int _tabIndex = 0;
  late String _language = widget.initialLanguage;
  late bool _lowData = widget.initialLowData;

  ParentStrings get _strings => ParentStrings(_language);

  @override
  void initState() {
    super.initState();
    _book = widget.initialProfileBook ?? ParentProfileBook();
    final initial = widget.initialSession;
    if (initial != null) {
      if (_book.find(initial.guardianId) == null) _book.add(initial);
      _session = initial;
      if (initial.children.isNotEmpty) _activeChildId = initial.children.first.id;
      _load();
    }
  }

  @override
  void dispose() {
    _schoolCode.dispose();
    _activationCode.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submitActivation() async {
    if (_activating) return;
    setState(() {
      _activating = true;
      _activationError = null;
    });
    try {
      final session = await widget.repository.activate(
        schoolCode: _schoolCode.text,
        activationCode: _activationCode.text,
        pin: _pin.text,
      );
      if (!mounted) return;
      _schoolCode.clear();
      _activationCode.clear();
      _pin.clear();
      setState(() {
        _activating = false;
        _activatingNewProfile = false;
        _book.add(session);
        _session = session;
        _activeChildId = session.children.isEmpty ? null : session.children.first.id;
        _tabIndex = 0;
        _result = null;
        _error = null;
      });
      await _load();
    } on ParentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _activating = false;
        _activationError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _activating = false;
        _activationError = 'Activation could not be completed.';
      });
    }
  }

  Future<void> _load() async {
    final session = _session;
    final childId = _activeChildId;
    if (session == null || childId == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _result = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    unawaited(_loadQuran(session, childId));
    try {
      final result = await widget.repository.loadHome(session: session, childId: childId);
      if (!mounted) return;
      if (_session?.guardianId != session.guardianId || _activeChildId != childId) return;
      setState(() {
        _loading = false;
        _result = result;
      });
    } on ParentRepositoryException catch (error) {
      if (!mounted) return;
      if (_session?.guardianId != session.guardianId || _activeChildId != childId) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'The home view did not load. Check the connection and try again.';
      });
    }
  }

  Future<void> _loadQuran(ParentSession session, String childId) async {
    if (!mounted) return;
    setState(() {
      _quran = null;
      _quranError = null;
      _quranLoading = true;
    });
    try {
      final summary = await widget.repository.loadQuranSummary(session: session, childId: childId);
      if (!mounted) return;
      if (_session?.guardianId != session.guardianId || _activeChildId != childId) return;
      setState(() {
        _quran = summary;
        _quranLoading = false;
      });
    } on ParentRepositoryException catch (error) {
      if (!mounted) return;
      if (_session?.guardianId != session.guardianId || _activeChildId != childId) return;
      setState(() {
        _quranLoading = false;
        _quranError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      if (_session?.guardianId != session.guardianId || _activeChildId != childId) return;
      setState(() {
        _quranLoading = false;
        _quranError = _strings.quranUnavailable;
      });
    }
  }

  void _selectChild(String childId) {
    if (_activeChildId == childId) return;
    setState(() {
      _activeChildId = childId;
      _result = null;
      _quran = null;
      _quranError = null;
      _error = null;
    });
    _load();
  }

  void _switchProfile(String guardianId) {
    final session = _book.find(guardianId);
    if (session == null || session.guardianId == _session?.guardianId) return;
    setState(() {
      _session = session;
      _activeChildId = session.children.isEmpty ? null : session.children.first.id;
      _result = null;
      _error = null;
      _tabIndex = 0;
    });
    _load();
  }

  Future<void> _showPayIntent(ParentFeeItem item) async {
    final strings = _strings;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('parent-pay-dialog'),
        title: Text(strings.payIntentTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(formatMinorAmount(item.amountMinor, item.currency)),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(strings.paymentId),
            SelectableText(
              item.paymentId,
              key: const Key('parent-payment-id'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(strings.payIntentHelp),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('parent-copy-payment-id'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: item.paymentId));
              if (context.mounted) Navigator.of(context).pop();
            },
            child: Text(strings.copy),
          ),
          FilledButton(
            key: const Key('parent-pay-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = _strings;
    final Widget body;
    if (_session == null || _activatingNewProfile) {
      body = _buildActivation(context, strings);
    } else {
      body = _buildApp(context, strings, _session!);
    }
    return Directionality(
      textDirection: strings.textDirection,
      child: Scaffold(
        appBar: AppBar(
          title: Text(strings.appTitle, key: const Key('parent-title')),
          actions: [
            TextButton(
              key: const Key('parent-language-toggle'),
              onPressed: () => setState(() => _language = _language == 'ur' ? 'en' : 'ur'),
              child: Text(strings.languageToggle),
            ),
          ],
        ),
        body: body,
      ),
    );
  }

  Widget _buildActivation(BuildContext context, ParentStrings strings) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        Text(strings.activate, style: theme.textTheme.headlineSmall, key: const Key('parent-activation-title')),
        const SizedBox(height: CampusCoreSpacing.x3),
        TextField(
          key: const Key('parent-school-code'),
          controller: _schoolCode,
          enabled: !_activating,
          decoration: InputDecoration(
            labelText: strings.schoolCode,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        TextField(
          key: const Key('parent-activation-code'),
          controller: _activationCode,
          enabled: !_activating,
          decoration: InputDecoration(
            labelText: strings.activationCode,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: CampusCoreSpacing.x3),
        TextField(
          key: const Key('parent-pin'),
          controller: _pin,
          enabled: !_activating,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: strings.pin,
            border: const OutlineInputBorder(),
          ),
        ),
        if (_activationError != null) ...[
          const SizedBox(height: CampusCoreSpacing.x3),
          Text(
            _activationError!,
            key: const Key('parent-activation-error'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        const SizedBox(height: CampusCoreSpacing.x4),
        Wrap(
          spacing: CampusCoreSpacing.x2,
          children: [
            FilledButton.icon(
              key: const Key('parent-activate-button'),
              onPressed: _activating ? null : _submitActivation,
              icon: _activating
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.login, size: 18),
              label: Text(strings.activate),
            ),
            if (_session != null)
              OutlinedButton(
                key: const Key('parent-cancel-activation'),
                onPressed: _activating
                    ? null
                    : () => setState(() {
                          _activatingNewProfile = false;
                          _activationError = null;
                        }),
                child: Text(strings.cancel),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildApp(BuildContext context, ParentStrings strings, ParentSession session) {
    final theme = Theme.of(context);
    final activeChild = _activeChildId == null ? null : session.childById(_activeChildId!);
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: const Key('parent-scroll'),
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(strings.welcome, style: theme.textTheme.bodySmall),
                        Text(
                          session.guardianName,
                          key: const Key('parent-guardian-name'),
                          style: theme.textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                  if (_book.profiles.length > 1)
                    DropdownButton<String>(
                      key: const Key('parent-profile-switcher'),
                      value: session.guardianId,
                      items: [
                        for (final profile in _book.profiles)
                          DropdownMenuItem(value: profile.guardianId, child: Text(profile.guardianName)),
                      ],
                      onChanged: (id) {
                        if (id != null) _switchProfile(id);
                      },
                    ),
                  TextButton(
                    key: const Key('parent-add-profile'),
                    onPressed: () => setState(() {
                      _activatingNewProfile = true;
                      _activationError = null;
                    }),
                    child: Text(strings.addProfile),
                  ),
                ],
              ),
              if (session.children.isNotEmpty) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                Wrap(
                  spacing: CampusCoreSpacing.x2,
                  runSpacing: CampusCoreSpacing.x2,
                  children: [
                    for (final child in session.children)
                      ChoiceChip(
                        key: Key('parent-child-${child.id}'),
                        label: Text('${child.displayName} · ${child.placement}'),
                        selected: child.id == _activeChildId,
                        onSelected: (_) => _selectChild(child.id),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: CampusCoreSpacing.x3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.lowDataMode,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Switch(
                    key: const Key('parent-low-data'),
                    value: _lowData,
                    onChanged: (value) => setState(() => _lowData = value),
                  ),
                ],
              ),
              if (session.children.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x6),
                  child: Text(strings.noChildren, key: const Key('parent-no-children')),
                )
              else if (activeChild == null)
                const SizedBox.shrink()
              else ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                _buildTabBody(context, strings, session, activeChild),
              ],
            ],
          ),
        ),
        BottomNavigationBar(
          currentIndex: _tabIndex,
          type: BottomNavigationBarType.fixed,
          onTap: (index) => setState(() => _tabIndex = index),
          items: [
            BottomNavigationBarItem(
              icon: const Icon(Icons.home_outlined, key: Key('parent-tab-home')),
              label: strings.home,
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.receipt_long_outlined, key: Key('parent-tab-fees')),
              label: strings.fees,
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.fact_check_outlined, key: Key('parent-tab-attendance')),
              label: strings.attendance,
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.menu_book_outlined, key: Key('parent-tab-diary')),
              label: _language == 'ur' ? 'ڈائری' : 'Diary',
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.message_outlined, key: Key('parent-tab-messages')),
              label: strings.messages,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuranCard(BuildContext context, ParentStrings strings) {
    final theme = Theme.of(context);
    if (_quranLoading) {
      return Card(
        key: const Key('parent-quran-loading'),
        child: ListTile(
          title: Text(strings.quranProgress),
          trailing: const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    if (_quranError != null) {
      return Card(
        key: const Key('parent-quran-error'),
        child: ListTile(title: Text(strings.quranProgress), subtitle: Text(strings.quranUnavailable)),
      );
    }
    final summary = _quran;
    if (summary == null) return const SizedBox.shrink();
    return Card(
      key: const Key('parent-quran-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.quranProgress, style: theme.textTheme.titleSmall),
            const SizedBox(height: CampusCoreSpacing.x1),
            if (!summary.visible)
              Text(strings.quranHidden, key: const Key('parent-quran-hidden'))
            else ...[
              Text(
                '${summary.track} · ${summary.progressPercent}%',
                key: const Key('parent-quran-summary'),
                style: theme.textTheme.headlineSmall,
              ),
              if (!_lowData) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                LinearProgressIndicator(value: summary.progressPercent / 100),
              ],
              const SizedBox(height: CampusCoreSpacing.x2),
              Text('${strings.sabq}: ${summary.sabaqCount} · ${strings.sabqi}: ${summary.sabqiCount} · ${strings.manzil}: ${summary.manzilCount}'),
              Text('${strings.revisionDebt}: ${summary.revisionDebt} · ${strings.streak}: ${summary.streakDays}'),
              if (summary.remark.isNotEmpty) ...[
                const SizedBox(height: CampusCoreSpacing.x1),
                Text('${strings.teacherRemark}: ${summary.remark}', key: const Key('parent-quran-remark')),
              ],
              for (final log in summary.logs)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${log.kind} · ${log.portion} ${log.entryDate}'),
                  subtitle: log.arabicText.isEmpty ? null : SelectableText(log.arabicText),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabBody(
    BuildContext context,
    ParentStrings strings,
    ParentSession session,
    ParentChild child,
  ) {
    final theme = Theme.of(context);
    if (_tabIndex == 3) {
      return ParentDiaryView(
        key: ValueKey<String>('${session.guardianId}|${child.id}'),
        repository: widget.repository,
        session: session,
        child: child,
        language: _language,
      );
    }
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(CampusCoreSpacing.x6),
          child: CircularProgressIndicator(key: Key('parent-loading')),
        ),
      );
    }
    if (_error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _error!,
            key: const Key('parent-error'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
          OutlinedButton(onPressed: _load, child: Text(strings.appTitle)),
        ],
      );
    }
    final result = _result;
    if (result == null) return const SizedBox.shrink();
    final home = result.home;
    final now = widget.clock?.call() ?? DateTime.now();
    final age = result.ageAt(now);
    final banners = <Widget>[
      if (result.fromCache)
        Container(
          key: const Key('parent-offline-banner'),
          margin: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
          padding: const EdgeInsets.all(CampusCoreSpacing.x3),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text('${strings.offline} · ${strings.cachedAge(age)}'),
        ),
      if (_lowData)
        Container(
          key: const Key('parent-low-data-note'),
          margin: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
          padding: const EdgeInsets.all(CampusCoreSpacing.x3),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(strings.lowDataNote(home.estimatedBytes)),
        ),
    ];
    switch (_tabIndex) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...banners,
            Card(
              key: const Key('parent-fee-card'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(strings.feeDue, style: theme.textTheme.titleSmall),
                    const SizedBox(height: CampusCoreSpacing.x1),
                    Text(
                      formatMinorAmount(home.outstandingMinor, home.feeItems.isEmpty ? 'PKR' : home.feeItems.first.currency),
                      key: const Key('parent-fee-total'),
                      style: theme.textTheme.headlineSmall,
                    ),
                    Text(
                      strings.feeDueFor(child.displayName, home.feeItems.isEmpty ? '-' : home.feeItems.first.dueOn),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (home.feeItems.isNotEmpty) ...[
                      const SizedBox(height: CampusCoreSpacing.x2),
                      FilledButton(
                        key: Key('parent-pay-${home.feeItems.first.id}'),
                        onPressed: () => _showPayIntent(home.feeItems.first),
                        child: Text(strings.payNow),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Card(
              key: const Key('parent-attendance-card'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(strings.attendanceThisMonth, style: theme.textTheme.titleSmall),
                    const SizedBox(height: CampusCoreSpacing.x1),
                    Text('${home.attendance.percent}%', style: theme.textTheme.headlineSmall),
                    if (!_lowData) ...[
                      const SizedBox(height: CampusCoreSpacing.x2),
                      LinearProgressIndicator(value: home.attendance.percent / 100),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            _buildQuranCard(context, strings),
            if (home.notice != null) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Card(
                key: const Key('parent-notice-card'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(strings.latestNotice, style: theme.textTheme.titleSmall),
                      const SizedBox(height: CampusCoreSpacing.x1),
                      Text(home.notice!.body, key: const Key('parent-notice-body')),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...banners,
            if (home.feeItems.isEmpty)
              Text(strings.noFees, key: const Key('parent-no-fees'))
            else
              Card(
                key: const Key('parent-fees-list'),
                child: Column(
                  children: [
                    for (final item in home.feeItems)
                      ListTile(
                        key: Key('parent-fee-item-${item.id}'),
                        title: Text(item.title),
                        subtitle: Text('${child.displayName} · ${strings.feeDueFor(child.displayName, item.dueOn)}'),
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(formatMinorAmount(item.amountMinor, item.currency)),
                            IconButton(
                              key: Key('parent-pay-item-${item.id}'),
                              icon: const Icon(Icons.payments_outlined),
                              onPressed: () => _showPayIntent(item),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...banners,
            Card(
              key: const Key('parent-attendance-tab'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${child.displayName} · ${child.placement}', style: theme.textTheme.titleSmall),
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text('${home.attendance.percent}%', style: theme.textTheme.headlineSmall),
                    if (!_lowData) ...[
                      const SizedBox(height: CampusCoreSpacing.x2),
                      LinearProgressIndicator(value: home.attendance.percent / 100),
                    ],
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text('${strings.present}: ${home.attendance.presentDays} · ${strings.absent}: ${home.attendance.absentDays} · ${strings.late}: ${home.attendance.lateDays}'),
                  ],
                ),
              ),
            ),
          ],
        );
      default:
        final notice = home.notice;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...banners,
            Card(
              key: const Key('parent-messages-tab'),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(strings.latestNotice, style: theme.textTheme.titleSmall),
                    const SizedBox(height: CampusCoreSpacing.x1),
                    Text(notice == null ? strings.noNotice : notice.body),
                  ],
                ),
              ),
            ),
          ],
        );
    }
  }
}
