import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'device_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canManage = true,
    this.embedded = false,
  });

  final DeviceRepository repository;
  final String tenantId;
  final bool canManage;
  final bool embedded;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<Device> _items = const [];
  String? _errorMessage;
  bool _isEnrolling = false;
  String? _busyDeviceId;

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
    } on DeviceAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load devices. Please try again.';
      });
    }
  }

  Future<void> _enrol() async {
    if (!widget.canManage || _isEnrolling) return;
    final input = await _promptEnrol();
    if (!mounted || input == null) return;

    setState(() => _isEnrolling = true);
    try {
      await widget.repository.enrol(
        tenantId: widget.tenantId,
        kind: input.kind,
        branchId: input.branchId,
        publicKeyBase64: input.publicKey,
      );
      if (!mounted) return;
      await _load(showLoadingIndicator: _items.isEmpty);
    } on DeviceAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not enrol the device.')),
      );
    } finally {
      if (mounted) setState(() => _isEnrolling = false);
    }
  }

  Future<void> _revoke(Device device) async {
    if (_busyDeviceId != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke device?'),
        content: const Text(
          'The device will lose its offline lease immediately. '
          'It can be re-enrolled with a new key afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep device'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _busyDeviceId = device.id);
    try {
      await widget.repository.revoke(tenantId: widget.tenantId, deviceId: device.id);
      if (!mounted) return;
      await _load(showLoadingIndicator: false);
    } on DeviceAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not revoke the device.')),
      );
    } finally {
      if (mounted) setState(() => _busyDeviceId = null);
    }
  }

  Future<_EnrolInput?> _promptEnrol() {
    DeviceKind kind = DeviceKind.windowsDesktop;
    var branchId = '';
    var publicKey = '';
    final formKey = GlobalKey<FormState>();

    return showDialog<_EnrolInput>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Enrol device'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<DeviceKind>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Device kind'),
                  items: DeviceKind.values
                      .map(
                        (k) => DropdownMenuItem(
                          value: k,
                          child: Text(k.name),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setLocal(() => kind = value);
                  },
                ),
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'Branch id',
                    helperText: 'Required for school devices.',
                  ),
                  onChanged: (value) => branchId = value.trim(),
                ),
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'Public key (base64)',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Enter a public key';
                    }
                    return null;
                  },
                  onChanged: (value) => publicKey = value.trim(),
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
                    _EnrolInput(
                      kind: kind,
                      branchId: branchId,
                      publicKey: publicKey,
                    ),
                  );
                }
              },
              child: const Text('Enrol'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Devices'),
        actions: [
          if (widget.canManage)
            IconButton(
              onPressed: _isEnrolling ? null : () => unawaited(_enrol()),
              icon: _isEnrolling
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add),
              tooltip: 'Enrol device',
            ),
          IconButton(
            onPressed: _isEnrolling ? null : () => unawaited(_load()),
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
          icon: Icons.devices_other_outlined,
          title: 'No devices enrolled',
          message: widget.canManage
              ? 'Enrol the first device for this school.'
              : 'No devices are available for your account.',
          action: widget.canManage
              ? FilledButton.icon(
                  onPressed: _isEnrolling ? null : () => unawaited(_enrol()),
                  icon: const Icon(Icons.add),
                  label: const Text('Enrol device'),
                )
              : null,
        );
      case _ScreenStatus.error:
        return _StateView(
          icon: Icons.error_outline,
          title: 'Unable to load devices',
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
            padding: const EdgeInsets.all(16),
            itemCount: _items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final device = _items[i];
              final busy = _busyDeviceId == device.id;
              return Card(
                child: ListTile(
                  leading: Icon(
                    device.isRevoked ? Icons.block : Icons.devices,
                  ),
                  title: Text(device.id),
                  subtitle: Text(
                    '${device.kind.name} · ${device.status.name}'
                    '${device.lastSeenAt == null ? '' : ' · seen ${device.lastSeenAt}'}',
                  ),
                  trailing: widget.canManage && !device.isRevoked
                      ? (busy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : IconButton(
                              icon: const Icon(Icons.block),
                              tooltip: 'Revoke device',
                              onPressed: () => unawaited(_revoke(device)),
                            ))
                      : null,
                ),
              );
            },
          ),
        );
    }
  }
}

class _EnrolInput {
  const _EnrolInput({
    required this.kind,
    required this.branchId,
    required this.publicKey,
  });

  final DeviceKind kind;
  final String branchId;
  final String publicKey;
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
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (action != null) ...[
                const SizedBox(height: 16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}