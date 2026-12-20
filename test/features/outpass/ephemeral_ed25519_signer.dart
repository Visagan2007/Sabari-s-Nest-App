import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';

// Minimal test-only RFC 8032 Ed25519 signer (ephemeral keys per test run;
// zero production signing keys and zero extra pubspec dependencies).

final BigInt _edP = (BigInt.one << 255) - BigInt.from(19);
final BigInt _edL =
    (BigInt.one << 252) +
    BigInt.parse('27742317777372353535851937790883648493');
final BigInt _edD =
    (-BigInt.from(121665) * BigInt.from(121666).modInverse(_edP)) % _edP;
final List<BigInt> _edBase = [
  BigInt.parse(
    '15112221349535400772501151409588531511454012693041857206046113283949847762202',
  ),
  BigInt.parse(
    '46316835694926478169428394003475163141307993866256225615783033603165251855960',
  ),
];

List<BigInt> _edAdd(List<BigInt> p1, List<BigInt> p2) {
  final x1 = p1[0];
  final y1 = p1[1];
  final x2 = p2[0];
  final y2 = p2[1];
  final t = (_edD * x1 * x2 * y1 * y2) % _edP;
  final x3 = ((x1 * y2 + x2 * y1) * (BigInt.one + t).modInverse(_edP)) % _edP;
  final y3 = ((y1 * y2 + x1 * x2) * (BigInt.one - t).modInverse(_edP)) % _edP;
  return [x3, y3];
}

List<BigInt> _edScalarMul(List<BigInt> point, BigInt scalar) {
  var result = [BigInt.zero, BigInt.one];
  var addend = point;
  var k = scalar;
  while (k > BigInt.zero) {
    if (k.isOdd) result = _edAdd(result, addend);
    addend = _edAdd(addend, addend);
    k >>= 1;
  }
  return result;
}

Uint8List _encodePoint(List<BigInt> point) {
  final out = _bigIntToLeBytes(point[1], 32);
  if (point[0].isOdd) out[31] |= 0x80;
  return out;
}

BigInt _leBytesToBigInt(List<int> bytes) {
  var result = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    result = (result << 8) | BigInt.from(bytes[i]);
  }
  return result;
}

Uint8List _bigIntToLeBytes(BigInt value, int length) {
  final out = Uint8List(length);
  var v = value;
  for (var i = 0; i < length; i++) {
    out[i] = (v & BigInt.from(0xFF)).toInt();
    v >>= 8;
  }
  return out;
}

const List<int> _sha512K = [
  0x428a2f98d728ae22,
  0x7137449123ef65cd,
  0xb5c0fbcfec4d3b2f,
  0xe9b5dba58189dbbc,
  0x3956c25bf348b538,
  0x59f111f1b605d019,
  0x923f82a4af194f9b,
  0xab1c5ed5da6d8118,
  0xd807aa98a3030242,
  0x12835b0145706fbe,
  0x243185be4ee4b28c,
  0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f,
  0x80deb1fe3b1696b1,
  0x9bdc06a725c71235,
  0xc19bf174cf692694,
  0xe49b69c19ef14ad2,
  0xefbe4786384f25e3,
  0x0fc19dc68b8cd5b5,
  0x240ca1cc77ac9c65,
  0x2de92c6f592b0275,
  0x4a7484aa6ea6e483,
  0x5cb0a9dcbd41fbd4,
  0x76f988da831153b5,
  0x983e5152ee66dfab,
  0xa831c66d2db43210,
  0xb00327c898fb213f,
  0xbf597fc7beef0ee4,
  0xc6e00bf33da88fc2,
  0xd5a79147930aa725,
  0x06ca6351e003826f,
  0x142929670a0e6e70,
  0x27b70a8546d22ffc,
  0x2e1b21385c26c926,
  0x4d2c6dfc5ac42aed,
  0x53380d139d95b3df,
  0x650a73548baf63de,
  0x766a0abb3c77b2a8,
  0x81c2c92e47edaee6,
  0x92722c851482353b,
  0xa2bfe8a14cf10364,
  0xa81a664bbc423001,
  0xc24b8b70d0f89791,
  0xc76c51a30654be30,
  0xd192e819d6ef5218,
  0xd69906245565a910,
  0xf40e35855771202a,
  0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8,
  0x1e376c085141ab53,
  0x2748774cdf8eeb99,
  0x34b0bcb5e19b48a8,
  0x391c0cb3c5c95a63,
  0x4ed8aa4ae3418acb,
  0x5b9cca4f7763e373,
  0x682e6ff3d6b2b8a3,
  0x748f82ee5defb2fc,
  0x78a5636f43172f60,
  0x84c87814a1f0ab72,
  0x8cc702081a6439ec,
  0x90befffa23631e28,
  0xa4506cebde82bde9,
  0xbef9a3f7b2c67915,
  0xc67178f2e372532b,
  0xca273eceea26619c,
  0xd186b8c721c0c207,
  0xeada7dd6cde0eb1e,
  0xf57d4f7fee6ed178,
  0x06f067aa72176fba,
  0x0a637dc5a2c898a6,
  0x113f9804bef90dae,
  0x1b710b35131c471b,
  0x28db77f523047d84,
  0x32caab7b40c72493,
  0x3c9ebe0a15c9bebc,
  0x431d67c49c100d4c,
  0x4cc5d4becb3e42b6,
  0x597f299cfc657e2a,
  0x5fcb6fab3ad6faec,
  0x6c44198c4a475817,
];

int _rotr64(int x, int n) => (x >>> n) | (x << (64 - n));

Uint8List _sha512(List<int> input) {
  final h = <int>[
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
  ];
  final bitLen = BigInt.from(input.length) * BigInt.from(8);
  final padLen = (112 - ((input.length + 1) % 128) + 128) % 128;
  final padded = Uint8List(input.length + 1 + padLen + 16);
  padded.setRange(0, input.length, input);
  padded[input.length] = 0x80;
  for (var i = 0; i < 16; i++) {
    padded[padded.length - 1 - i] = ((bitLen >> (8 * i)) & BigInt.from(0xFF))
        .toInt();
  }
  final view = ByteData.sublistView(padded);
  final w = List<int>.filled(80, 0);
  for (var offset = 0; offset < padded.length; offset += 128) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint64(offset + i * 8);
    }
    for (var i = 16; i < 80; i++) {
      final s0 =
          _rotr64(w[i - 15], 1) ^ _rotr64(w[i - 15], 8) ^ (w[i - 15] >>> 7);
      final s1 =
          _rotr64(w[i - 2], 19) ^ _rotr64(w[i - 2], 61) ^ (w[i - 2] >>> 6);
      w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3];
    var e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 80; i++) {
      final s1 = _rotr64(e, 14) ^ _rotr64(e, 18) ^ _rotr64(e, 41);
      final ch = (e & f) ^ ((~e) & g);
      final t1 = hh + s1 + ch + _sha512K[i] + w[i];
      final s0 = _rotr64(a, 28) ^ _rotr64(a, 34) ^ _rotr64(a, 39);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = s0 + maj;
      hh = g;
      g = f;
      f = e;
      e = d + t1;
      d = c;
      c = b;
      b = a;
      a = t1 + t2;
    }
    h[0] += a;
    h[1] += b;
    h[2] += c;
    h[3] += d;
    h[4] += e;
    h[5] += f;
    h[6] += g;
    h[7] += hh;
  }
  final out = Uint8List(64);
  final outView = ByteData.sublistView(out);
  for (var i = 0; i < 8; i++) {
    outView.setUint64(i * 8, h[i]);
  }
  return out;
}

class EphemeralEd25519KeyPair {
  EphemeralEd25519KeyPair(this.kid) {
    final rng = Random.secure();
    final seed = Uint8List.fromList(List.generate(32, (_) => rng.nextInt(256)));
    final digest = _sha512(seed);
    digest[0] &= 248;
    digest[31] &= 127;
    digest[31] |= 64;
    _scalar = _leBytesToBigInt(digest.sublist(0, 32));
    _prefix = Uint8List.fromList(digest.sublist(32, 64));
    _publicKeyBytes = _encodePoint(_edScalarMul(_edBase, _scalar));
  }

  final String kid;
  late final BigInt _scalar;
  late final Uint8List _prefix;
  late final Uint8List _publicKeyBytes;

  QrPublicKeyEntry get publicKeyEntry =>
      QrPublicKeyEntry(kid: kid, publicKeyB64: base64Encode(_publicKeyBytes));

  String signToken(Map<String, Object?> payload) {
    final payloadBytes = utf8.encode(jsonEncode(payload));
    final payloadB64 = base64UrlEncode(payloadBytes).replaceAll('=', '');
    final signingInput = 'SN2.$payloadB64';
    final message = ascii.encode(signingInput);

    final rDigest = _sha512([..._prefix, ...message]);
    final r = _leBytesToBigInt(rDigest) % _edL;
    final rBytes = _encodePoint(_edScalarMul(_edBase, r));

    final kDigest = _sha512([...rBytes, ..._publicKeyBytes, ...message]);
    final k = _leBytesToBigInt(kDigest) % _edL;
    final s = (r + k * _scalar) % _edL;
    final sigBytes = Uint8List(64)
      ..setRange(0, 32, rBytes)
      ..setRange(32, 64, _bigIntToLeBytes(s, 32));

    final sigB64 = base64UrlEncode(sigBytes).replaceAll('=', '');
    return '$signingInput.$sigB64';
  }
}
