import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaasal_mobile/core/document_crypto.dart';

void main() {
  final web = jsonDecode(File('test/fixtures/web_crypto.json').readAsStringSync()) as Map<String, dynamic>;
  final uid = web['uid'] as String;
  final rawKey = base64Decode(web['rawKey'] as String);
  final crypto = DocumentCrypto();

  test('opens a document encrypted by the web app', () async {
    final key = await crypto.unwrapKey(web['wrappedKey'] as String, uid);
    expect(key, rawKey);
    final text = await crypto.decryptText({'ciphertext': web['ciphertext'], 'iv': web['iv']}, key);
    expect(text, web['plaintext']);
  });

  test('writes exactly what the web app would write', () async {
    expect(await crypto.wrapKey(rawKey, uid), web['wrappedKey']);
    final data = await crypto.encrypt(utf8.encode(web['plaintext'] as String), rawKey, base64Decode(web['iv'] as String));
    expect(base64Encode(data), web['ciphertext']);
  });

  test("refuses another user's key and altered content", () async {
    await expectLater(crypto.unwrapKey(web['wrappedKey'] as String, 'someone-else'), throwsFormatException);
    final altered = Uint8List.fromList(base64Decode(web['ciphertext'] as String))..[0] ^= 1;
    await expectLater(crypto.decrypt(altered, rawKey, base64Decode(web['iv'] as String)), throwsA(anything));
  });
}
