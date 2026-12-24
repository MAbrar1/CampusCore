import 'dart:async';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'invite_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

/// Super Admin console: invite and manage the Tenant Admin of one school.
/// Creation is invitation-only; there is no self sign-up and no platform role here.
class InvitesScreen extends StatefulWidget {
  const InvitesScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canInvite = true,
    this.now,
    this.embedded = false,
  });

  final InviteRepository repository;
  final String tenantId;
  final bool canInvite;

  /// When embedded in a tenant detail screen, the tab provides the frame and app bar.
  final bool embedded;

  /// Fixed clock for tests; production uses the current time.
  final DateTime? now;

  @override
  State<InvitesScreen> createState() => _InvitesScreenState();
}

class _InvitesScreenState extends State<InvitesScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<Invite> _items = const [];
  String? _errorMessage;
  bool _isInviting = false;
  String? _busyInviteId;

  DateTime get _now => (widget.now ?? DateTime.now()).toUtc();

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
      final items = await widget.repository.list(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _items = items;
        _status = items.isEmpty ? _ScreenStatus.empty : _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on InviteAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      final raw = e.toString().toLowerCase();
      if (raw.contains('forbidden') || raw.contains('access denied')) {
        setState(() {
          _status = _ScreenStatus.denied;
          _errorMessage = 'Super Admin role required.';
        });
        return;
      }
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load invitations. Please try again.';
      });
    }
  }

  Future<void> _invite() async {
    if (!widget.canInvite || _isInviting) return;

    final email = await _promptEmail();
    if (!mounted || email == null) return;

    setState(() => _isInviting = true);
    try {
      await widget.repository.create(tenantId: widget.tenantId, email: email);
      if (!mounted) return;
      _showSnack('Invitation sent to $email.');
      await _load(showLoadingIndicator: _items.isEmpty);
    } on InviteAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not send the invitation.');
    } finally {
      if (mounted) setState(() => _isInviting = false);
    }
  }

  Future<void> _resend(Invite invite) async {
    if (_busyInviteId != null) return;
    setState(() => _busyInviteId = invite.id);
    try {
      await widget.repository.resend(
        tenantId: widget.tenantId,
        inviteId: invite.id,
      );
      if (!mounted) return;
      _showSnack('A new invitation replaced the previous link.');
      await _load(showLoadingIndicator: false);
    } on InviteAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not resend the invitation.');
    } finally {
      if (mounted) setState(() => _busyInviteId = null);
    }
  }

  Future<void> _revoke(Invite invite) async {
    if (_busyInviteId != null) return;
    final confirmed = await _confirmRevoke(invite.email);
    if (!mounted || confirmed != true) return;

    setState(() => _busyInviteId = invite.id);
    try {
      await widget.repository.revoke(
        tenantId: widget.tenantId,
        inviteId: invite.id,
      );
      if (!mounted) return;
      _showSnack('Invitation revoked.');
      await _load(showLoadingIndicator: false);
    } on InviteAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not revoke the invitation.');
    } finally {
      if (mounted) setState(() => _busyInviteId = null);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<String?> _promptEmail() {
    // No TextEditingController: the dialog route outlives this call, and a disposed
    // controller would be rebuilt by the closing route.
    var email = '';
    final formKey = GlobalKey<FormState>();

    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Invite Tenant Admin'),
        content: Form(
          key: formKey,
          child: TextFormField(
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            onChanged: (value) => email = value,
            decoration: const InputDecoration(
              labelText: 'Email address',
              hintText: 'admin@school.example',
              helperText: 'Single-use link. It expires automatically.',
            ),
            validator: (value) {
              final trimmed = value?.trim() ?? '';
              if (trimmed.isEmpty) return 'Enter an email address';
              final at = trimmed.indexOf('@');
              if (at <= 0 || at != trimmed.lastIndexOf('@')) {
                return 'Enter a valid email address';
              }
              if (!trimmed.substring(at + 1).contains('.')) {
                return 'Enter a valid email address';
              }
              return null;
            },
            onFieldSubmitted: (_) {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, email.trim());
              }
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
                Navigator.pop(ctx, email.trim());
              }
            },
            child: const Text('Send invite'),
          ),
        ],
      ),
    );
  }

  Future<bool?> _confirmRevoke(String email) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke invitation?'),
        content: Text(
          'The link sent to $email will stop working immediately. '
          'You can invite the address again afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep invite'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
  }

  String _expiryLabel(Invite invite) {
    switch (invite.status) {
      case InviteStatus.accepted:
        return 'Accepted';
      case InviteStatus.revoked:
        return 'Revoked';
      case InviteStatus.expired:
        return 'Expired';
      case InviteStatus.pending:
        final remaining = invite.expiresAt.difference(_now);
        if (remaining.isNegative) return 'Expired';
        if (remaining.inHours >= 1) return 'Expires in ${remaining.inHours} h';
        return 'Expires in ${remaining.inMinutes} min';
    }
  }

  String _displayRole(String roleCode) {
    if (roleCode == 'tenant_admin') return 'Tenant Admin';
    return roleCode.replaceAll('_', ' ');
  }

  String _statusLabel(Invite invite) {
    switch (invite.status) {
      case InviteStatus.pending:
        return 'Pending';
      case InviteStatus.accepted:
        return 'Accepted';
      case InviteStatus.revoked:
        return 'Revoked';
      case InviteStatus.expired:
        return 'Expired';
    }
  }

  @override
  Widget build(BuildContext context) {
    final canTriggerInvite = widget.canInvite && !_isInviting;
    if (widget.embedded) return _buildBody();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tenant Admins'),
        actions: [
          if (widget.canInvite)
            IconButton(
              onPressed: canTriggerInvite ? () => unawaited(_invite()) : null,
              icon: _isInviting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.person_add_alt_1),
              tooltip: 'Invite Tenant Admin',
            ),
          IconButton(
            onPressed: _isInviting ? null : () => unawaited(_load()),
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
          icon: Icons.person_add_alt_1_outlined,
          title: 'No Tenant Admins yet',
          message: widget.canInvite
              ? 'Invite the first Tenant Admin for this school. Only they can sign in.'
              : 'No invitations are available for your account.',
          action: widget.canInvite
              ? FilledButton.icon(
                  onPressed: _isInviting ? null : () => unawaited(_invite()),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Invite Tenant Admin'),
                )
              : null,
        );

      case _ScreenStatus.error:
        return _StateView(
          icon: Icons.error_outline,
          title: 'Unable to load invitations',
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
          message: _errorMessage ?? 'Super Admin role required.',
          action: OutlinedButton.icon(
            onPressed: () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            label: const Text('Recheck access'),
          ),
        );

      case _ScreenStatus.ready:
        return RefreshIndicator(
          onRefresh: () => _load(showLoadingIndicator: false),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            itemCount: _items.length,
            separatorBuilder: (_, __) =>
                const SizedBox(height: CampusCoreSpacing.x2),
            itemBuilder: (ctx, i) {
              final invite = _items[i];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(ctx).colorScheme.secondaryContainer,
                    foregroundColor:
                        Theme.of(ctx).colorScheme.onSecondaryContainer,
                    child: const Icon(Icons.badge_outlined),
                  ),
                  title: Text(
                    invite.email,
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    '${_displayRole(invite.roleCode)} · ${_expiryLabel(invite)}',
                  ),
                  trailing: _trailingFor(invite),
                ),
              );
            },
          ),
        );
    }
  }

  Widget _trailingFor(Invite invite) {
    if (_busyInviteId == invite.id) {
      return const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    if (widget.canInvite && invite.isOpen(_now)) {
      return PopupMenuButton<String>(
        tooltip: 'Invitation actions',
        onSelected: (value) {
          if (value == 'resend') unawaited(_resend(invite));
          if (value == 'revoke') unawaited(_revoke(invite));
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'resend', child: Text('Resend invitation')),
          PopupMenuItem(value: 'revoke', child: Text('Revoke invitation')),
        ],
      );
    }

    return _StatusChip(label: _statusLabel(invite), status: invite.status);
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.status});

  final String label;
  final InviteStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      InviteStatus.accepted => (scheme.primaryContainer, scheme.onPrimaryContainer),
      InviteStatus.pending => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      InviteStatus.expired => (scheme.errorContainer, scheme.onErrorContainer),
      InviteStatus.revoked => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };

    return Chip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      side: BorderSide.none,
      backgroundColor: background,
      labelStyle: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: foreground,
            fontWeight: FontWeight.w600,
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
