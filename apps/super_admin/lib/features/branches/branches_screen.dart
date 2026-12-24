import 'dart:async';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'branch_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

/// Super Admin console: branches of one school and the tenant's pending requests.
/// Provisioning is platform-only; the tenant can only ask.
class BranchesScreen extends StatefulWidget {
  const BranchesScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canProvision = true,
    this.embedded = false,
  });

  final BranchRepository repository;
  final String tenantId;
  final bool canProvision;

  /// When embedded in a tenant detail screen, the tab provides the frame and app bar.
  final bool embedded;

  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchForm {
  const _BranchForm({
    required this.code,
    required this.name,
    required this.timezoneId,
  });

  final String code;
  final String name;
  final String timezoneId;
}

class _BranchesScreenState extends State<BranchesScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<Branch> _branches = const [];
  List<BranchRequest> _requests = const [];
  String? _errorMessage;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool showLoadingIndicator = true}) async {
    if (showLoadingIndicator && mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
      });
    }

    try {
      final branches = await widget.repository.listBranches(widget.tenantId);
      final requests = await widget.repository.listRequests(
        tenantId: widget.tenantId,
        state: BranchRequestState.pending,
      );
      if (!mounted) return;
      setState(() {
        _branches = branches;
        _requests = requests;
        _status = branches.isEmpty && requests.isEmpty
            ? _ScreenStatus.empty
            : _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on BranchAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      final raw = e.toString().toLowerCase();
      if (raw.contains('forbidden') || raw.contains('platform_required')) {
        setState(() {
          _status = _ScreenStatus.denied;
          _errorMessage = 'A platform operator role is required.';
        });
        return;
      }
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load branches. Please try again.';
      });
    }
  }

  Future<void> _provision() async {
    if (!widget.canProvision || _busy) return;

    final form = await _promptBranch();
    if (!mounted || form == null) return;

    setState(() => _busy = true);
    try {
      await widget.repository.provision(
        tenantId: widget.tenantId,
        code: form.code,
        name: form.name,
        timezoneId: form.timezoneId,
      );
      if (!mounted) return;
      _showSnack('Branch "${form.name}" provisioned.');
      await _load(showLoadingIndicator: _branches.isEmpty);
    } on BranchAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on BranchLimitException catch (e) {
      if (!mounted) return;
      _showSnack(e.message);
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not provision the branch.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retire(Branch branch) async {
    if (!widget.canProvision || _busy) return;
    final confirmed = await _confirm(
      title: 'Retire ${branch.name}?',
      message: 'The branch is archived, never deleted. Its history stays readable.',
      confirmLabel: 'Retire',
    );
    if (!mounted || confirmed != true) return;

    setState(() => _busy = true);
    try {
      await widget.repository.retire(
        tenantId: widget.tenantId,
        branchId: branch.id,
      );
      if (!mounted) return;
      _showSnack('Branch archived.');
      await _load(showLoadingIndicator: false);
    } on BranchAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not retire the branch.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(BranchRequest request, {required bool approve}) async {
    if (!widget.canProvision || _busy) return;

    final reason = await _promptReason(request, approve: approve);
    if (!mounted || reason == null) return;

    setState(() => _busy = true);
    try {
      await widget.repository.decide(
        requestId: request.id,
        approve: approve,
        reason: reason,
      );
      if (!mounted) return;
      _showSnack(approve ? 'Branch approved.' : 'Request rejected.');
      await _load(showLoadingIndicator: false);
    } on BranchLimitException catch (e) {
      if (!mounted) return;
      _showSnack(e.message);
    } on BranchAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack(approve ? 'Could not approve the request.' : 'Could not reject the request.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<_BranchForm?> _promptBranch() {
    var code = '';
    var name = '';
    var timezone = '';
    final formKey = GlobalKey<FormState>();

    return showDialog<_BranchForm>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New branch'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Branch code',
                  hintText: 'e.g. main-campus',
                ),
                onChanged: (v) => code = v,
                validator: (v) {
                  final t = (v ?? '').trim();
                  if (t.length < 2) return 'Use at least 2 characters';
                  if (!RegExp(r'^[a-z0-9_-]+$').hasMatch(t)) {
                    return 'Lower-case letters, digits, - and _ only';
                  }
                  return null;
                },
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              TextFormField(
                decoration: const InputDecoration(labelText: 'Branch name'),
                onChanged: (v) => name = v,
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Enter a branch name' : null,
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              TextFormField(
                decoration: const InputDecoration(
                  labelText: 'Timezone',
                  hintText: 'e.g. Asia/Karachi',
                ),
                onChanged: (v) => timezone = v,
                validator: (v) =>
                    (v ?? '').trim().length < 3 ? 'Enter a timezone' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(
                  ctx,
                  _BranchForm(
                    code: code.trim(),
                    name: name.trim(),
                    timezoneId: timezone.trim(),
                  ),
                );
              }
            },
            child: const Text('Provision'),
          ),
        ],
      ),
    );
  }

  Future<String?> _promptReason(
    BranchRequest request, {
    required bool approve,
  }) {
    var reason = approve ? 'Approved in the console' : '';
    final formKey = GlobalKey<FormState>();

    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approve ? 'Approve ${request.name}?' : 'Reject ${request.name}?'),
        content: Form(
          key: formKey,
          child: TextFormField(
            autofocus: true,
            initialValue: reason,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Reason',
              helperText: 'Recorded in the audit trail.',
            ),
            onChanged: (v) => reason = v,
            validator: (v) {
              final t = (v ?? '').trim();
              if (t.isEmpty) return 'A reason is required';
              if (t.length < 3) return 'Use at least 3 characters';
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, reason.trim());
              }
            },
            child: Text(approve ? 'Approve' : 'Reject'),
          ),
        ],
      ),
    );
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Branches'),
        actions: [
          if (widget.canProvision)
            IconButton(
              onPressed: _busy ? null : () => unawaited(_provision()),
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_business_outlined),
              tooltip: 'Provision branch',
            ),
          IconButton(
            onPressed: _busy ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    switch (_status) {
      case _ScreenStatus.loading:
        return const Center(child: CircularProgressIndicator());

      case _ScreenStatus.empty:
        return _StateView(
          icon: Icons.account_tree_outlined,
          title: 'No branches yet',
          message: widget.canProvision
              ? 'Provision the first branch, or wait for the school to request one.'
              : 'No branches are available for your account.',
          action: widget.canProvision
              ? FilledButton.icon(
                  onPressed: _busy ? null : () => unawaited(_provision()),
                  icon: const Icon(Icons.add_business_outlined),
                  label: const Text('Provision branch'),
                )
              : null,
        );

      case _ScreenStatus.error:
        return _StateView(
          icon: Icons.error_outline,
          title: 'Unable to load branches',
          message: _errorMessage ?? 'Something went wrong.',
          action: FilledButton.icon(
            onPressed: () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        );

      case _ScreenStatus.denied:
        return _StateView(
          icon: Icons.lock_outline,
          title: 'Access denied',
          message: _errorMessage ?? 'A platform operator role is required.',
          action: OutlinedButton.icon(
            onPressed: () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            label: const Text('Recheck access'),
          ),
        );

      case _ScreenStatus.ready:
        return RefreshIndicator(
          onRefresh: () => _load(showLoadingIndicator: false),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            children: [
              if (_requests.isNotEmpty) ...[
                _SectionTitle(
                  title: 'Requests awaiting decision',
                  count: _requests.length,
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                for (final request in _requests) ...[
                  _RequestCard(
                    request: request,
                    canDecide: widget.canProvision && !_busy,
                    onApprove: () => unawaited(_decide(request, approve: true)),
                    onReject: () => unawaited(_decide(request, approve: false)),
                  ),
                  const SizedBox(height: CampusCoreSpacing.x2),
                ],
                const SizedBox(height: CampusCoreSpacing.x4),
              ],
              _SectionTitle(title: 'Branches', count: _branches.length),
              const SizedBox(height: CampusCoreSpacing.x2),
              if (_branches.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: CampusCoreSpacing.x4,
                  ),
                  child: Text(
                    'No branches provisioned yet.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              for (final branch in _branches) ...[
                _BranchCard(
                  branch: branch,
                  formattedDate: _formatDate(branch.createdAt),
                  canRetire: widget.canProvision && !_busy && !branch.isArchived,
                  onRetire: () => unawaited(_retire(branch)),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
              ],
            ],
          ),
        );
    }
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: CampusCoreSpacing.x2),
        Text(
          '$count',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _BranchCard extends StatelessWidget {
  const _BranchCard({
    required this.branch,
    required this.formattedDate,
    required this.canRetire,
    required this.onRetire,
  });

  final Branch branch;
  final String formattedDate;
  final bool canRetire;
  final VoidCallback onRetire;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.secondaryContainer,
          foregroundColor: theme.colorScheme.onSecondaryContainer,
          child: const Icon(Icons.account_tree),
        ),
        title: Text(branch.name, style: theme.textTheme.titleMedium),
        subtitle: Text(
          '${branch.code} · ${branch.timezoneId} · $formattedDate',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Chip(
              label: Text(branch.status.name),
              visualDensity: VisualDensity.compact,
              side: BorderSide.none,
              backgroundColor: branch.isArchived
                  ? theme.colorScheme.surfaceContainerHighest
                  : theme.colorScheme.primaryContainer,
              labelStyle: theme.textTheme.labelSmall?.copyWith(
                color: branch.isArchived
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (canRetire)
              PopupMenuButton<String>(
                tooltip: 'Branch actions',
                onSelected: (value) {
                  if (value == 'retire') onRetire();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'retire', child: Text('Retire branch')),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.canDecide,
    required this.onApprove,
    required this.onReject,
  });

  final BranchRequest request;
  final bool canDecide;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(request.name, style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(
              '${request.timezoneId} · ${request.rationale}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (canDecide) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Row(
                children: [
                  FilledButton(
                    onPressed: onApprove,
                    child: const Text('Approve'),
                  ),
                  const SizedBox(width: CampusCoreSpacing.x2),
                  OutlinedButton(
                    onPressed: onReject,
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StateView extends StatelessWidget {
  const _StateView({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: CampusCoreSpacing.x4),
              Text(
                title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (action != null) ...[
                const SizedBox(height: CampusCoreSpacing.x4),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
