import 'dart:convert';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import '../features/fees/print/receipt_document.dart';

/// The school identity fields the tenant supplies once, on this workspace.
///
/// Nothing is pre-filled and nothing is invented: an empty draft is refused, so a
/// receipt can never print a school name that the school did not give.
class TenantIdentityDraft {
  const TenantIdentityDraft({
    required this.name,
    this.nameUr,
    this.branchName,
    this.phone,
    this.addressLines = const <String>[],
  });

  final String name;
  final String? nameUr;
  final String? branchName;
  final String? phone;
  final List<String> addressLines;
}

/// Reads and writes the tenant letterhead in `workspace_meta`.
///
/// The keys are `tenant.display_name`, `tenant.name_ur`, `tenant.branch_name`,
/// `tenant.phone`, `tenant.address_lines` (a JSON array) and
/// `tenant.logo_png_base64`. [save] writes the optional keys first and the school
/// name last, so an interrupted save leaves no identity at all rather than a
/// partial letterhead. When the name is missing there is no identity to print,
/// so the fee counter offers no print action.
class TenantIdentityStore {
  TenantIdentityStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String nameKey = 'tenant.display_name';
  static const String nameUrKey = 'tenant.name_ur';
  static const String branchKey = 'tenant.branch_name';
  static const String phoneKey = 'tenant.phone';
  static const String addressKey = 'tenant.address_lines';
  static const String logoKey = 'tenant.logo_png_base64';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  /// The stored identity, or null when the school name is absent.
  TenantIdentity? read() {
    final rows = _select(
      'SELECT key, value FROM workspace_meta WHERE key IN (?, ?, ?, ?, ?, ?)',
      <Object?>[nameKey, nameUrKey, branchKey, phoneKey, addressKey, logoKey],
    );
    final values = <String, String>{
      for (final row in rows)
        if (row['key'] != null) '${row['key']}': '${row['value'] ?? ''}',
    };
    final name = (values[nameKey] ?? '').trim();
    if (name.isEmpty) return null;
    return TenantIdentity(
      name: name,
      nameUr: _blankToNull(values[nameUrKey]),
      branchName: _blankToNull(values[branchKey]),
      phone: _blankToNull(values[phoneKey]),
      addressLines: _addressLines(values[addressKey]),
      logoPng: _logo(values[logoKey]),
    );
  }

  /// Saves the draft, replacing any earlier identity. The name is written last.
  void save(TenantIdentityDraft draft) {
    final name = draft.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('a school name is required');
    }
    _put(nameUrKey, _blankToNull(draft.nameUr));
    _put(branchKey, _blankToNull(draft.branchName));
    _put(phoneKey, _blankToNull(draft.phone));
    final lines = <String>[
      for (final line in draft.addressLines)
        if (line.trim().isNotEmpty) line.trim(),
    ];
    _put(addressKey, lines.isEmpty ? null : jsonEncode(lines));
    _put(nameKey, name);
  }

  void _put(String key, String? value) {
    if (value == null) {
      _execute('DELETE FROM workspace_meta WHERE key = ?', <Object?>[key]);
      return;
    }
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, value, _clock().toUtc().toIso8601String()],
    );
  }

  static String? _blankToNull(String? value) {
    final text = (value ?? '').trim();
    return text.isEmpty ? null : text;
  }

  static List<String> _addressLines(String? raw) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) return const <String>[];
    if (text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is List) {
          return <String>[
            for (final line in decoded)
              if ('$line'.trim().isNotEmpty) '$line'.trim(),
          ];
        }
      } on FormatException {
        // Fall through to a plain newline split.
      }
    }
    return text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
  }

  static Uint8List? _logo(String? base64Text) {
    final text = (base64Text ?? '').trim();
    if (text.isEmpty) return null;
    try {
      return base64Decode(text);
    } on FormatException {
      return null;
    }
  }
}
