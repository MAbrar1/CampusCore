import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../academics/academics_models.dart';
import 'parent_models.dart';
import 'parent_repository.dart';

/// Parent-facing diary for one linked child. Read receipts are per child and
/// come from the server; this view never invents a read state.
class ParentDiaryView extends StatefulWidget {
  const ParentDiaryView({
    super.key,
    required this.repository,
    required this.session,
    required this.child,
    required this.language,
  });

  final ParentRepository repository;
  final ParentSession session;
  final ParentChild child;
  final String language;

  @override
  State<ParentDiaryView> createState() => _ParentDiaryViewState();
}

class _ParentDiaryViewState extends State<ParentDiaryView> {
  bool _loading = true;
  String? _error;
  String? _notice;
  List<ParentDiaryEntry> _items = const <ParentDiaryEntry>[];
  List<HomeworkLoadWarning> _warnings = const <HomeworkLoadWarning>[];
  final Set<String> _marking = <String>{};

  bool get _urdu => widget.language == 'ur';
  String _t(String en, String ur) => _urdu ? ur : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ParentDiaryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child.id != widget.child.id || oldWidget.session.guardianId != widget.session.guardianId) {
      _items = const <ParentDiaryEntry>[];
      _warnings = const <HomeworkLoadWarning>[];
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.repository.loadDiary(session: widget.session, childId: widget.child.id);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _items = page.items;
        _warnings = page.loadWarnings;
      });
    } on ParentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t('The diary did not load. Try again.', 'ڈائری لوڈ نہیں ہوئی۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _markRead(ParentDiaryEntry entry) async {
    if (entry.read || _marking.contains(entry.id)) return;
    setState(() {
      _marking.add(entry.id);
      _notice = null;
    });
    try {
      final updated = await widget.repository.markDiaryRead(
        session: widget.session,
        childId: widget.child.id,
        entryId: entry.id,
        operationId: 'parent-read-${entry.id}-${DateTime.now().microsecondsSinceEpoch}',
      );
      if (!mounted) return;
      setState(() {
        _marking.remove(entry.id);
        _items = [
          for (final item in _items)
            if (item.id == entry.id) updated else item,
        ];
        _notice = _t('Marked as read.', 'پڑھی ہوئی نشان زد ہو گئی۔');
      });
    } on ParentRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _marking.remove(entry.id);
        _notice = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _marking.remove(entry.id);
        _notice = _t('The read receipt was not saved.', 'پڑھنے کی تصدیق محفوظ نہیں ہوئی۔');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(CampusCoreSpacing.x6),
        child: Center(child: CircularProgressIndicator(key: Key('parent-diary-loading'))),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_error!, key: const Key('parent-diary-error'), style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: CampusCoreSpacing.x2),
            OutlinedButton(key: const Key('parent-diary-retry'), onPressed: _load, child: Text(_t('Retry', 'دوبارہ کوشش')),
            ),
          ],
        ),
      );
    }
    return Column(
      key: const Key('parent-diary-view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_t('Diary', 'ڈائری')} · ${widget.child.displayName}',
          style: theme.textTheme.titleMedium,
        ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
            child: Text(_notice!, key: const Key('parent-diary-notice')),
          ),
        if (_warnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
            child: Text(
              _t('Homework load is higher than usual.', 'ہوم ورک کا بوجھ معمول سے زیادہ ہے۔'),
              key: const Key('parent-diary-load-warning'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CampusCoreSpacing.x4),
            child: Text(_t('No diary entries for this child yet.', 'اس بچے کے لیے ابھی کوئی ڈائری اندراج نہیں۔'), key: const Key('parent-diary-empty')),
          )
        else
          for (final entry in _items)
            Card(
              key: Key('parent-diary-item-${entry.id}'),
              margin: const EdgeInsets.only(top: CampusCoreSpacing.x2),
              child: Padding(
                padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.title, style: theme.textTheme.titleSmall),
                    Text('${entry.subject} · ${entry.classLabel}${entry.dueDate.isEmpty ? '' : ' · ${_t('Due', 'تاریخ')}: ${entry.dueDate}'}'),
                    if (entry.body.isNotEmpty) ...[
                      const SizedBox(height: CampusCoreSpacing.x1),
                      Text(entry.body),
                    ],
                    if (entry.attachments.isNotEmpty)
                      Text(_t('Attachments: ${entry.attachments.length}', 'منسلکات: ${entry.attachments.length}')),
                    if (entry.voiceNoteRef.isNotEmpty)
                      Text(_t('Voice note attached', 'صوتی پیغام منسلک ہے')),
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.read
                                ? _t('Read', 'پڑھ لیا')
                                : _t('Not read yet', 'ابھی نہیں پڑھا'),
                            key: Key('parent-diary-read-state-${entry.id}'),
                          ),
                        ),
                        if (!entry.read)
                          OutlinedButton(
                            key: Key('parent-diary-read-${entry.id}'),
                            onPressed: _marking.contains(entry.id) ? null : () => _markRead(entry),
                            child: Text(_t('Mark as read', 'پڑھا ہوا نشان زد کریں')),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
