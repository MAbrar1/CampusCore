import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fees/fees_models.dart' show formatMinor;
import 'cash_models.dart';
import 'cash_repository.dart';
import 'cash_text.dart';

/// The collector's handover inbox (MON-06).
///
/// A second person lists the slips that wait for a count, enters the counted
/// cash, gives a reason for any difference, and sees the outcome. It uses the
/// existing receive route; the server refuses the closer and recomputes the
/// variance.
class HandoverInboxScreen extends StatefulWidget {
  const HandoverInboxScreen({super.key, required this.repository});

  final CashRepository repository;

  @override
  State<HandoverInboxScreen> createState() => _HandoverInboxScreenState();
}

class _HandoverInboxScreenState extends State<HandoverInboxScreen> {
  late Future<List<HandoverSlip>> _future = widget.repository.pendingHandovers()..ignore();
  final Map<String, String> _keys = <String, String>{};
  HandoverReceipt? _receipt;
  String? _slipId;
  bool _busy = false;
  String? _error;

  void _reload() {
    setState(() {
      _future = widget.repository.pendingHandovers()..ignore();
    });
  }

  Future<void> _count(HandoverSlip slip) async {
    final input = await showDialog<_CountInput>(
      context: context,
      builder: (context) => _CountDialog(slip: slip),
    );
    if (input == null || !mounted) return;
    final key = _keys.putIfAbsent(slip.id, newCashKey);
    setState(() {
      _busy = true;
      _error = null;
      _receipt = null;
      _slipId = slip.id;
    });
    try {
      final receipt = await widget.repository.receive(
        handoverId: slip.id,
        countedMinor: input.countedMinor,
        outcome: input.outcome,
        varianceReason: input.reason,
        verificationCode: input.code,
        idempotencyKey: key,
      );
      _keys.remove(slip.id);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _receipt = receipt;
      });
      _reload();
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cashReceiveMessage(context, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.cashInboxTitle)),
      body: FutureBuilder<List<HandoverSlip>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('cash-inbox-error'),
              title: l10n.cashErrorLoad,
              description: l10n.cashInboxSubtitle,
              icon: Icons.error_outline,
              action: FilledButton(
                onPressed: _reload,
                child: Text(l10n.cashRetry),
              ),
            );
          }
          final slips = snapshot.data ?? const <HandoverSlip>[];
          if (slips.isEmpty) {
            return CampusCoreEmptyState(
              key: const Key('cash-inbox-empty'),
              title: l10n.cashInboxEmptyTitle,
              description: l10n.cashInboxEmptyBody,
              icon: Icons.inbox_outlined,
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
                title: l10n.cashInboxTitle,
                subtitle: l10n.cashInboxSubtitle,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x3),
                  child: Text(
                    _error!,
                    key: const Key('cash-inbox-form-error'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: CampusCoreSemantic.of(context).dangerFg,
                        ),
                  ),
                ),
              if (_receipt != null) _ReceiptCard(receipt: _receipt!, slipId: _slipId),
              const SizedBox(height: CampusCoreSpacing.x3),
              for (final slip in slips)
                Card(
                  key: Key('cash-inbox-slip-${slip.id}'),
                  child: ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text('${slip.slipNo} · ${slip.counterCode}'),
                    subtitle: Text(
                      '${slip.businessDate} · ${l10n.cashInboxExpected} '
                      '${formatMinor(slip.totalMinor, currency: slip.currency)}',
                    ),
                    trailing: FilledButton(
                      key: Key('cash-inbox-count-${slip.id}'),
                      onPressed: _busy ? null : () => _count(slip),
                      child: Text(l10n.cashInboxSubmit),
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

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({required this.receipt, this.slipId});

  final HandoverReceipt receipt;
  final String? slipId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final semantic = CampusCoreSemantic.of(context);
    final disputed = receipt.outcome == CashOutcome.disputed;
    final fg = disputed ? semantic.dangerFg : semantic.successFg;
    final bg = disputed ? semantic.dangerBg : semantic.successBg;
    return Container(
      key: const Key('cash-inbox-receipt'),
      width: double.infinity,
      padding: const EdgeInsets.all(CampusCoreSpacing.x4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(CampusCoreRadius.medium)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            receipt.outcome == CashOutcome.disputed
                ? l10n.cashInboxOutcomeDispute
                : l10n.cashInboxReceived,
            style: theme.textTheme.titleMedium?.copyWith(color: fg),
          ),
          const SizedBox(height: CampusCoreSpacing.x1),
          Text(
            '${l10n.cashInboxCounted} ${formatMinor(receipt.countedMinor)} · '
            '${l10n.cashInboxExpected} ${formatMinor(receipt.expectedMinor)}',
            style: theme.textTheme.bodyMedium,
          ),
          Text(
            '${l10n.cashInboxVariance} ${formatMinor(receipt.varianceMinor)}',
            key: const Key('cash-inbox-variance'),
            style: theme.textTheme.bodyMedium,
          ),
          if (receipt.reason.isNotEmpty)
            Text('${l10n.cashInboxReason}: ${receipt.reason}', style: theme.textTheme.bodySmall),
          // The receipt names the persisted second principal, which the database
          // checked is an active tenant user and not the closer.
          if (receipt.approverId.isNotEmpty)
            Text(
              '${l10n.cashInboxApprover}: ${shortId(receipt.approverId)}',
              key: const Key('cash-inbox-approver'),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

class _CountInput {
  const _CountInput({
    required this.countedMinor,
    required this.outcome,
    required this.reason,
    required this.code,
  });

  final int countedMinor;
  final String outcome;
  final String reason;
  final String code;
}

class _CountDialog extends StatefulWidget {
  const _CountDialog({required this.slip});

  final HandoverSlip slip;

  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  late final TextEditingController _counted =
      TextEditingController(text: cashMinorText(widget.slip.totalMinor));
  final TextEditingController _reason = TextEditingController();
  final TextEditingController _code = TextEditingController();
  bool _dispute = false;
  String? _error;

  @override
  void dispose() {
    _counted.dispose();
    _reason.dispose();
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    final counted = parseCashAmount(_counted.text);
    if (counted == null) {
      setState(() => _error = l10n.cashErrorAmount);
      return;
    }
    final variance = counted != widget.slip.totalMinor;
    final reason = _reason.text.trim();
    if ((variance || _dispute) && reason.length < 4) {
      setState(() => _error = l10n.cashReasonRequired);
      return;
    }
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _error = l10n.cashVerifyCodeRequired);
      return;
    }
    final outcome = _dispute
        ? CashOutcome.disputed
        : variance
            ? CashOutcome.acceptedWithVariance
            : CashOutcome.accepted;
    Navigator.of(context).pop(
      _CountInput(countedMinor: counted, outcome: outcome, reason: reason, code: code),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('${l10n.cashSlip} ${widget.slip.slipNo}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.cashInboxExpected} '
              '${formatMinor(widget.slip.totalMinor, currency: widget.slip.currency)} '
              '· ${l10n.cashInboxClosedBy} ${shortId(widget.slip.closedBy)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            TextField(
              key: const Key('cash-inbox-counted'),
              controller: _counted,
              autofocus: true,
              enabled: !_dispute,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(
                labelText: l10n.cashInboxCounted,
                prefixText: 'PKR ',
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('cash-inbox-reason'),
              controller: _reason,
              decoration: InputDecoration(labelText: l10n.cashInboxReason),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('cash-inbox-code'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: l10n.cashVerifyCode,
                helperText: l10n.cashInboxCodeHelp,
              ),
            ),
            SwitchListTile(
              key: const Key('cash-inbox-dispute'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.cashInboxOutcomeDispute),
              value: _dispute,
              onChanged: (value) => setState(() => _dispute = value),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const Key('cash-inbox-dialog-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cash-inbox-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cashInboxCancel),
        ),
        FilledButton(
          key: const Key('cash-inbox-submit'),
          onPressed: _submit,
          child: Text(l10n.cashInboxSubmit),
        ),
      ],
    );
  }
}
