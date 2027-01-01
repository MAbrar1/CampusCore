import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart'
    show ShortcutActivator, SingleActivator;

const List<LogicalKeyboardKey> _letters = <LogicalKeyboardKey>[
  LogicalKeyboardKey.keyA,
  LogicalKeyboardKey.keyB,
  LogicalKeyboardKey.keyC,
  LogicalKeyboardKey.keyD,
  LogicalKeyboardKey.keyE,
  LogicalKeyboardKey.keyF,
  LogicalKeyboardKey.keyG,
  LogicalKeyboardKey.keyH,
  LogicalKeyboardKey.keyI,
  LogicalKeyboardKey.keyJ,
  LogicalKeyboardKey.keyK,
  LogicalKeyboardKey.keyL,
  LogicalKeyboardKey.keyM,
  LogicalKeyboardKey.keyN,
  LogicalKeyboardKey.keyO,
  LogicalKeyboardKey.keyP,
  LogicalKeyboardKey.keyQ,
  LogicalKeyboardKey.keyR,
  LogicalKeyboardKey.keyS,
  LogicalKeyboardKey.keyT,
  LogicalKeyboardKey.keyU,
  LogicalKeyboardKey.keyV,
  LogicalKeyboardKey.keyW,
  LogicalKeyboardKey.keyX,
  LogicalKeyboardKey.keyY,
  LogicalKeyboardKey.keyZ,
];

const List<LogicalKeyboardKey> _digits = <LogicalKeyboardKey>[
  LogicalKeyboardKey.digit0,
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

const List<LogicalKeyboardKey> _functions = <LogicalKeyboardKey>[
  LogicalKeyboardKey.f1,
  LogicalKeyboardKey.f2,
  LogicalKeyboardKey.f3,
  LogicalKeyboardKey.f4,
  LogicalKeyboardKey.f5,
  LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7,
  LogicalKeyboardKey.f8,
  LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10,
  LogicalKeyboardKey.f11,
  LogicalKeyboardKey.f12,
];

const Map<String, LogicalKeyboardKey> _namedKeys = <String, LogicalKeyboardKey>{
  'space': LogicalKeyboardKey.space,
  'enter': LogicalKeyboardKey.enter,
  'escape': LogicalKeyboardKey.escape,
  'tab': LogicalKeyboardKey.tab,
  'backspace': LogicalKeyboardKey.backspace,
  'delete': LogicalKeyboardKey.delete,
  'arrowup': LogicalKeyboardKey.arrowUp,
  'arrowdown': LogicalKeyboardKey.arrowDown,
  'arrowleft': LogicalKeyboardKey.arrowLeft,
  'arrowright': LogicalKeyboardKey.arrowRight,
  'home': LogicalKeyboardKey.home,
  'end': LogicalKeyboardKey.end,
  'pageup': LogicalKeyboardKey.pageUp,
  'pagedown': LogicalKeyboardKey.pageDown,
};

LogicalKeyboardKey? _shortcutKey(String token) {
  if (token.length == 1) {
    final code = token.codeUnitAt(0);
    if (code >= 0x61 && code <= 0x7a) return _letters[code - 0x61];
    if (code >= 0x30 && code <= 0x39) return _digits[code - 0x30];
  }
  if (token.startsWith('f')) {
    final n = int.tryParse(token.substring(1));
    if (n != null && n >= 1 && n <= 12) return _functions[n - 1];
  }
  return _namedKeys[token];
}

/// Parses a profile chord such as `Ctrl+Shift+S` or `F2` into a Flutter
/// activator. Returns null when a key or modifier is not one the app binds, so
/// an unknown chord is ignored instead of throwing at startup. A chord without
/// a modifier must be an F1-F12 key, so typing in a text field is never
/// captured by a global shortcut.
ShortcutActivator? parseSettingsShortcutChord(String chord) {
  final parts = chord
      .split('+')
      .map((part) => part.trim().toLowerCase())
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  var control = false;
  var shift = false;
  var alt = false;
  var meta = false;
  for (final modifier in parts.take(parts.length - 1)) {
    switch (modifier) {
      case 'ctrl':
      case 'control':
        control = true;
      case 'shift':
        shift = true;
      case 'alt':
      case 'option':
        alt = true;
      case 'meta':
      case 'cmd':
      case 'command':
      case 'super':
        meta = true;
      default:
        return null;
    }
  }
  final key = _shortcutKey(parts.last);
  if (key == null) return null;
  if (!control && !shift && !alt && !meta && !_functions.contains(key)) {
    return null;
  }
  return SingleActivator(
    key,
    control: control,
    shift: shift,
    alt: alt,
    meta: meta,
  );
}
