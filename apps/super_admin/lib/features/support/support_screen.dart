import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'support_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

class SupportAccessScreen extends StatefulWidget {
  const SupportAccessScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.embedded = false,
  });

  final SupportRepository repository;
  final String tenantId;
  final bool embedded;

  @override
  State<SupportAccessScreen> createState() => _SupportAccessScreenState();
}

class _SupportAccessScreenState extends State<SupportAccessScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<SupportSession> _sessions = const [];
  List<SupportTransparencyEvent> _events = const [];
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
      });
    }
    try {
      final results = await Future.wait([
        widget.repository.list(widget.tenantId),
        widget.repository.transparency(widget.tenantId),
      ]);
      if (!mounted) return;
      setState(() {
        _sessions = results[0] as List<SupportSession>;
        _events = results[1] as List<SupportTransparencyEvent>;
        _status = (_sessions.isEmpty && _events.isEmpty)
            ? _ScreenStatus.empty
            : _ScreenStatus.ready;
      });
    } on SupportAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load support access.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(appBar: AppBar(title: const Text('Support access')), body: _buildBody());
  }

  Widget _buildBody() {
    switch (_status) {
      case _ScreenStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case _ScreenStatus.empty:
        return const Center(child: Text('No support access recorded for this tenant.'));
      case _ScreenStatus.error:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_errorMessage ?? 'Something went wrong.'),
              const SizedBox(height: 8),
              FilledButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        );
      case _ScreenStatus.denied:
        return Center(child: Text(_errorMessage ?? 'Access denied.'));
      case _ScreenStatus.ready:
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Sessions', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._sessions.map(
              (s) => Card(
                child: ListTile(
                  title: Text(s.operatorSubject),
                  subtitle: Text(
                    '${s.scope.join(', ')} · ${s.isActive(DateTime.now().toUtc()) ? 'active' : 'inactive'}',
                  ),
                  trailing: Text(s.reason),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Transparency log', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._events.map(
              (e) => ListTile(
                dense: true,
                leading: Text('#${e.seq}'),
                title: Text(e.action),
                subtitle: Text('${e.actor} · ${e.at.toIso8601String()}'),
              ),
            ),
          ],
        );
    }
  }
}