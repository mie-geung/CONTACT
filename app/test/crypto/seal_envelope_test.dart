// 봉인·inner·패딩 테스트 (PROTOCOL 6.4, 7장).

import 'dart:typed_data';

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/envelope.dart';
import 'package:contact/src/crypto/padding.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:contact/src/crypto/seal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

final Matcher _fails = throwsA(isA<CryptoFailure>());

Inner _sampleInner({required bool prekey, int ctLength = 16}) {
  final ct = randomBytes(ctLength);
  return Inner(
    senderId: randomBytes(16),
    prekey: prekey
        ? PrekeyPart(
            senderSignPub: randomBytes(32),
            senderDhPub: randomBytes(32),
            ekPub: randomBytes(32),
            opkId: randomBytes(16),
            helloSig: randomBytes(64),
          )
        : null,
    header: RatchetHeader(dhPub: randomBytes(32), pn: 7, n: 9),
    ciphertext: ct,
  );
}

// inner 가 가장 작은 칸(512)이 되는 암호문 길이.
int _ctLengthFor(bool prekey) =>
    minInnerLength - (innerOverhead(prekey: prekey) - aeadTagLength);

void main() {
  test('seal_roundtrip', () async {
    final r = await x25519NewKeyPair();
    for (final n in [512, 768, 4096]) {
      final inner = randomBytes(n);
      final body = await seal(inner, r.publicKey);
      expect(body[0], 0x01);
      expect(body.length, 1 + 32 + 24 + n + 16);
      expect(await unseal(body, r), inner);
    }
    // 매번 새 임시 열쇠·nonce: 같은 inner 도 다른 봉투.
    final inner = randomBytes(512);
    final a = await seal(inner, r.publicKey);
    final b = await seal(inner, r.publicKey);
    expect(a.sublist(1, 33), isNot(b.sublist(1, 33)));
    expect(a.sublist(33, 57), isNot(b.sublist(33, 57)));
  });

  test('seal_wrong_recipient_fails', () async {
    final r = await x25519NewKeyPair();
    final other = await x25519NewKeyPair();
    final body = await seal(randomBytes(512), r.publicKey);
    await expectLater(
      unseal(body, other),
      throwsA(isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_seal')),
    );
    // 바이트를 바꾸면(임시 열쇠·nonce·암호문) 실패.
    for (final i in [5, 40, 60, body.length - 1]) {
      final bad = Uint8List.fromList(body)..[i] ^= 1;
      await expectLater(unseal(bad, r), _fails, reason: 'byte $i');
    }
  });

  test('seal_low_order_ephemeral_rejected', () async {
    final r = await x25519NewKeyPair();
    for (final p in lowOrderPoints) {
      final body = concatBytes([
        [0x01],
        p,
        randomBytes(24),
        randomBytes(512 + 16),
      ]);
      await expectLater(
        unseal(body, r),
        throwsA(isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_seal')),
      );
      // 받는 사람 열쇠가 작은 부분군 점이면 봉인하지 않는다.
      await expectLater(seal(randomBytes(512), p), _fails);
    }
  });

  test('seal_truncated_and_bad_version_rejected', () async {
    final r = await x25519NewKeyPair();
    final body = await seal(randomBytes(512), r.publicKey);
    expect(body.length, minSealedLength);
    expect(minSealedLength, 585);
    await expectLater(unseal(body.sublist(0, body.length - 1), r), _fails);
    await expectLater(unseal(body.sublist(0, 57), r), _fails);
    await expectLater(unseal(const [], r), _fails);
    await expectLater(unseal(Uint8List.fromList(body)..[0] = 0x02, r), _fails);
    await expectLater(unseal(Uint8List.fromList(body)..[0] = 0x00, r), _fails);
    await expectLater(unseal(Uint8List(maxSealedLength + 1), r), _fails);
  });

  test('inner_prekey_and_normal_parse', () {
    for (final prekey in [false, true]) {
      final inner = _sampleInner(
        prekey: prekey,
        ctLength: _ctLengthFor(prekey),
      );
      final bytes = inner.encode();
      expect(bytes.length % 256, 0);
      expect(bytes[0], 0x01);
      expect(bytes[1], prekey ? 0x02 : 0x01);
      final back = Inner.parse(bytes);
      expect(back.type, prekey ? innerTypePrekey : innerTypeNormal);
      expect(back.senderId, inner.senderId);
      expect(back.header.encode(), inner.header.encode());
      expect(back.ciphertext, inner.ciphertext);
      if (prekey) {
        expect(back.prekey!.encode(), inner.prekey!.encode());
      } else {
        expect(back.prekey, isNull);
      }
    }
  });

  test('inner_truncated_rejected', () {
    final good = _sampleInner(
      prekey: true,
      ctLength: _ctLengthFor(true),
    ).encode();
    final fails = throwsA(
      isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_inner'),
    );
    expect(good.length, 512);
    expect(() => Inner.parse(good.sublist(0, 511)), fails);
    expect(() => Inner.parse(const []), fails);
    expect(() => Inner.parse([...good, ...Uint8List(1)]), fails);
    expect(() => Inner.parse(Uint8List.fromList(good)..[0] = 2), fails);
    expect(() => Inner.parse(Uint8List.fromList(good)..[1] = 3), fails);
    expect(() => Inner.parse(Uint8List.fromList(good)..[1] = 0), fails);
    // 머리 부분만 있고 암호문(태그 16바이트)이 모자람.
    expect(() => Inner.parse(good.sublist(0, 18 + 176 + 40 + 15)), fails);
    // 길이가 256 배수가 아니면 만들 때도 거부.
    expect(
      () => _sampleInner(prekey: false, ctLength: 17).encode(),
      throwsA(isA<CryptoFailure>()),
    );
  });

  test('inner_below_512_rejected', () {
    // S13: 256 배수여도 512 미만(옛 형식의 가장 작은 칸 256)이면 만들 때도, 풀 때도 거부.
    final fails = throwsA(
      isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_inner'),
    );
    final old = _sampleInner(prekey: false, ctLength: 256 - 58);
    expect(old.encode, fails);
    final good = _sampleInner(prekey: false, ctLength: _ctLengthFor(false));
    expect(good.encode().length, 512);
    expect(() => Inner.parse(good.encode().sublist(0, 256)), fails);
  });

  test('padding_min_inner_512', () {
    // S13: inner = max(512, (머리 + JSON + 1)을 256 배수로 올린 값).
    for (final prekey in [false, true]) {
      final overhead = innerOverhead(prekey: prekey);
      expect(overhead, prekey ? 250 : 74);
      for (var n = 0; n <= 1200; n++) {
        final json = Uint8List(n)..fillRange(0, n, 0x41);
        final pt = padPlaintext(json, overhead);
        final inner = overhead + pt.length;
        expect(inner % 256, 0, reason: 'n=$n');
        expect(inner, greaterThanOrEqualTo(512), reason: 'n=$n');
        final padLen = pt.length - n;
        expect(padLen, inInclusiveRange(1, 512), reason: 'n=$n');
        // 가장 작은 칸이 아니면 패딩은 예전처럼 256 이하(칸을 쓸데없이 키우지 않음).
        if (inner > 512) expect(padLen, lessThanOrEqualTo(256));
        // 512 칸에 들어갈 수 있으면 반드시 512.
        if (overhead + n + 1 <= 512) expect(inner, 512, reason: 'n=$n');
        expect(unpadPlaintext(pt), json);
      }
      // 경계: 512 칸을 꽉 채우면(0x80 만) 패딩 1바이트, 한 바이트 더 길면 768 칸.
      final one = 512 - overhead - 1;
      expect(padPlaintext(Uint8List(one), overhead).length, one + 1);
      expect(padPlaintext(Uint8List(one + 1), overhead).length + overhead, 768);
      // 빈 JSON 이면 패딩이 가장 길다(512 - overhead).
      expect(padPlaintext(const [], overhead).length, 512 - overhead);
    }
  });

  test('padding_bad_marker_rejected', () {
    final fails = throwsA(
      isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_padding'),
    );
    expect(() => unpadPlaintext([0x41, 0x42, 0x00, 0x00]), fails);
    expect(() => unpadPlaintext([0x41, 0x81, 0x00]), fails);
    expect(() => unpadPlaintext(const []), fails);
    expect(() => unpadPlaintext([0x00, 0x00]), fails);
    expect(unpadPlaintext([0x41, 0x80]), [0x41]);
    expect(unpadPlaintext([0x80, 0x00]), isEmpty);
  });

  test('padding_over_limit_rejected', () {
    // S13: 0x00 이 511개까지는 받고, 512개 이상이면 거부.
    expect(maxPaddingZeros, 511);
    final ok = [0x41, 0x80, ...Uint8List(511)];
    expect(unpadPlaintext(ok), [0x41]);
    final over = [0x41, 0x80, ...Uint8List(512)];
    expect(() => unpadPlaintext(over), throwsA(isA<CryptoFailure>()));
  });

  test('seal_old_329_body_rejected', () async {
    // 옛 형식의 가장 작은 봉투(inner 256 = body 329)는 봉인이 맞아도 풀지 않는다(S13).
    final r = await x25519NewKeyPair();
    final old = await seal(randomBytes(256), r.publicKey);
    expect(old.length, 329);
    await expectLater(
      unseal(old, r),
      throwsA(isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_seal')),
    );
  });
}
