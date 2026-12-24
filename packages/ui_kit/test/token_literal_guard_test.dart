import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// FND-02 guard: colour and spacing values must come from `tokens.g.dart`.
///
/// A literal colour in a component bypasses the contrast gate, breaks dark mode and
/// defeats tenant branding (UI_UX_BLUEPRINT §2). This test fails the build when one
/// appears outside the generated token file.
void main() {
  final forbidden = <RegExp, String>{
    RegExp(r'Color\(0x[0-9a-fA-F]{6,8}\)'): 'literal hex colour',
    RegExp(r'Color\.fromARGB\('): 'literal ARGB colour',
    RegExp(r'Color\.fromRGBO\('): 'literal RGBO colour',
  };

  // `Colors.transparent` carries no brand or contrast meaning and is allowed.
  final allowedColorConstants = <String>{'Colors.transparent'};

  test('no literal colours outside tokens.g.dart', () {
    final lib = Directory('lib');
    expect(lib.existsSync(), isTrue, reason: 'run this test from the package root');

    final offenders = <String>[];
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final normalised = entity.path.replaceAll('\\', '/');
      if (normalised.endsWith('src/tokens.g.dart')) continue;

      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        for (final entry in forbidden.entries) {
          if (entry.key.hasMatch(line)) {
            offenders.add('${normalised}:${i + 1}  ${entry.value}\n    ${line.trim()}');
          }
        }
        // Negative lookbehind keeps `CcLightColors.textPrimary` out of the match.
        for (final match in RegExp(r'(?<![A-Za-z0-9_.])Colors\.[A-Za-z]+').allMatches(line)) {
          final constant = match.group(0)!;
          if (!allowedColorConstants.contains(constant)) {
            offenders.add('${normalised}:${i + 1}  literal material colour $constant\n    ${line.trim()}');
          }
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'Move these values into design/tokens.json and regenerate with '
          '`python tools/build_tokens.py`:\n\n${offenders.join('\n')}',
    );
  });
}
