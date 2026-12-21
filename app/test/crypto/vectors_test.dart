// RFC·초안 시험 벡터: 라이브러리(`cryptography`, 순수 Dart 구현)를 올바르게 쓰는지 확인한다.
// 벡터 파일마다 출처(문서·절)를 적었다(test/crypto/vectors/*.json).

import 'dart:typed_data';

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('TestX25519Rfc7748', () async {
    final v = loadVectors('x25519_rfc7748.json');
    for (final t in (v['vectors'] as List).cast<Map<String, dynamic>>()) {
      final out = await x25519(
        SecretBytes(hex(t['scalar'] as String)),
        hex(t['u'] as String),
      );
      expect(toHex(out.bytes), t['output'], reason: t['section'] as String);
    }

    // 반복: k = u = 9 에서 시작해 k ← X25519(k, u), u ← 옛 k.
    final it = v['iterations'] as Map<String, dynamic>;
    var k = hex(it['start'] as String);
    var u = hex(it['start'] as String);
    for (var i = 1; i <= 1000; i++) {
      final out = (await x25519(SecretBytes(k), u)).bytes;
      u = k;
      k = Uint8List.fromList(out);
      if (i == 1) expect(toHex(k), it['after_1']);
    }
    expect(toHex(k), it['after_1000']);

    // 6.1 Alice·Bob.
    final dh = v['dh'] as Map<String, dynamic>;
    final alice = await x25519KeyPairFromPrivate(
      hex(dh['alice_private'] as String),
    );
    final bob = await x25519KeyPairFromPrivate(
      hex(dh['bob_private'] as String),
    );
    expect(toHex(alice.publicKey), dh['alice_public']);
    expect(toHex(bob.publicKey), dh['bob_public']);
    final s1 = await x25519(alice.privateKey, bob.publicKey);
    final s2 = await x25519(bob.privateKey, alice.publicKey);
    expect(toHex(s1.bytes), dh['shared']);
    expect(toHex(s2.bytes), dh['shared']);
  });

  test('TestEd25519Rfc8032', () async {
    final v = loadVectors('ed25519_rfc8032.json');
    for (final t in (v['vectors'] as List).cast<Map<String, dynamic>>()) {
      final section = t['section'] as String;
      final kp = await ed25519KeyPairFromSeed(hex(t['secret_key'] as String));
      expect(toHex(kp.publicKey), t['public_key'], reason: section);
      final msg = hex(t['message'] as String);
      // RFC 벡터만 서명이 결정적이라고 가정한다(기기 네이티브 구현은 다를 수 있음).
      final sig = await ed25519Sign(kp, msg);
      expect(toHex(sig), t['signature'], reason: section);
      expect(await ed25519Verify(kp.publicKey, msg, sig), isTrue);
      // 한 비트라도 바꾸면 검증 실패.
      final bad = Uint8List.fromList(sig)..[0] ^= 1;
      expect(await ed25519Verify(kp.publicKey, msg, bad), isFalse);
      final badMsg = Uint8List.fromList([...msg, 0]);
      expect(await ed25519Verify(kp.publicKey, badMsg, sig), isFalse);
    }
  });

  test('TestHkdfRfc5869', () async {
    final v = loadVectors('hkdf_rfc5869.json');
    for (final t in (v['vectors'] as List).cast<Map<String, dynamic>>()) {
      final out = await hkdfSha256(
        ikm: hex(t['ikm'] as String),
        salt: hex(t['salt'] as String),
        info: hex(t['info'] as String),
        length: t['length'] as int,
      );
      expect(toHex(out.bytes), t['okm'], reason: t['section'] as String);
    }
  });

  test('TestHmacSha256Rfc4231', () async {
    final v = loadVectors('hmac_sha256_rfc4231.json');
    for (final t in (v['vectors'] as List).cast<Map<String, dynamic>>()) {
      final mac = await hmacSha256(
        hex(t['key'] as String),
        hex(t['data'] as String),
      );
      expect(toHex(mac), t['mac'], reason: t['section'] as String);
    }
  });

  test('TestXChaCha20Poly1305DraftVector', () async {
    final v = loadVectors('xchacha20poly1305_draft.json');
    for (final t in (v['vectors'] as List).cast<Map<String, dynamic>>()) {
      final key = hex(t['key'] as String);
      final nonce = hex(t['nonce'] as String);
      final aad = hex(t['aad'] as String);
      final pt = hex(t['plaintext'] as String);
      final ct = await xchachaEncrypt(
        key: key,
        nonce: nonce,
        plaintext: pt,
        aad: aad,
      );
      expect(toHex(ct), '${t['ciphertext']}${t['tag']}');
      final back = await xchachaDecrypt(
        key: key,
        nonce: nonce,
        ciphertext: ct,
        aad: aad,
      );
      expect(toHex(back), t['plaintext']);
    }
  });
}
