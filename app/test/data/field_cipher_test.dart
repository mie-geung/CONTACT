// DB 필드 암호화(PROTOCOL 13장).

import 'dart:convert';

import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/field_cipher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('field_cipher_roundtrip', () async {
    final key = randomBytes(32);
    final id = newRowId();
    final box = await encryptField(
      key: key,
      table: 'messages',
      column: 'body',
      rowId: id,
      plaintext: utf8.encode('안녕'),
    );
    expect(box[0], 0x01);
    expect(box.length, 1 + 24 + utf8.encode('안녕').length + 16);
    final back = await decryptField(
      key: key,
      table: 'messages',
      column: 'body',
      rowId: id,
      box: box,
    );
    expect(utf8.decode(back), '안녕');
    // 같은 평문도 매번 다른 암호문(무작위 nonce).
    final again = await encryptField(
      key: key,
      table: 'messages',
      column: 'body',
      rowId: id,
      plaintext: utf8.encode('안녕'),
    );
    expect(again, isNot(equals(box)));
    expect(String.fromCharCodes(fieldAad('a', 'b', 'c')), 'a.b:c');
  });

  test('field_cipher_wrong_aad_fails', () async {
    final key = randomBytes(32);
    final id = newRowId();
    final box = await encryptField(
      key: key,
      table: 'messages',
      column: 'body',
      rowId: id,
      plaintext: [1, 2, 3],
    );
    // 다른 행으로 옮겨 붙이기
    await expectLater(
      decryptField(
        key: key,
        table: 'messages',
        column: 'body',
        rowId: newRowId(),
        box: box,
      ),
      throwsA(isA<CryptoFailure>()),
    );
    // 다른 열
    await expectLater(
      decryptField(
        key: key,
        table: 'messages',
        column: 'photo_key',
        rowId: id,
        box: box,
      ),
      throwsA(isA<CryptoFailure>()),
    );
    // 다른 표
    await expectLater(
      decryptField(
        key: key,
        table: 'outbox',
        column: 'body',
        rowId: id,
        box: box,
      ),
      throwsA(isA<CryptoFailure>()),
    );
    // 다른 열쇠
    await expectLater(
      decryptField(
        key: randomBytes(32),
        table: 'messages',
        column: 'body',
        rowId: id,
        box: box,
      ),
      throwsA(isA<CryptoFailure>()),
    );
    // 판 바이트가 틀림
    final bad = List<int>.of(box)..[0] = 0x02;
    await expectLater(
      decryptField(
        key: key,
        table: 'messages',
        column: 'body',
        rowId: id,
        box: bad,
      ),
      throwsA(isA<CryptoFailure>()),
    );
  });
}
