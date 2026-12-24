import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'release_repository.dart';

enum _ScreenStatus { loading, ready, empty, error, denied }

class ReleasesScreen extends StatefulWidget {
  const ReleasesScreen({
    super.key,
    required this.repository,
    this.component = ReleaseComponent.desktop,
    this.channel = ReleaseChannel.stable,
    this.embedded = false,
  });

  final ReleaseRepository repository;
  final ReleaseComponent component;
  final ReleaseChannel channel;
  final bool embedded;

  @override
  State<ReleasesScreen> createState() => _ReleasesScreenState();
}

class _ReleasesScreenState extends State<ReleasesScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  List<Release> _items = const [];
  String? _errorMessage;
  String? _busyId;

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
      final items = await widget.repository.list(
        component: widget.component,
        channel: widget.channel,
      );
      if (!mounted) return;
      setState(() {
        _items = items;
        _status = items.isEmpty ? _ScreenStatus.empty : _ScreenStatus.ready;
      });
    } on ReleaseAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load releases.';
      });
    }
  }

  Future<void> _kill(Release release) async {
    if (_busyId != null) return;
    setState(() => _busyId = release.id);
    try {
      await widget.repository.kill(releaseId: release.id);
      if (!mounted) return;
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not halt the release.')),
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(
      appBar: AppBar(title: const Text('Releases')),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    switch (_status) {
      case _ScreenStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case _ScreenStatus.empty:
        return const Center(child: Text('No releases published yet.'));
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
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: _items.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (ctx, i) {
            final r = _items[i];
            final busy = _busyId == r.id;
            return Card(
              child: ListTile(
                title: Text('${r.version} · ${r.channel.name}'),
                subtitle: Text(r.killed ? 'HALTED' : 'rolling out'),
                trailing: r.killed
                    ? null
                    : (busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : IconButton(
                            icon: const Icon(Icons.stop_circle_outlined),
                            tooltip: 'Halt',
                            onPressed: () => unawaited(_kill(r)),
                          )),
              ),
            );
          },
        );
    }
  }
}