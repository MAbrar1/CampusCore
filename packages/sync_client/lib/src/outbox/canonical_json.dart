import 'dart:convert';
import 'dart:typed_data';

/// Canonical JSON for payload hashing.
///
/// Two maps with the same entries always produce the same bytes, whatever their key
/// order. The server (Go `encoding/json` on a checked shape) and the device must not
/// disagree about a hash, so the rules are explicit:
/// * object keys are sorted by code unit;
/// * no whitespace;
/// * strings use JSON escaping;
/// * integers print as integers, and a whole double prints as an integer
///   (`1.0` and `1` are the same payload);
/// * non-finite numbers and types outside JSON are refused, never guessed.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _write(value, out, 0);
  return out.toString();
}

/// SHA-256 of the canonical JSON bytes, lowercase hex.
///
/// This is the `payload_sha256` stored beside an outbox row and checked by the server.
String payloadHash(Object? payload) =>
    sha256Hex(utf8.encode(canonicalJson(payload)));

const int _maxDepth = 64;

void _write(Object? value, StringBuffer out, int depth) {
  if (depth > _maxDepth) {
    throw ArgumentError('canonicalJson: payload is nested more than $_maxDepth levels');
  }
  if (value == null) {
    out.write('null');
    return;
  }
  if (value is bool) {
    out.write(value ? 'true' : 'false');
    return;
  }
  if (value is int) {
    out.write(value.toString());
    return;
  }
  if (value is double) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'value', 'canonicalJson: number must be finite');
    }
    if (value == value.truncateToDouble() && value.abs() < 1e15) {
      out.write(value.toInt().toString());
      return;
    }
    out.write(value.toString());
    return;
  }
  if (value is String) {
    out.write(jsonEncode(value));
    return;
  }
  if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(',');
      _write(value[i], out, depth + 1);
    }
    out.write(']');
    return;
  }
  if (value is Map) {
    final keys = <String>[];
    for (final key in value.keys) {
      if (key is! String) {
        throw ArgumentError.value(
          key,
          'value',
          'canonicalJson: object keys must be strings',
        );
      }
      keys.add(key);
    }
    keys.sort();
    out.write('{');
    for (var i = 0; i < keys.length; i++) {
      if (i > 0) out.write(',');
      out.write(jsonEncode(keys[i]));
      out.write(':');
      _write(value[keys[i]], out, depth + 1);
    }
    out.write('}');
    return;
  }
  throw ArgumentError.value(
    value,
    'value',
    'canonicalJson: unsupported type ${value.runtimeType}',
  );
}

/// Integer masks for one SHA-256 round.
const List<int> _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

/// SHA-256, lowercase hex. Used because the package must hash without a dependency
/// and without a platform crypto library.
String sha256Hex(List<int> bytes) {
  final h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];

  final bitLength = bytes.length * 8;
  final paddedLength = ((bytes.length + 9 + 63) ~/ 64) * 64;
  final message = Uint8List(paddedLength);
  message.setRange(0, bytes.length, bytes);
  message[bytes.length] = 0x80;
  final lengthBytes = ByteData(8)..setUint64(0, bitLength, Endian.big);
  message.setRange(paddedLength - 8, paddedLength, lengthBytes.buffer.asUint8List());

  final w = Uint32List(64);
  for (var offset = 0; offset < paddedLength; offset += 64) {
    final block = ByteData.sublistView(message, offset, offset + 64);
    for (var i = 0; i < 16; i++) {
      w[i] = block.getUint32(i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final x = w[i - 15];
      final y = w[i - 2];
      final s0 = _rotr(x, 7) ^ _rotr(x, 18) ^ (x >> 3);
      final s1 = _rotr(y, 17) ^ _rotr(y, 19) ^ (y >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    var a = h[0];
    var b = h[1];
    var c = h[2];
    var d = h[3];
    var e = h[4];
    var f = h[5];
    var g = h[6];
    var hh = h[7];

    for (var i = 0; i < 64; i++) {
      final bigS1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ (~e & g);
      final temp1 = (hh + bigS1 + ch + _k[i] + w[i]) & 0xffffffff;
      final bigS0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (bigS0 + maj) & 0xffffffff;

      hh = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }

  final out = StringBuffer();
  for (final word in h) {
    out.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return out.toString();
}
