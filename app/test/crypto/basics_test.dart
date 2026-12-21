// 기본 도우미·신분·원시 연산 감싸기 테스트.

import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('b64u_rejects_padding_and_noncanonical', () {
    expect(b64uEncode([0xfb, 0xff]), '-_8');
    expect(b64uDecode('-_8'), [0xfb, 0xff]);
    expect(b64uDecode(''), isEmpty);
    // 패딩, 공백, 다른 알파벳(+ /), 길이 4n+1, 남는 비트가 0이 아님.
    for (final bad in [
      '-_8=',
      'AA==',
      ' AAA',
      'AA A',
      '+/8',
      'A',
      'AAAAA',
      '-_9',
      'AB',
    ]) {
      expect(() => b64uDecode(bad), throwsA(isA<CryptoFailure>()), reason: bad);
    }
    // 길이 지정.
    expect(() => b64uDecode('AAAA', length: 2), throwsA(isA<CryptoFailure>()));
    expect(b64uDecode('AAAA', length: 3), [0, 0, 0]);
    expect(isB64u(b64uEncode(Uint8List(16)), 16), isTrue);
    expect(isB64u(b64uEncode(Uint8List(15)), 16), isFalse);
    // 무작위 왕복.
    for (var n = 0; n < 40; n++) {
      final b = randomBytes(n);
      expect(b64uDecode(b64uEncode(b)), b);
    }
  });

  test('x25519_zero_output_rejected', () async {
    final kp = await x25519NewKeyPair();
    for (final p in lowOrderPoints) {
      await expectLater(
        x25519(kp.privateKey, p),
        throwsA(isA<CryptoFailure>().having((e) => e.code, 'code', 'zero_dh')),
        reason: toHex(p),
      );
    }
    // 길이가 틀린 공개 열쇠.
    await expectLater(
      x25519(kp.privateKey, Uint8List(31)),
      throwsA(isA<CryptoFailure>()),
    );
  });

  test('device_id_is_sha256_prefix', () async {
    final id = await IdentityKeys.generate();
    final h = await sha256(id.public.signPub);
    expect(id.deviceId, h.sublist(0, 16));
    expect(id.deviceId.length, 16);
    expect(b64uEncode(id.deviceId).length, 22);
    // 되살려도 같은 열쇠·ID.
    final back = await IdentityKeys.restore(
      signSeed: id.signSeed.bytes,
      dhPrivate: id.dhPrivate.bytes,
    );
    expect(back.deviceId, id.deviceId);
    expect(back.public.dhPub, id.public.dhPub);
    // 배달 토큰 해시.
    final token = newDeliveryToken();
    expect(await deliveryHashOf(token), await sha256(token.bytes));
  });

  test('secret_toString_hides_bytes', () async {
    final s = SecretBytes(List<int>.filled(32, 0xAB));
    expect(s.toString(), 'SecretBytes(…32 bytes)');
    expect(s.toString(), isNot(contains('171')));
    final id = await IdentityKeys.generate();
    for (final o in <Object>[id, id.sign, id.dh, newDeliveryToken()]) {
      final text = o.toString();
      expect(text, isNot(contains(toHex(id.sign.seed.bytes))));
      expect(text, isNot(contains(id.dh.privateKey.bytes.toString())));
    }
    // 실패 메시지에도 내용이 없다.
    expect(const CryptoFailure('bad_tag').toString(), 'CryptoFailure(bad_tag)');
    // 읽기 전용 보기: 밖에서 고칠 수 없다.
    expect(() => s.bytes[0] = 1, throwsUnsupportedError);
    // destroy 는 0으로 덮는다.
    s.destroy();
    expect(isAllZero(s.bytes), isTrue);
  });

  test('bytes_helpers', () {
    expect(u32be(0x01020304), [1, 2, 3, 4]);
    expect(u64be(0x0102030405060708), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(() => u32be(-1), throwsArgumentError);
    expect(() => u32be(maxU32 + 1), throwsArgumentError);
    expect(constantTimeEquals([1, 2], [1, 2]), isTrue);
    expect(constantTimeEquals([1, 2], [1, 3]), isFalse);
    expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
    expect(compareBytes([1, 2], [1, 3]), lessThan(0));
    final r = ByteReader(Uint8List.fromList([0x80, 0, 0, 0, 0, 0, 0, 0]));
    expect(r.u64, throwsA(isA<CryptoFailure>()));
  });

  test('random_nonce_box_roundtrip', () async {
    final key = randomBytes(32);
    final box = await sealWithRandomNonce(
      key: key,
      plaintext: [1, 2, 3],
      aad: [9],
    );
    expect(box[0], 0x01);
    expect(box.length, 1 + 24 + 3 + 16);
    expect(await openWithRandomNonce(key: key, box: box, aad: [9]), [1, 2, 3]);
    // 매번 다른 nonce.
    final box2 = await sealWithRandomNonce(
      key: key,
      plaintext: [1, 2, 3],
      aad: [9],
    );
    expect(box2.sublist(1, 25), isNot(box.sublist(1, 25)));
    await expectLater(
      openWithRandomNonce(key: key, box: box, aad: [8]),
      throwsA(isA<CryptoFailure>()),
    );
    await expectLater(
      openWithRandomNonce(
        key: key,
        box: Uint8List.fromList([2, ...box.sublist(1)]),
        aad: [9],
      ),
      throwsA(isA<CryptoFailure>()),
    );
  });

  test('only_primitives_imports_cryptography', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    final cryptoImport = RegExp(r'''package:cryptography/''');
    final flutterImport = RegExp(r'''package:cryptography_flutter/''');
    var checked = 0;
    for (final f in files) {
      final path = f.path.replaceAll(r'\', '/');
      final src = f.readAsStringSync();
      checked++;
      if (cryptoImport.hasMatch(src)) {
        expect(path, 'lib/src/crypto/primitives.dart', reason: path);
      }
      if (flutterImport.hasMatch(src)) {
        expect(path, 'lib/main.dart', reason: path);
      }
    }
    expect(checked, greaterThan(10));
    // 감싸기 파일은 실제로 cryptography 를 쓴다.
    final primitives = File(
      'lib/src/crypto/primitives.dart',
    ).readAsStringSync();
    expect(
      primitives,
      contains("import 'package:cryptography/cryptography.dart';"),
    );
  });
}
