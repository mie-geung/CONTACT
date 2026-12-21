// X3DH 식 시작·hello 서명 테스트 (PROTOCOL 6.2, 7장).

import 'dart:typed_data';

import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:contact/src/crypto/x3dh.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'ratchet_helpers.dart';

final Matcher _zeroDh = throwsA(
  isA<CryptoFailure>().having((e) => e.code, 'code', 'zero_dh'),
);

void main() {
  test('x3dh_both_sides_same_sk', () async {
    final i = await IdentityKeys.generate();
    final r = await IdentityKeys.generate();
    final opk = await x25519NewKeyPair();
    final init = await x3dhInitiate(
      me: i,
      responderSignPub: r.public.signPub,
      responderDhPub: r.public.dhPub,
      responderOpkPub: opk.publicKey,
    );
    final resp = await x3dhRespond(
      me: r,
      opk: opk,
      initiatorSignPub: i.public.signPub,
      initiatorDhPub: i.public.dhPub,
      ekPub: init.ekPub,
    );
    expect(init.secret.sk.equals(resp.sk), isTrue);
    expect(init.secret.ad, resp.ad);
    expect(resp.ad.length, 138);
    expect(resp.ad.sublist(0, 10), 'CONTACT-v1'.codeUnits);
    expect(resp.ad.sublist(10, 42), i.public.signPub);
    expect(resp.ad.sublist(42, 74), i.public.dhPub);
    expect(resp.ad.sublist(74, 106), r.public.signPub);
    expect(resp.ad.sublist(106, 138), r.public.dhPub);

    // 정의대로 계산한 값과 같다(HKDF(0xFF×32 || DH1 || DH2 || DH3, 0×32, "CONTACT-v1 X3DH")).
    final ek = await x25519NewKeyPair();
    final init2 = await x3dhInitiateWithEphemeralForTesting(
      me: i,
      responderSignPub: r.public.signPub,
      responderDhPub: r.public.dhPub,
      responderOpkPub: opk.publicKey,
      ephemeral: ek,
    );
    final dh1 = await x25519(i.dh.privateKey, opk.publicKey);
    final dh2 = await x25519(ek.privateKey, r.public.dhPub);
    final dh3 = await x25519(ek.privateKey, opk.publicKey);
    final expected = await hkdfSha256(
      ikm: [
        ...List<int>.filled(32, 0xFF),
        ...dh1.bytes,
        ...dh2.bytes,
        ...dh3.bytes,
      ],
      salt: Uint8List(32),
      info: 'CONTACT-v1 X3DH'.codeUnits,
      length: 32,
    );
    expect(init2.secret.sk.bytes, expected.bytes);
    // 넘겨준 EK 는 지우지 않는다(복사해서 씀).
    expect(init2.ekPub, ek.publicKey);

    // 다른 opk 로 계산하면 다른 SK.
    final opk2 = await x25519NewKeyPair();
    final wrong = await x3dhRespond(
      me: r,
      opk: opk2,
      initiatorSignPub: i.public.signPub,
      initiatorDhPub: i.public.dhPub,
      ekPub: init.ekPub,
    );
    expect(wrong.sk.equals(init.secret.sk), isFalse);
  });

  test('hello_sig_binds_sender', () async {
    final i = await IdentityKeys.generate();
    final r = await IdentityKeys.generate();
    final mallory = await IdentityKeys.generate();
    final ek = randomBytes(32);
    final opkId = randomBytes(16);
    final sig = await signHello(
      me: i,
      responderSignPub: r.public.signPub,
      ekPub: ek,
      opkId: opkId,
    );
    await verifyHello(
      senderSignPub: i.public.signPub,
      responderSignPub: r.public.signPub,
      senderDhPub: i.public.dhPub,
      ekPub: ek,
      opkId: opkId,
      signature: sig,
    );
    final fails = throwsA(isA<CryptoFailure>());
    // 다른 보낸 사람 열쇠, 다른 dh, 다른 ek, 다른 opk_id, 다른 받는 사람 — 모두 실패.
    await expectLater(
      verifyHello(
        senderSignPub: mallory.public.signPub,
        responderSignPub: r.public.signPub,
        senderDhPub: i.public.dhPub,
        ekPub: ek,
        opkId: opkId,
        signature: sig,
      ),
      fails,
    );
    await expectLater(
      verifyHello(
        senderSignPub: i.public.signPub,
        responderSignPub: r.public.signPub,
        senderDhPub: mallory.public.dhPub,
        ekPub: ek,
        opkId: opkId,
        signature: sig,
      ),
      fails,
    );
    await expectLater(
      verifyHello(
        senderSignPub: i.public.signPub,
        responderSignPub: r.public.signPub,
        senderDhPub: i.public.dhPub,
        ekPub: randomBytes(32),
        opkId: opkId,
        signature: sig,
      ),
      fails,
    );
    await expectLater(
      verifyHello(
        senderSignPub: i.public.signPub,
        responderSignPub: r.public.signPub,
        senderDhPub: i.public.dhPub,
        ekPub: ek,
        opkId: randomBytes(16),
        signature: sig,
      ),
      fails,
    );
    await expectLater(
      verifyHello(
        senderSignPub: i.public.signPub,
        responderSignPub: mallory.public.signPub,
        senderDhPub: i.public.dhPub,
        ekPub: ek,
        opkId: opkId,
        signature: sig,
      ),
      fails,
    );
  });

  test('x3dh_low_order_point_rejected', () async {
    final i = await IdentityKeys.generate();
    final r = await IdentityKeys.generate();
    final opk = await x25519NewKeyPair();
    for (final p in lowOrderPoints) {
      // 카드의 opk_pub 이 작은 부분군 점.
      await expectLater(
        x3dhInitiate(
          me: i,
          responderSignPub: r.public.signPub,
          responderDhPub: r.public.dhPub,
          responderOpkPub: p,
        ),
        _zeroDh,
      );
      // 카드의 dh_pub 이 작은 부분군 점.
      await expectLater(
        x3dhInitiate(
          me: i,
          responderSignPub: r.public.signPub,
          responderDhPub: p,
          responderOpkPub: opk.publicKey,
        ),
        _zeroDh,
      );
      // 받은 ek 가 작은 부분군 점.
      await expectLater(
        x3dhRespond(
          me: r,
          opk: opk,
          initiatorSignPub: i.public.signPub,
          initiatorDhPub: i.public.dhPub,
          ekPub: p,
        ),
        _zeroDh,
      );
      // 받은 I.dh_pub 이 작은 부분군 점.
      await expectLater(
        x3dhRespond(
          me: r,
          opk: opk,
          initiatorSignPub: i.public.signPub,
          initiatorDhPub: p,
          ekPub: randomBytes(32),
        ),
        _zeroDh,
      );
    }
    // ratchet 헤더의 dh_pub 이 작은 부분군 점.
    final (alice, bob) = await makePair();
    final m = await alice.send(ptOf(1), t0);
    await bob.receive(m, t0);
    final before = bob.state.toBytes();
    for (final p in lowOrderPoints) {
      await expectLater(
        ratchetDecrypt(
          bob.state,
          RatchetHeader(dhPub: p, pn: 0, n: 0),
          m.ct,
          bob.ad,
          t0,
        ),
        _zeroDh,
      );
    }
    expect(bob.state.toBytes(), before);
  });
}
