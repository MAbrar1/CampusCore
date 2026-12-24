import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// FND-03 gate: every user-facing key in the English template must exist in Urdu
/// (and the reverse), so a missing translation fails the build instead of shipping as
/// an English string inside an Urdu screen.
void main() {
  Set<String> keysOf(String path) {
    final json = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    return json.keys.where((key) => !key.startsWith('@')).toSet();
  }

  test('English and Urdu ARB files carry the same keys', () {
    final en = keysOf('lib/l10n/app_en.arb');
    final ur = keysOf('lib/l10n/app_ur.arb');

    expect(en.difference(ur), isEmpty, reason: 'missing Urdu translations');
    expect(ur.difference(en), isEmpty, reason: 'Urdu keys absent from the English template');
  });

  test('no Urdu value is left as an English placeholder', () {
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
    final ur = jsonDecode(File('lib/l10n/app_ur.arb').readAsStringSync()) as Map<String, dynamic>;

    final untranslated = <String>[];
    for (final key in en.keys) {
      if (key.startsWith('@')) continue;
      final enValue = en[key] as String;
      final urValue = ur[key] as String?;
      if (urValue == null || urValue.trim().isEmpty) {
        untranslated.add('$key (empty)');
      } else if (urValue == enValue && RegExp(r'^[\x00-\x7F]+$').hasMatch(enValue)) {
        untranslated.add('$key (still English)');
      }
    }

    expect(untranslated, isEmpty, reason: 'untranslated Urdu entries: $untranslated');
  });
}
