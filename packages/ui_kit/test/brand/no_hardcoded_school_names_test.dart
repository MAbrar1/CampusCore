import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// BRD-02: no literal example school name in production code or assets.
void main() {
  test('production libs and assets contain no hard-coded example school name', () {
    final repo = _repoRoot();
    final likelyNames = RegExp(
      r'\b(?:Al[- ]?Noor|Gulberg Campus|Beaconhouse|The City School)\b',
      caseSensitive: false,
    );
    final roots = <Directory>[
      Directory('${repo.path}/apps/campuscore/lib'),
      Directory('${repo.path}/packages/ui_kit/lib'),
      Directory('${repo.path}/packages/l10n/lib'),
      Directory('${repo.path}/apps/campuscore/assets'),
    ].where((dir) => dir.existsSync()).toList();
    expect(roots, isNotEmpty);

    final offenders = <String>[];
    for (final root in roots) {
      for (final entity in root.listSync(recursive: true)) {
        if (entity is! File) continue;
        final path = entity.path.replaceAll('\\', '/');
        if (!_isProductionFile(path)) continue;
        final text = entity.readAsStringSync();
        for (final match in likelyNames.allMatches(text)) {
          offenders.add('$path: ${match.group(0)}');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('ID template school names bind to tenant identity, not literals', () {
    final repo = _repoRoot();
    final dir = Directory('${repo.path}/packages/id_card_engine/templates');
    final files = dir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final json = Map<String, Object?>.from(
        jsonDecode(file.readAsStringSync()) as Map,
      );
      final bindings = Map<String, Object?>.from(json['brandBindings'] as Map);
      expect(bindings['schoolName'], 'tenant.identity.name', reason: file.path);
      final fields = (json['fields'] as List).whereType<Map>();
      final nameBindings = fields
          .where((field) => field['binding'] == 'tenant.identity.name')
          .toList();
      expect(nameBindings, isNotEmpty, reason: file.path);
    }
  });
}

Directory _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/campuscore/lib').existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return Directory.current.absolute;
}

bool _isProductionFile(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.ttf')) {
    return false;
  }
  return lower.endsWith('.dart') ||
      lower.endsWith('.json') ||
      lower.endsWith('.arb') ||
      lower.endsWith('.svg') ||
      lower.endsWith('.txt');
}
