import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees/fees_models.dart' show formatMinor;
import 'cash_models.dart';
import 'cash_photo.dart';
import 'cash_repository.dart';
import 'cash_text.dart';

/// The supervisor's approval list for the whole branch.
///
/// A cashier records an above-cap expense on the close screen, but cannot
/// approve it there. This screen lists every pending expense of the branch, so a
/// second person decides it away from the cashier's own day.
class CashApprovalScreen extends StatefulWidget {
  const CashApprovalScreen({super.key, required this.repository});

  final CashRepository repository;

  @override
  State<CashApprovalScreen> createState() => _CashApprovalScreenState();
}

class _CashApprovalScreenState extends State<CashApprovalScreen> {
  late Future<List<ExpenseEntry>> _future = widget.repository.pendingExpenses()..ignore();
  bool _busy = false;
  String? _error;

  void _reload() {
    setState(() {
      _future = widget.repository.pendingExpenses()..ignore();
    });
  }

  Future<void> _decide(ExpenseEntry expense, String decision) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    String reason = '';
    if (decision == 'rejected') {
      final text = await showDialog<String>(
        context: context,
        builder: (context) => _RejectDialog(
          title: l10n.cashExpenseReject,
          hint: l10n.cashExpenseDecisionReason,
          requiredError: l10n.cashExpenseDecisionReasonRequired,
          confirm: l10n.cashExpenseReject,
        ),
      );
      if (text == null || !mounted) return;
      reason = text;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.decideExpense(
        expenseId: expense.id,
        decision: decision,
        reason: reason,
      );
      _reload();
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() => _error = cashMessage(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.cashApprovalsTitle)),
      body: FutureBuilder<List<ExpenseEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('cash-approvals-error'),
              title: l10n.cashErrorLoad,
              description: l10n.cashApprovalsSubtitle,
              icon: Icons.error_outline,
              action: FilledButton(
                onPressed: _reload,
                child: Text(l10n.cashRetry),
              ),
            );
          }
          final items = snapshot.data ?? const <ExpenseEntry>[];
          if (items.isEmpty) {
            return CampusCoreEmptyState(
              key: const Key('cash-approvals-empty'),
              title: l10n.cashApprovalsEmptyTitle,
              description: l10n.cashApprovalsEmptyBody,
              icon: Icons.fact_check_outlined,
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
                title: l10n.cashApprovalsTitle,
                subtitle: l10n.cashApprovalsSubtitle,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x3),
                  child: Text(
                    _error!,
                    key: const Key('cash-approvals-error-note'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: CampusCoreSemantic.of(context).dangerFg,
                    ),
                  ),
                ),
              for (final expense in items)
                Card(
                  key: Key('cash-approval-${expense.id}'),
                  child: Padding(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                expense.categoryLabel,
                                style: theme.textTheme.titleSmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              formatMinor(expense.amountMinor, currency: expense.currency),
                              style: theme.textTheme.titleSmall,
                            ),
                          ],
                        ),
                        Text(
                          '${expense.counterCode} · ${expense.businessDate}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (expense.note.isNotEmpty)
                          Text(expense.note, style: theme.textTheme.bodySmall),
                        Text(
                          '${l10n.cashApprovalsEnteredBy} ${shortId(expense.enteredBy)}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (expense.photoFileId.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                            child: OutlinedButton.icon(
                              key: Key('cash-approval-photo-${expense.id}'),
                              onPressed: () => showExpensePhoto(
                                context,
                                repository: widget.repository,
                                photoFileId: expense.photoFileId,
                              ),
                              icon: const Icon(Icons.image_outlined, size: 18),
                              label: Text(l10n.cashPhotoView),
                            ),
                          ),
                        const SizedBox(height: CampusCoreSpacing.x2),
                        Wrap(
                          spacing: CampusCoreSpacing.x2,
                          children: [
                            FilledButton(
                              key: Key('cash-approve-${expense.id}'),
                              onPressed: _busy ? null : () => _decide(expense, 'approved'),
                              child: Text(l10n.cashExpenseApprove),
                            ),
                            OutlinedButton(
                              key: Key('cash-reject-${expense.id}'),
                              onPressed: _busy ? null : () => _decide(expense, 'rejected'),
                              child: Text(l10n.cashExpenseReject),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Asks for a short reason and refuses a blank one.
class _RejectDialog extends StatefulWidget {
  const _RejectDialog({
    required this.title,
    required this.hint,
    required this.requiredError,
    required this.confirm,
  });

  final String title;
  final String hint;
  final String requiredError;
  final String confirm;

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final TextEditingController _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _reason.text.trim();
    if (value.length < 4) {
      setState(() => _error = widget.requiredError);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('cash-approval-reason-field'),
              controller: _reason,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.hint),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _error!,
                  key: const Key('cash-approval-reason-error'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: CampusCoreSemantic.of(context).dangerFg,
                      ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context).cashInboxCancel),
        ),
        FilledButton(
          key: const Key('cash-approval-reason-confirm'),
          onPressed: _submit,
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}
