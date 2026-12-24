import 'idstudio_models.dart';
import 'idstudio_preflight.dart';

/// Thrown when a template fails schema or preflight checks before save.
class IdStudioSaveException implements Exception {
  const IdStudioSaveException(this.errors);
  final List<String> errors;

  @override
  String toString() => 'Template was not saved: ${errors.join('; ')}';
}

/// Versioned template storage contract. Production can replace this with an API store.
abstract interface class IdStudioTemplateStore {
  Future<IdStudioTemplate> save(IdStudioTemplate draft);
  List<IdStudioTemplate> versions(String templateId);
}

/// Append-only in-memory template versions. A save with preflight errors is refused.
class MemoryIdStudioTemplateStore implements IdStudioTemplateStore {
  final Map<String, List<IdStudioTemplate>> _versions =
      <String, List<IdStudioTemplate>>{};

  @override
  Future<IdStudioTemplate> save(IdStudioTemplate draft) async {
    final result = preflightIdStudioTemplate(draft);
    if (!result.valid) {
      throw IdStudioSaveException(List<String>.unmodifiable(result.errors));
    }
    final existing = _versions.putIfAbsent(draft.templateId, () => <IdStudioTemplate>[]);
    final nextVersion = existing.isEmpty
        ? (draft.version < 1 ? 1 : draft.version)
        : existing.last.version + 1;
    final saved = draft.copyWith(version: nextVersion);
    existing.add(saved);
    return saved;
  }

  @override
  List<IdStudioTemplate> versions(String templateId) =>
      List<IdStudioTemplate>.unmodifiable(_versions[templateId] ?? const <IdStudioTemplate>[]);
}

/// Small undo/redo history for template edits.
class IdStudioHistory {
  IdStudioHistory(IdStudioTemplate initial)
      : _states = <IdStudioTemplate>[initial],
        _index = 0;

  final List<IdStudioTemplate> _states;
  int _index;

  IdStudioTemplate get current => _states[_index];
  List<IdStudioTemplate> get states => List<IdStudioTemplate>.unmodifiable(_states);
  int get index => _index;
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _states.length - 1;

  void push(IdStudioTemplate next) {
    if (next == current) return;
    if (_index < _states.length - 1) {
      _states.removeRange(_index + 1, _states.length);
    }
    _states.add(next);
    if (_states.length > 60) {
      _states.removeAt(0);
    }
    _index = _states.length - 1;
  }

  /// Updates the current snapshot without adding an undo step (used while dragging).
  void replaceCurrent(IdStudioTemplate next) {
    _states[_index] = next;
  }

  void undo() {
    if (canUndo) _index--;
  }

  void redo() {
    if (canRedo) _index++;
  }

  /// Keeps undo history while moving every snapshot to the saved version number.
  void reversion(int version) {
    for (var i = 0; i < _states.length; i++) {
      _states[i] = _states[i].copyWith(version: version);
    }
  }
}
