import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees/fees_models.dart' show formatMinor;
import 'cash_models.dart';
import 'cash_photo.dart';
import 'cash_repository.dart';
import 'cash_text.dart';

/// Read-only history of closed and disputed cash days.
///
/// An auditor sees the totals, the counted cash, the variance and the receipt
/// approver. The screen has no control that changes a day.
class CashDayHistoryScreen extends StatefulWidget {
  const CashDayHistoryScreen({super.key, required this.repository});

  final CashRepository repository;

  @override
  State<CashDayHistoryScreen> createState() => _CashDayHistoryScreenState();
}

class _CashDayHistoryScreenState extends State<CashDayHistoryScreen> {
  late Future<List<CashDayHistory>> _future = widget.repository.cashDayHistory()..ignore();

  void _reload() {
    setState(() {
      _future = widget.repository.cashDayHistory()..ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.cashHistoryTitle)),
      body: FutureBuilder<List<CashDayHistory>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('cash-history-error'),
              title: l10n.cashErrorLoad,
              description: l10n.cashHistorySubtitle,
              icon: Icons.error_outline,
              action: FilledButton(
                onPressed: _reload,
                child: Text(l10n.cashRetry),
              ),
            );
          }
          final items = snapshot.data ?? const <CashDayHistory>[];
          if (items.isEmpty) {
            return CampusCoreEmptyState(
              key: const Key('cash-history-empty'),
              title: l10n.cashHistoryEmptyTitle,
              description: l10n.cashHistoryEmptyBody,
              icon: Icons.history_outlined,
              action: OutlinedButton(
                onPressed: _reload,
                child: Text(l10n.cashRetry),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x6),
            children: [
              CampusCorePageHeader(
                title: l10n.cashHistoryTitle,
                subtitle: l10n.cashHistorySubtitle,
              ),
              for (final day in items)
                _HistoryCard(day: day, repository: widget.repository, l10n: l10n, theme: theme),
            ],
          );
        },
      ),
    );
  }
}

/// One closed day. An auditor can open its recorded expenses and the stored
/// photo of each expense; nothing here changes the day.
class _HistoryCard extends StatefulWidget {
  const _HistoryCard({
    required this.day,
    required this.repository,
    required this.l10n,
    required this.theme,
  });

  final CashDayHistory day;
  final CashRepository repository;
  final AppLocalizations l10n;
  final ThemeData theme;

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> {
  bool _open = false;
  bool _loading = false;
  String? _error;
  List<ExpenseEntry> _expenses = const <ExpenseEntry>[];

  Future<void> _toggle() async {
    if (_open) {
      setState(() => _open = false);
      return;
    }
    setState(() {
      _open = true;
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.repository.expenses(widget.day.cashDayId);
      if (!mounted) return;
      setState(() {
        _expenses = rows;
        _loading = false;
      });
    } on CashException {
      if (!mounted) return;
      setState(() {
        _error = AppLocalizations.of(context).cashHistoryExpensesFailed;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final theme = widget.theme;
    final day = widget.day;
    final semantic = CampusCoreSemantic.of(context);
    final disputed = day.state == 'disputed' || day.outcome == CashOutcome.disputed;
    final tone = disputed
        ? semantic.dangerFg
        : day.hasVariance
            ? semantic.warningFg
            : semantic.successFg;
    final outcome = switch (day.outcome) {
      CashOutcome.accepted => l10n.cashHistoryAccepted,
      CashOutcome.acceptedWithVariance => l10n.cashHistoryWithVariance,
      CashOutcome.disputed => l10n.cashHistoryDisputed,
      _ => day.state,
    };
    return Card(
      key: Key('cash-history-${day.cashDayId}'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${day.businessDate} · ${day.counterCode}',
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  outcome,
                  style: theme.textTheme.bodySmall?.copyWith(color: tone),
                ),
              ],
            ),
            if (day.slipNo.isNotEmpty)
              Text('${l10n.cashSlip} ${day.slipNo}', style: theme.textTheme.bodySmall),
            Text(
              '${l10n.cashHistoryTotal} ${formatMinor(day.totalMinor, currency: day.currency)} · '
              '${l10n.cashHistoryCounted} ${formatMinor(day.countedMinor, currency: day.currency)}',
              style: theme.textTheme.bodySmall,
            ),
            Text(
              '${l10n.cashHistoryVariance} ${formatMinor(day.varianceMinor, currency: day.currency)}',
              key: Key('cash-history-variance-${day.cashDayId}'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: day.hasVariance ? tone : null,
              ),
            ),
            if (day.reason.isNotEmpty)
              Text('${l10n.cashInboxReason}: ${day.reason}', style: theme.textTheme.bodySmall),
            // The receipt names the persisted second principal, not the person
            // who closed the day. The name is shown; the id is only a fallback
            // for a receipt stored before the name was read.
            Text(
              '${l10n.cashHistoryApprover} '
              '${day.approverId.isEmpty ? l10n.cashHistoryNoReceipt : day.approverName.isNotEmpty ? day.approverName : shortId(day.approverId)}',
              key: Key('cash-history-approver-${day.cashDayId}'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            OutlinedButton.icon(
              key: Key('cash-history-expenses-${day.cashDayId}'),
              onPressed: _toggle,
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18),
              label: Text(_open ? l10n.cashHistoryHideExpenses : l10n.cashHistoryExpenses),
            ),
            if (_open) ...[
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: CampusCoreSpacing.x2),
                  child: LinearProgressIndicator(),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                  child: Text(
                    _error!,
                    key: Key('cash-history-expenses-error-${day.cashDayId}'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: CampusCoreSemantic.of(context).dangerFg,
                    ),
                  ),
                ),
              if (!_loading && _error == null && _expenses.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                  child: Text(
                    l10n.cashHistoryNoExpenses,
                    key: Key('cash-history-no-expenses-${day.cashDayId}'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              for (final expense in _expenses)
                Padding(
                  key: Key('cash-history-expense-${expense.id}'),
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${expense.categoryLabel} · '
                              '${formatMinor(expense.amountMinor, currency: expense.currency)}',
                              style: theme.textTheme.bodyMedium,
                            ),
                            if (expense.note.isNotEmpty)
                              Text(expense.note, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                      if (expense.photoFileId.isNotEmpty)
                        TextButton.icon(
                          key: Key('cash-history-photo-${expense.id}'),
                          onPressed: () => showExpensePhoto(
                            context,
                            repository: widget.repository,
                            photoFileId: expense.photoFileId,
                          ),
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: Text(l10n.cashPhotoView),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
