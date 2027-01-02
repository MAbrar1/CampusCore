import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'delegation_matrix_repository.dart';

enum _ScreenStatus { loading, ready, empty, offline, error, denied }

/// Super Admin console: lock or unlock rows in one school's Branch Manager
/// delegation matrix. Locking freezes a row so the school cannot change it.
class DelegationMatrixScreen extends StatefulWidget {
  const DelegationMatrixScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canManage = true,
    this.embedded = false,
  });

  final DelegationMatrixRepository repository;
  final String tenantId;
  final bool canManage;
  final bool embedded;

  @override
  State<DelegationMatrixScreen> createState() => _DelegationMatrixScreenState();
}

class _DelegationMatrixScreenState extends State<DelegationMatrixScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<DelegationArea> _rows = const <DelegationArea>[];
  String? _errorMessage;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
      });
    }
    try {
      final rows = await widget.repository.list(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _status = rows.isEmpty ? _ScreenStatus.empty : _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on DelegationAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on DelegationOfflineException {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.offline;
        _errorMessage = AppLocalizations.of(context).multiBranchErrorOffline;
      });
    } on DelegationRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = AppLocalizations.of(context).multiBranchErrorGeneric;
      });
    }
  }

  String _areaLabel(AppLocalizations l10n, String area) {
    return switch (area) {
      'branding' => l10n.multiBranchAreaBranding,
      'staff' => l10n.multiBranchAreaStaff,
      'fees' => l10n.multiBranchAreaFees,
      'admissions' => l10n.multiBranchAreaAdmissions,
      'academics' => l10n.multiBranchAreaAcademics,
      'attendance' => l10n.multiBranchAreaAttendance,
      'communication' => l10n.multiBranchAreaCommunication,
      'transport' => l10n.multiBranchAreaTransport,
      'hostel' => l10n.multiBranchAreaHostel,
      'policies' => l10n.multiBranchAreaPolicies,
      _ => area,
    };
  }

  Future<void> _toggle(DelegationArea row) async {
    if (!widget.canManage || _busy) return;
    final l10n = AppLocalizations.of(context);
    final reason = await _askReason(l10n, row);
    if (!mounted || reason == null) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.repository.setLock(
        tenantId: widget.tenantId,
        area: row.area,
        locked: !row.locked,
        reason: reason,
      );
      if (!mounted) return;
      setState(() {
        _rows = <DelegationArea>[
          for (final item in _rows) item.area == updated.area ? updated : item,
        ];
        _busy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            updated.locked ? l10n.multiBranchRowLocked : l10n.multiBranchRowUnlocked,
          ),
        ),
      );
    } on DelegationAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on DelegationOfflineException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _ScreenStatus.offline;
        _errorMessage = l10n.multiBranchErrorOffline;
      });
    } on DelegationRequestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.multiBranchErrorGeneric)),
      );
    }
  }

  Future<String?> _askReason(AppLocalizations l10n, DelegationArea row) {
    var value = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          row.locked ? l10n.multiBranchUnlockRow : l10n.multiBranchLockRow,
        ),
        content: TextField(
          key: const Key('delegation-lock-reason'),
          autofocus: true,
          onChanged: (text) => value = text,
          decoration: InputDecoration(
            labelText: l10n.multiBranchLockReason,
            helperText: l10n.multiBranchLockReasonRequired,
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const Key('delegation-lock-cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.multiBranchCancel),
          ),
          FilledButton(
            key: const Key('delegation-lock-confirm'),
            onPressed: () {
              final trimmed = value.trim();
              if (trimmed.isNotEmpty) Navigator.of(ctx).pop(trimmed);
            },
            child: Text(
              row.locked
                  ? l10n.multiBranchUnlockRow
                  : l10n.multiBranchLockRow,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final body = _body(context, l10n);
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.multiBranchDelegationTitle)),
      body: body,
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n) {
    return switch (_status) {
      _ScreenStatus.loading => const Center(
        child: CircularProgressIndicator(key: Key('delegation-loading')),
      ),
      _ScreenStatus.denied => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _errorMessage ?? l10n.multiBranchErrorPermission,
                key: const Key('delegation-denied'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('delegation-retry'),
                onPressed: _busy ? null : _load,
                child: Text(l10n.multiBranchRetry),
              ),
            ],
          ),
        ),
      ),
      _ScreenStatus.offline => _retry(
        l10n,
        key: 'delegation-offline',
        message: _errorMessage ?? l10n.multiBranchErrorOffline,
      ),
      _ScreenStatus.error => _retry(
        l10n,
        key: 'delegation-error',
        message: _errorMessage ?? l10n.multiBranchErrorGeneric,
      ),
      _ScreenStatus.empty => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          l10n.multiBranchDelegationEmpty,
          key: const Key('delegation-empty'),
        ),
      ),
      _ScreenStatus.ready => ListView(
        key: const Key('delegation-list'),
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text(l10n.multiBranchDelegationHelp),
          if (!widget.canManage) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              l10n.multiBranchReadOnly,
              key: const Key('delegation-read-only'),
            ),
          ],
          const SizedBox(height: 8),
          for (final row in _rows)
            Card(
              key: Key('delegation-row-${row.area}'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _areaLabel(l10n, row.area),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.multiBranchDelegationMode(
                        row.isDelegable
                            ? l10n.multiBranchDelegationDelegable
                            : l10n.multiBranchDelegationAdminOnly,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      row.locked
                          ? l10n.multiBranchDelegationLocked
                          : l10n.multiBranchDelegationUnlocked,
                      key: Key('delegation-state-${row.area}'),
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      key: Key('delegation-toggle-${row.area}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: widget.canManage && !_busy
                          ? () => _toggle(row)
                          : null,
                      child: Text(
                        row.locked
                            ? l10n.multiBranchUnlockRow
                            : l10n.multiBranchLockRow,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    };
  }

  Widget _retry(
    AppLocalizations l10n, {
    required String key,
    required String message,
  }) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(message, key: Key(key), textAlign: TextAlign.center),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('delegation-retry'),
            onPressed: _busy ? null : _load,
            child: Text(l10n.multiBranchRetry),
          ),
        ],
      ),
    );
  }
}
