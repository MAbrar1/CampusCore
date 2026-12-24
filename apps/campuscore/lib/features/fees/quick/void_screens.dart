import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fees_models.dart';
import '../fees_repository.dart';
import 'void_models.dart';
import 'void_repository.dart';

/// Asks for a reason (for a void request or a rejection) and refuses a blank one.
Future<String?> showVoidReasonDialog(
  BuildContext context, {
  required String title,
  required String confirm,
  String? body,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _VoidReasonDialog(title: title, body: body, confirm: confirm),
  );
}

class _VoidReasonDialog extends StatefulWidget {
  const _VoidReasonDialog({required this.title, required this.confirm, this.body});

  final String title;
  final String confirm;
  final String? body;

  @override
  State<_VoidReasonDialog> createState() => _VoidReasonDialogState();
}

class _VoidReasonDialogState extends State<_VoidReasonDialog> {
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
      setState(() => _error = 'Write a short reason, for example "wrong class charged".');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[
              Text(widget.body!, style: theme.textTheme.bodySmall),
              const SizedBox(height: CampusCoreSpacing.x2),
            ],
            TextField(
              key: const Key('void-reason-field'),
              controller: _reason,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _error!,
                  key: const Key('void-reason-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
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
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('void-reason-confirm'),
          onPressed: _submit,
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}

/// Void requests and two-step approval trail (C-35).
///
/// The list shows every request, its decision and the mirrored entry. A second
/// person can approve or reject a pending request; nothing is edited or deleted.
class VoidRequestsScreen extends StatefulWidget {
  const VoidRequestsScreen({
    super.key,
    required this.repository,
    this.policy,
    this.approver = const VoidApproverIdentity(userId: ''),
    this.now,
  });

  final FeeVoidRepository repository;

  /// Optional override for tests. Production reads the policy from the server
  /// with the trail, so the Client mirrors the rule the server enforces.
  final VoidPolicy? policy;
  final VoidApproverIdentity approver;
  final DateTime? now;

  @override
  State<VoidRequestsScreen> createState() => _VoidRequestsScreenState();
}

class _VoidRequestsScreenState extends State<VoidRequestsScreen> {
  late Future<VoidTrail> _future = widget.repository.loadTrail()..ignore();
  bool _busy = false;
  String? _error;
  String? _status;

  void _reload() {
    setState(() {
      _future = widget.repository.loadTrail()..ignore();
    });
  }

  Future<void> _decide(VoidRequestModel request, bool approve) async {
    if (_busy) return;
    var reason = '';
    if (!approve) {
      final value = await showVoidReasonDialog(
        context,
        title: 'Reject ${request.receiptReference}',
        confirm: 'Reject',
      );
      if (value == null || !mounted) return;
      reason = value;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final decided = await widget.repository.decideVoid(
        requestId: request.id,
        approve: approve,
        reason: reason,
        approverId: widget.approver.userId,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = decided.isApproved
            ? 'Approved. Mirrored entry ${decided.reversalReference} posted.'
            : 'Rejected. The receipt is unchanged.';
      });
      _reload();
    } on FeeCollectException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.code == 'approver_is_requester'
            ? 'Another person must approve this request.'
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The decision was not saved. Try again.';
      });
    }
  }

  Future<void> _export(List<VoidRequestModel> items) async {
    final buffer = StringBuffer('receipt,amountMinor,state,reason,requestedBy,decidedBy,reversal\n');
    for (final item in items) {
      buffer.writeln([
        _csv(item.receiptReference),
        item.amountMinor,
        item.state,
        _csv(item.reason),
        _csv(item.requestedBy),
        _csv(item.decidedBy),
        _csv(item.reversalReference),
      ].join(','));
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    setState(() => _status = 'Void trail copied.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = CampusCoreSemantic.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Void requests'),
        actions: [
          IconButton(
            key: const Key('void-export'),
            tooltip: 'Export the full trail',
            onPressed: () async {
              final trail = await _future;
              if (mounted) await _export(trail.items);
            },
            icon: const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: FutureBuilder<VoidTrail>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(key: Key('void-loading')));
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('void-error-state'),
              title: 'The void trail did not load',
              description: 'This device could not read the void trail. Try again.',
              icon: Icons.error_outline,
              action: FilledButton(
                key: const Key('void-retry'),
                onPressed: _reload,
                child: const Text('Try again'),
              ),
            );
          }
          final trail = snapshot.data ?? const VoidTrail(items: <VoidRequestModel>[]);
          final items = trail.items;
          final policy = widget.policy ?? trail.policy;
          final report = buildVoidReport(items, now: widget.now, policy: policy);
          final pending = items.where((item) => item.isPending).toList();
          return ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x6),
            children: [
              Text(
                'Nothing is deleted. A void is a request with a reason, a second '
                'person\'s decision and a mirrored ledger entry.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                  child: Text(
                    _error!,
                    key: const Key('void-error'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: semantic.dangerFg),
                  ),
                ),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                  child: Text(
                    _status!,
                    key: const Key('void-status'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              Card(
                key: const Key('void-report'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Trail report', style: theme.textTheme.titleMedium),
                      const SizedBox(height: CampusCoreSpacing.x1),
                      Text(
                        '${report.total} requests · ${report.approved} approved · '
                        '${report.rejected} rejected · ${report.pending} pending · '
                        'voided ${formatMinor(report.voidedMinor)}',
                        key: const Key('void-report-summary'),
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (report.byUser.isNotEmpty) ...[
                        const SizedBox(height: CampusCoreSpacing.x3),
                        Text('Per user', style: theme.textTheme.titleSmall),
                        for (final row in report.byUser)
                          Padding(
                            key: Key('void-user-${row.userId}'),
                            padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                            child: Row(
                              children: [
                                Expanded(child: Text(row.userId)),
                                Text('${row.approvedCount}/${row.count} approved'),
                                if (row.flagged) ...[
                                  const SizedBox(width: CampusCoreSpacing.x2),
                                  Container(
                                    key: Key('void-flagged-${row.userId}'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: CampusCoreSpacing.x2,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: semantic.dangerBg,
                                      borderRadius: BorderRadius.circular(CampusCoreRadius.small),
                                    ),
                                    child: Text(
                                      'Flag: many voids',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: semantic.dangerFg,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                      if (report.byReason.isNotEmpty) ...[
                        const SizedBox(height: CampusCoreSpacing.x3),
                        Text('Reasons', style: theme.textTheme.titleSmall),
                        for (var i = 0; i < report.byReason.length; i++)
                          Padding(
                            key: Key('void-reason-$i'),
                            padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                            child: Row(
                              children: [
                                Expanded(child: Text(report.byReason[i].reason)),
                                Text('${report.byReason[i].count}'),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (pending.isNotEmpty) ...[
                const SizedBox(height: CampusCoreSpacing.x4),
                Text('Waiting for a decision', style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x2),
                for (final request in pending) _requestCard(context, theme, request, policy),
              ],
              const SizedBox(height: CampusCoreSpacing.x4),
              Text('Full trail', style: theme.textTheme.titleMedium),
              const SizedBox(height: CampusCoreSpacing.x2),
              if (items.isEmpty)
                Text('No void request yet.', key: const Key('void-empty'))
              else
                for (final request in items)
                  Card(
                    key: Key('void-trail-${request.id}'),
                    child: ListTile(
                      leading: Icon(
                        request.isApproved
                            ? Icons.undo
                            : request.isRejected
                                ? Icons.block_outlined
                                : Icons.schedule_outlined,
                      ),
                      title: Text('${request.receiptReference} · ${request.state}'),
                      subtitle: Text(
                        [
                          formatMinor(request.amountMinor, currency: request.currency),
                          request.reason,
                          'by ${request.requestedBy}',
                          if (request.decidedBy.isNotEmpty) 'decided by ${request.decidedBy}',
                          if (request.decisionReason.isNotEmpty) request.decisionReason,
                          if (request.reversalReference.isNotEmpty)
                            'reversal ${request.reversalReference}',
                        ].join(' · '),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _requestCard(
    BuildContext context,
    ThemeData theme,
    VoidRequestModel request,
    VoidPolicy policy,
  ) {
    final allowed = canApproveVoid(policy, request, widget.approver);
    return Card(
      key: Key('void-request-${request.id}'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${request.receiptReference} · ${formatMinor(request.amountMinor, currency: request.currency)}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(request.reason, style: theme.textTheme.bodyMedium),
            Text('Requested by ${request.requestedBy}', style: theme.textTheme.bodySmall),
            const SizedBox(height: CampusCoreSpacing.x2),
            if (allowed)
              Wrap(
                spacing: CampusCoreSpacing.x2,
                runSpacing: CampusCoreSpacing.x2,
                children: [
                  FilledButton(
                    key: Key('void-approve-${request.id}'),
                    onPressed: _busy ? null : () => _decide(request, true),
                    child: const Text('Approve and reverse'),
                  ),
                  OutlinedButton(
                    key: Key('void-reject-${request.id}'),
                    onPressed: _busy ? null : () => _decide(request, false),
                    child: const Text('Reject'),
                  ),
                ],
              )
            else
              Text(
                voidApprovalHint(policy, request, widget.approver) ??
                    'This request cannot be decided here.',
                key: Key('void-waiting-${request.id}'),
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}

String _csv(String value) {
  final text = value.replaceAll('"', '""');
  return '"$text"';
}
