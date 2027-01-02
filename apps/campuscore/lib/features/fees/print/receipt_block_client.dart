import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:cryptography/cryptography.dart';

import 'receipt_document.dart';

/// A signed receipt number block as the server issued it.
class SignedReceiptBlock {
  const SignedReceiptBlock({
    required this.blockId,
    required this.tenantId,
    required this.branchId,
    required this.deviceId,
    required this.first,
    required this.last,
    		required this.keyId,
    required this.signature,
    required this.issuedAt,
    required this.publicKey,
    this.numberPattern = '',
    this.receiptHeader = const ReceiptHeaderOverride(),
    this.receiptHeaderPresent = false,
  });

  final String blockId;
  final String tenantId;
  final String branchId;
  final String deviceId;
  final int first;
  final int last;
  final String keyId;
  final Uint8List signature;
  final DateTime issuedAt;

  /// The ed25519 key the server published for [keyId]. It is pinned in
  /// `workspace_meta` after verification, so a later print can check the block
  /// again without asking the server.
  final Uint8List publicKey;

  /// Saved T-19 receipt pattern sent with the block, for example
  /// RCP-{year}-{seq}. Empty keeps the plain numeric number.
  final String numberPattern;

  /// Saved T-19 receipt header sent with the block. Empty keeps the letterhead.
  final ReceiptHeaderOverride receiptHeader;

  /// True when the server sent a receiptHeader field with the block.
  final bool receiptHeaderPresent;

  /// The exact bytes the server signed. The server builds the same string in
  /// `receiptblock.Payload`, so both sides must change together.
  String get signedMessage =>
      'ccb1|$tenantId|$branchId|$deviceId|$first|$last|$keyId';
}

class ReceiptBlockException implements Exception {
  const ReceiptBlockException(this.code, this.message);

  static const String deviceRevokedCode = 'device_not_active';

  final String code;
  final String message;

  /// True when the server says this device is revoked or no longer active.
  bool get isDeviceRevoked => code == deviceRevokedCode;

  @override
  String toString() => 'ReceiptBlockException($code): $message';
}

/// Sends the block request. Injected so a test never opens a socket.
abstract interface class ReceiptBlockTransport {
  Future<Map<String, Object?>> postReceiptBlock({
    required Uri url,
    required Map<String, Object?> body,
    String? bearerToken,
  });
}

/// Posts to the server with `dart:io`; no package is added for one call.
class HttpReceiptBlockTransport implements ReceiptBlockTransport {
  HttpReceiptBlockTransport({HttpClient? client, this.timeout = const Duration(seconds: 10)})
      : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<Map<String, Object?>> postReceiptBlock({
    required Uri url,
    required Map<String, Object?> body,
    String? bearerToken,
  }) async {
    try {
      final request = await _client.postUrl(url).timeout(timeout);
      request.headers.contentType = ContentType.json;
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${bearerToken.trim()}');
      }
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode != 201) {
        final detail = receiptBlockErrorDetail(text);
        final code = receiptBlockProblemCode(text);
        throw ReceiptBlockException(
          code.isEmpty ? 'http_${response.statusCode}' : code,
          detail.isEmpty ? 'the server refused the request' : detail,
        );
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const ReceiptBlockException('bad_response', 'the server did not return a block');
      }
      return Map<String, Object?>.from(decoded);
    } on ReceiptBlockException {
      rethrow;
    } on TimeoutException {
      throw const ReceiptBlockException('timeout', 'the server did not answer in time');
    } catch (error) {
      throw ReceiptBlockException('network', '$error');
    }
  }
}

/// Reads the machine-readable problem code from a server error body.
///
/// The receipt-block route sends `device_not_active` as `code` or `title`.
String receiptBlockProblemCode(String body) {
  final trimmed = body.trim();
  if (trimmed.isEmpty) return '';
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is Map) {
      for (final key in const <String>['code', 'title']) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
  } on FormatException {
    // Not JSON; no problem code is available.
  }
  return '';
}

/// Turns a server error body into a short sentence for the setup screen.
///
/// The API sends problem JSON with a readable `detail`. Raw JSON or HTML must
/// never reach the user, so anything else falls back to the plain message.
String receiptBlockErrorDetail(String body) {
  final trimmed = body.trim();
  if (trimmed.isEmpty) return '';
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is Map) {
      for (final key in const <String>['detail', 'message', 'error']) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }
  } on FormatException {
    // Plain text can still be a short, readable reason.
  }
  if (trimmed.startsWith('{') || trimmed.startsWith('[') || trimmed.startsWith('<')) return '';
  return trimmed.length > 200 ? '${trimmed.substring(0, 200)}…' : trimmed;
}

/// Asks the server for one signed block when this workspace has none, and stores it.
///
/// A block is stored exactly as issued: the range, the key id and the signature.
/// Nothing is invented when the server is unreachable. Printing then keeps its
/// honest "no receipt number block" message until a block arrives.
class ReceiptBlockBootstrap {
  ReceiptBlockBootstrap({
    required OutboxExecute execute,
    required OutboxSelect select,
    required ReceiptBlockTransport transport,
    required Uri apiBase,
  })  : _execute = execute,
        _select = select,
        _transport = transport,
        _apiBase = apiBase;

  static const String path = '/v1/sync/receipt-blocks';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final ReceiptBlockTransport _transport;
  final Uri _apiBase;

  /// True when this branch holds a block this device can verify.
  ///
  /// A block saved before ed25519 (a 32-byte HMAC tag) or a block with no pinned
  /// key cannot be checked at print time, so it counts as absent and is replaced.
  bool hasBlock(String branchId) {
    final rows = _select(
      'SELECT signature FROM receipt_blocks WHERE branch_id = ?',
      <Object?>[branchId],
    );
    final usable = rows.where((row) {
      final signature = row['signature'];
      final length = signature is List ? signature.length : 0;
      return length == 64;
    });
    if (usable.isEmpty) return false;
    final key = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>['receipt_block.public_key'],
    );
    return key.isNotEmpty && '${key.first['value'] ?? ''}'.trim().isNotEmpty;
  }

  /// Requests and stores one block. Returns null when a block already exists.
  Future<SignedReceiptBlock?> ensureBlock({
    required String tenantId,
    required String deviceId,
    required String branchId,
    String? bearerToken,
    int count = 1000,
  }) async {
    if (hasBlock(branchId)) return null;
    final payload = await _transport.postReceiptBlock(
      url: _apiBase.resolve(path),
      body: <String, Object?>{
        'tenantId': tenantId,
        'branchId': branchId,
        'deviceId': deviceId,
        'count': count,
      },
      bearerToken: bearerToken,
    );
    final block = await _parse(payload, tenantId: tenantId, deviceId: deviceId, branchId: branchId);
    _rememberKey(block);
    // A block this device cannot verify is dead weight; drop it so the new block
    // is the one printing spends.
    _execute(
      'DELETE FROM receipt_blocks WHERE branch_id = ? AND length(signature) <> 64',
      <Object?>[branchId],
    );
    _execute(
      'INSERT INTO receipt_blocks (block_id, branch_id, first_number, last_number, '
      'next_number, signature, valid_from, valid_until) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        block.blockId,
        block.branchId,
        block.first,
        block.last,
        block.first,
        block.signature,
        block.issuedAt.toUtc().toIso8601String(),
        block.issuedAt.toUtc().add(const Duration(days: 365)).toIso8601String(),
      ],
    );
    return block;
  }

  /// Pins the verified key, so a later print can check a stored block without
  /// the network. A new block from the same server with another key id replaces
  /// the pin; the block that arrives must still verify with that key.
  void _rememberKey(SignedReceiptBlock block) {
    final now = DateTime.now().toUtc().toIso8601String();
    final entries = <String, String>{
      'receipt_block.key_id': block.keyId,
      'receipt_block.public_key': base64Encode(block.publicKey),
    };
    if (block.numberPattern.trim().isNotEmpty) {
      entries['receipt_block.number_pattern.${block.branchId}'] =
          block.numberPattern.trim();
    }
    for (final entry in entries.entries) {
      _execute(
        'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
        <Object?>[entry.key, entry.value, now],
      );
    }
    if (block.receiptHeaderPresent) {
      final headerKey = 'receipt_block.receipt_header.${block.branchId}';
      if (block.receiptHeader.isEmpty) {
        _execute('DELETE FROM workspace_meta WHERE key = ?', <Object?>[headerKey]);
      } else {
        _execute(
          'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
          'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
          <Object?>[
            headerKey,
            jsonEncode(<String, String>{
              'nameLatin': block.receiptHeader.nameLatin,
              'nameUrdu': block.receiptHeader.nameUrdu,
              'address': block.receiptHeader.address,
              'footer': block.receiptHeader.footer,
            }),
            now,
          ],
        );
      }
    }
  }

  /// Reads the response and refuses anything that is not a full block for this
  /// device and branch. A partial or unsigned answer would let a device print a
  /// number the server never issued.
  ///
  /// The signature is checked with the pub key the server published, against the
  /// exact bytes `receiptblock.Payload` builds. A block signed with a symmetric
  /// key is refused: the device would have to hold the signing key to check it.
  static Future<SignedReceiptBlock> _parse(
    Map<String, Object?> json, {
    required String tenantId,
    required String deviceId,
    required String branchId,
  }) async {
    String text(String key) => '${json[key] ?? ''}'.trim();
    final blockId = text('blockId');
    final echoTenant = text('tenantId');
    final echoBranch = text('branchId');
    final echoDevice = text('deviceId');
    final keyId = text('keyId');
    final algorithm = text('algorithm');
    final first = (json['firstNumber'] as num?)?.toInt() ?? 0;
    final last = (json['lastNumber'] as num?)?.toInt() ?? 0;
    final issuedAt = DateTime.tryParse(text('issuedAt'));
    final numberPattern = text('numberPattern');
    final rawHeader = json['receiptHeader'];
    final receiptHeaderPresent = rawHeader is Map;
    final receiptHeader = rawHeader is Map
        ? ReceiptHeaderOverride(
            nameLatin: '${rawHeader['nameLatin'] ?? ''}'.trim(),
            nameUrdu: '${rawHeader['nameUrdu'] ?? ''}'.trim(),
            address: '${rawHeader['address'] ?? ''}'.trim(),
            footer: '${rawHeader['footer'] ?? ''}'.trim(),
          )
        : const ReceiptHeaderOverride();
    final Uint8List signature;
    final Uint8List publicKey;
    try {
      signature = base64Decode(text('signature'));
      publicKey = base64Decode(text('publicKey'));
    } on FormatException {
      throw const ReceiptBlockException('bad_signature', 'the block signature is not base64');
    }
    if (blockId.isEmpty || keyId.isEmpty || issuedAt == null) {
      throw const ReceiptBlockException('incomplete', 'the server returned an incomplete block');
    }
    if (algorithm != 'ed25519') {
      throw ReceiptBlockException(
        'unverifiable_block',
        algorithm.isEmpty
            ? 'the server did not say how the block is signed, so it cannot be verified'
            : 'the block uses $algorithm, which this device cannot verify',
      );
    }
    if (signature.length != 64 || publicKey.length != 32) {
      throw const ReceiptBlockException('bad_signature', 'the block signature is not ed25519');
    }
    if (first < 1 || last < first) {
      throw const ReceiptBlockException('bad_range', 'the block range is not valid');
    }
    if (echoTenant != tenantId || echoDevice != deviceId || echoBranch != branchId) {
      throw const ReceiptBlockException(
        'wrong_scope',
        'the block belongs to another tenant, branch or device',
      );
    }
    final block = SignedReceiptBlock(
      blockId: blockId,
      tenantId: echoTenant,
      branchId: echoBranch,
      deviceId: echoDevice,
      first: first,
      last: last,
      keyId: keyId,
      signature: signature,
      issuedAt: issuedAt.toUtc(),
      publicKey: publicKey,
      numberPattern: numberPattern,
      receiptHeader: receiptHeader,
      receiptHeaderPresent: receiptHeaderPresent,
    );
    final ok = await Ed25519().verify(
      utf8.encode(block.signedMessage),
      signature: Signature(signature, publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519)),
    );
    if (!ok) {
      throw const ReceiptBlockException(
        'signature_mismatch',
        'the block signature does not match its numbers, branch or device',
      );
    }
    return block;
  }
}
