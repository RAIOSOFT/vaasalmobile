import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:pointycastle/export.dart' as pc;

/// Client-side document encryption, byte-compatible with the web app's EncryptionService:
/// PBKDF2(uid) -> master key -> AES-KW wraps a random per-document key -> AES-256-GCM on the content.
///
/// Files written here open on the web and the other way round, so none of the constants may change.
class DocumentCrypto {
  static const _salt = 'vaasal-tharaai-document-encryption-v1';
  static const _iterations = 100000;
  static final _gcm = c.AesGcm.with256bits();
  static const _tagLength = 16;

  final _masterKeys = <String, Future<Uint8List>>{};

  Future<Uint8List> masterKey(String uid) => _masterKeys[uid] ??= Isolate.run(() async {
        final kdf = c.Pbkdf2(macAlgorithm: c.Hmac.sha256(), iterations: _iterations, bits: 256);
        final key = await kdf.deriveKey(
            secretKey: c.SecretKey(utf8.encode(uid)), nonce: utf8.encode(_salt));
        return Uint8List.fromList(await key.extractBytes());
      });

  Uint8List randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  }

  Future<String> wrapKey(Uint8List documentKey, String uid) async =>
      base64Encode(_keyWrap(await masterKey(uid), documentKey));

  Future<Uint8List> unwrapKey(String wrapped, String uid) async =>
      _keyUnwrap(await masterKey(uid), base64Decode(wrapped));

  /// Returns the ciphertext with the tag appended, the layout WebCrypto uses.
  Future<Uint8List> encrypt(Uint8List plain, Uint8List key, Uint8List iv) => Isolate.run(() async {
        final box = await _gcm.encrypt(plain, secretKey: c.SecretKey(key), nonce: iv);
        return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
      });

  Future<Uint8List> decrypt(Uint8List data, Uint8List key, Uint8List iv) => Isolate.run(() async {
        final split = data.length - _tagLength;
        final box = c.SecretBox(Uint8List.sublistView(data, 0, split),
            nonce: iv, mac: c.Mac(Uint8List.sublistView(data, split)));
        return Uint8List.fromList(await _gcm.decrypt(box, secretKey: c.SecretKey(key)));
      });

  Future<Map<String, String>> encryptText(String? text, Uint8List key) async {
    if (text == null || text.isEmpty) return {'ciphertext': '', 'iv': ''};
    final iv = randomBytes(12);
    return {
      'ciphertext': base64Encode(await encrypt(utf8.encode(text), key, iv)),
      'iv': base64Encode(iv),
    };
  }

  Future<String> decryptText(Object? field, Uint8List key) async {
    if (field is! Map) return '';
    final text = field['ciphertext'] as String? ?? '', iv = field['iv'] as String? ?? '';
    if (text.isEmpty || iv.isEmpty) return '';
    return utf8.decode(await decrypt(base64Decode(text), key, base64Decode(iv)));
  }

  // ── AES key wrap (RFC 3394) ──────────────────────────────────────────────

  static const _integrity = [0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6];

  static Uint8List _keyWrap(Uint8List kek, Uint8List key) {
    final aes = pc.AESEngine()..init(true, pc.KeyParameter(kek));
    final n = key.length ~/ 8;
    final out = Uint8List(key.length + 8)
      ..setAll(0, _integrity)
      ..setAll(8, key);
    final block = Uint8List(16);
    for (var j = 0; j < 6; j++) {
      for (var i = 1; i <= n; i++) {
        block
          ..setRange(0, 8, out)
          ..setRange(8, 16, out, i * 8);
        aes.processBlock(block, 0, block, 0);
        _xorCounter(block, n * j + i);
        out
          ..setRange(0, 8, block)
          ..setRange(i * 8, i * 8 + 8, block, 8);
      }
    }
    return out;
  }

  static Uint8List _keyUnwrap(Uint8List kek, Uint8List wrapped) {
    final aes = pc.AESEngine()..init(false, pc.KeyParameter(kek));
    final n = wrapped.length ~/ 8 - 1;
    final out = Uint8List.fromList(wrapped);
    final block = Uint8List(16);
    for (var j = 5; j >= 0; j--) {
      for (var i = n; i >= 1; i--) {
        block
          ..setRange(0, 8, out)
          ..setRange(8, 16, out, i * 8);
        _xorCounter(block, n * j + i);
        aes.processBlock(block, 0, block, 0);
        out
          ..setRange(0, 8, block)
          ..setRange(i * 8, i * 8 + 8, block, 8);
      }
    }
    for (var i = 0; i < 8; i++) {
      if (out[i] != _integrity[i]) throw const FormatException('This document key does not match.');
    }
    return out.sublist(8);
  }

  static void _xorCounter(Uint8List block, int t) {
    for (var i = 7; t > 0; i--, t >>= 8) {
      block[i] ^= t & 0xff;
    }
  }
}
