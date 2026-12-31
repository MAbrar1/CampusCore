import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'secure_token_storage.dart';

/// Alert categories a person can choose in the notification preference centre.
///
/// [schoolCritical] is always on and always marked as school-critical. It is
/// delivered even during quiet hours. Private finance never appears here.
enum NotificationCategory {
  schoolCritical('school_critical', 'School-critical alerts', true),
  attendance('attendance', 'Attendance', false),
  fees('fees', 'Fees and payments', false),
  approvals('approvals', 'Approvals and requests', false),
  announcements('announcements', 'Announcements', false),
  messages('messages', 'Messages and remarks', false);

  const NotificationCategory(this.wire, this.label, this.isSchoolCritical);

  final String wire;
  final String label;
  final bool isSchoolCritical;

  static NotificationCategory? fromWire(String raw) {
    for (final category in NotificationCategory.values) {
      if (category.wire == raw.trim()) return category;
    }
    return null;
  }
}

/// Per-person notification choices with quiet hours (AP-10).
@immutable
class NotificationPreferences {
  const NotificationPreferences({
    Map<NotificationCategory, bool>? enabled,
    this.quietHoursEnabled = false,
    this.quietStartMinutes = 22 * 60,
    this.quietEndMinutes = 6 * 60,
  }) : _enabled = enabled ?? const <NotificationCategory, bool>{};

  final Map<NotificationCategory, bool> _enabled;
  final bool quietHoursEnabled;
  final int quietStartMinutes;
  final int quietEndMinutes;

  static const NotificationPreferences defaults = NotificationPreferences();

  bool isEnabled(NotificationCategory category) {
    if (category.isSchoolCritical) return true;
    return _enabled[category] ?? true;
  }

  Map<NotificationCategory, bool> get enabled {
    return <NotificationCategory, bool>{
      for (final category in NotificationCategory.values)
        category: isEnabled(category),
    };
  }

  /// True when [at] falls inside the local quiet window. A window that crosses
  /// midnight (22:00 to 06:00) is supported. Equal start and end means no window.
  bool isQuietAt(DateTime at) {
    if (!quietHoursEnabled) return false;
    final start = quietStartMinutes.clamp(0, 1439);
    final end = quietEndMinutes.clamp(0, 1439);
    if (start == end) return false;
    final minute = at.hour * 60 + at.minute;
    if (start < end) return minute >= start && minute < end;
    return minute >= start || minute < end;
  }

  /// Decides whether an alert category is delivered at [at].
  ///
  /// School-critical alerts ignore both the switch and quiet hours.
  bool allows(NotificationCategory category, DateTime at) {
    if (category.isSchoolCritical) return true;
    if (!isEnabled(category)) return false;
    return !isQuietAt(at);
  }

  NotificationPreferences withCategory(
    NotificationCategory category,
    bool on,
  ) {
    final next = Map<NotificationCategory, bool>.from(enabled);
    next[category] = category.isSchoolCritical ? true : on;
    return NotificationPreferences(
      enabled: next,
      quietHoursEnabled: quietHoursEnabled,
      quietStartMinutes: quietStartMinutes,
      quietEndMinutes: quietEndMinutes,
    );
  }

  NotificationPreferences copyWith({
    bool? quietHoursEnabled,
    int? quietStartMinutes,
    int? quietEndMinutes,
  }) {
    return NotificationPreferences(
      enabled: enabled,
      quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
      quietStartMinutes: quietStartMinutes ?? this.quietStartMinutes,
      quietEndMinutes: quietEndMinutes ?? this.quietEndMinutes,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'enabled': <String, bool>{
          for (final category in NotificationCategory.values)
            category.wire: isEnabled(category),
        },
        'quietHoursEnabled': quietHoursEnabled,
        'quietStartMinutes': quietStartMinutes,
        'quietEndMinutes': quietEndMinutes,
      };

  static NotificationPreferences fromJson(Map<String, Object?> raw) {
    final values = <NotificationCategory, bool>{};
    final rawEnabled = raw['enabled'];
    if (rawEnabled is Map) {
      for (final entry in rawEnabled.entries) {
        final category = NotificationCategory.fromWire('${entry.key}');
        if (category != null) values[category] = entry.value == true;
      }
    }
    return NotificationPreferences(
      enabled: values,
      quietHoursEnabled: raw['quietHoursEnabled'] == true,
      quietStartMinutes:
          ((raw['quietStartMinutes'] as num?)?.toInt() ?? 22 * 60).clamp(0, 1439),
      quietEndMinutes:
          ((raw['quietEndMinutes'] as num?)?.toInt() ?? 6 * 60).clamp(0, 1439),
    );
  }
}

/// Formats minutes after midnight as `HH:mm`.
String formatQuietTime(int minutes) {
  final safe = minutes.clamp(0, 1439);
  final h = (safe ~/ 60).toString().padLeft(2, '0');
  final m = (safe % 60).toString().padLeft(2, '0');
  return '$h:$m';
}

/// Parses `HH:mm` into minutes after midnight. Returns null when invalid.
int? parseQuietTime(String raw) {
  final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(raw.trim());
  if (match == null) return null;
  return int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!);
}

/// Persists notification choices on the device. The OS secure store is used so
/// no preference file leaks on shared branch PCs.
class NotificationPreferenceController extends ChangeNotifier {
  NotificationPreferenceController({SecureKeyValueStore? store})
      : _store = store ?? FlutterSecureKeyValueStore();

  final SecureKeyValueStore _store;
  static const String storageKey = 'campuscore.notification_preferences.v1';

  NotificationPreferences _preferences = NotificationPreferences.defaults;
  bool _loaded = false;
  String? _error;

  NotificationPreferences get preferences => _preferences;
  bool get loaded => _loaded;
  String? get error => _error;

  Future<void> load() async {
    try {
      final raw = await _store.read(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _preferences = NotificationPreferences.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      }
      _error = null;
    } catch (_) {
      _preferences = NotificationPreferences.defaults;
      _error = 'Notification preferences could not be read. Defaults are shown.';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save() async {
    try {
      await _store.write(storageKey, jsonEncode(_preferences.toJson()));
      _error = null;
    } catch (_) {
      _error = 'Notification preferences could not be saved on this device.';
    }
    notifyListeners();
  }

  Future<void> setCategory(NotificationCategory category, bool on) async {
    _preferences = _preferences.withCategory(category, on);
    notifyListeners();
    await save();
  }

  Future<void> setQuietHoursEnabled(bool enabled) async {
    _preferences = _preferences.copyWith(quietHoursEnabled: enabled);
    notifyListeners();
    await save();
  }

  Future<void> setQuietHours({
    required int startMinutes,
    required int endMinutes,
  }) async {
    final start = startMinutes.clamp(0, 1439);
    final end = endMinutes.clamp(0, 1439);
    if (start == end) {
      _error = 'Quiet hours must start and end at different times.';
      notifyListeners();
      return;
    }
    _preferences = _preferences.copyWith(
      quietStartMinutes: start,
      quietEndMinutes: end,
    );
    _error = null;
    notifyListeners();
    await save();
  }

  Future<void> resetDefaults() async {
    _preferences = NotificationPreferences.defaults;
    _error = null;
    notifyListeners();
    await save();
  }
}
