import 'dart:async';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'tenant_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

/// Super Admin console: the tenant directory. A tenant is created here, never by a
/// school, and every id below comes from the server.
class TenantsScreen extends StatefulWidget {
  const TenantsScreen({
    super.key,
    required this.repository,
    required this.detailBuilder,
    this.canCreate = true,
  });

  final TenantRepository repository;
  final Widget Function(Tenant tenant) detailBuilder;
  final bool canCreate;

  @override
  State<TenantsScreen> createState() => _TenantsScreenState();
}

class _TenantsScreenState extends State<TenantsScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<Tenant> _tenants = const [];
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
      final rows = await widget.repository.list();
      if (!mounted) return;
      setState(() {
        _tenants = rows;
        _status = rows.isEmpty ? _ScreenStatus.empty : _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on TenantAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load the tenant directory. Please try again.';
      });
    }
  }

  Future<void> _create() async {
    if (!widget.canCreate || _busy) return;
    final controller = TextEditingController();
    var showError = false;

    final code = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create tenant'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 64,
            decoration: InputDecoration(
              labelText: 'Tenant code',
              helperText: 'Lowercase identifier used in support and billing.',
              errorText: showError ? 'A code of at least 2 characters is required.' : null,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.trim();
                if (value.length < 2) {
                  setDialogState(() => showError = true);
                  return;
                }
                Navigator.of(context).pop(value);
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || code == null) return;

    setState(() => _busy = true);
    try {
      final created = await widget.repository.create(code);
      if (!mounted) return;
      _showSnack('Tenant "${created.code}" created.');
      await _load(showLoadingIndicator: false);
    } on TenantAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not create the tenant.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _open(Tenant tenant) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => widget.detailBuilder(tenant)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tenants'),
        actions: [
          if (widget.canCreate)
            IconButton(
              onPressed: _busy ? null : () => unawaited(_create()),
              icon: const Icon(Icons.add_business_outlined),
              tooltip: 'Create tenant',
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
          icon: Icons.domain_add_outlined,
          title: 'No tenants yet',
          message: 'Create the first school, then invite its Tenant Admin.',
          action: widget.canCreate
              ? FilledButton.icon(
                  onPressed: _busy ? null : () => unawaited(_create()),
                  icon: const Icon(Icons.add_business_outlined),
                  label: const Text('Create tenant'),
                )
              : null,
        );

      case _ScreenStatus.error:
        return _StateView(
          icon: Icons.error_outline,
          title: 'Unable to load tenants',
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
          message: _errorMessage ?? 'Tenant permission is required.',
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
            itemCount: _tenants.length,
            separatorBuilder: (_, __) => const SizedBox(height: CampusCoreSpacing.x2),
            itemBuilder: (context, index) {
              final tenant = _tenants[index];
              final theme = Theme.of(context);
              return Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: const Icon(Icons.school_outlined),
                  ),
                  title: Text(tenant.code, style: theme.textTheme.titleMedium),
                  subtitle: Text('${tenant.status.name} · ${tenant.id}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(tenant),
                ),
              );
            },
          ),
        );
    }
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: CampusCoreSpacing.x4),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
