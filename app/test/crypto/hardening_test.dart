// S2 넓은 검정(docs/verification/reports/S2-wide.md) 낮음 문제를 고친 것을 지키는 테스트.
// 각 테스트 위 주석의 번호가 보고서의 문제 번호다.

import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/envelope.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/padding.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:contact/src/crypto/x3dh.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Matcher _failsWith(String code) =>
    throwsA(isA<CryptoFailure>().having((e) => e.code, 'code', code));

const int _validUntil = t0 + 30 * 60 * 1000;

OpkRecord _opk(CardFixture f) => OpkRecord(
  opkId: f.opkId,
  keyPair: f.opk,
  validUntilMs: _validUntil,
  cardTtl: f.card.ttl,
);

/// 작은 위수 점 8개(Go filippo.io/edwards25519 로 [8]P = 항등원 확인한 값).
final List<Uint8List> _smallOrderEd = [
  hex('0100000000000000000000000000000000000000000000000000000000000000'),
  hex('26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05'),
  hex('0000000000000000000000000000000000000000000000000000000000000000'),
  hex('c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a'),
  hex('ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa'),
  hex('0000000000000000000000000000000000000000000000000000000000000080'),
  hex('26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc85'),
];

/// 정규형이 아닌 y(≥ p) 인코딩 몇 개.
final List<Uint8List> _nonCanonicalEd = [
  hex('edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('0100000000000000000000000000000000000000000000000000000000000080'),
];

/// 항등원 열쇠라면 아무 메시지에나 맞는 서명: R = 항등원, S = 0.
final Uint8List _universalSig = Uint8List(64)..[0] = 1;

/// 규칙을 어기는 시작자를 흉내 낸다: hello 대신 아무 payload 를 첫 메시지(n = 0)로 만든다.
/// [initiator] 가 카드 주인 자신이어도 만든다(startSession 은 막으므로 손으로).
Future<Inner> _manualFirstInner({
  required IdentityKeys initiator,
  required CardFixture f,
  required Payload payload,
}) async {
  final init = await x3dhInitiate(
    me: initiator,
    responderSignPub: f.card.signPub,
    responderDhPub: f.card.dhPub,
    responderOpkPub: f.card.opkPub,
  );
  final rs = await ratchetInitInitiator(
    sk: init.secret.sk,
    responderOpkPub: f.card.opkPub,
  );
  final sig = await signHello(
    me: initiator,
    responderSignPub: f.card.signPub,
    ekPub: init.ekPub,
    opkId: f.card.opkId,
  );
  final prekey = PrekeyPart(
    senderSignPub: initiator.public.signPub,
    senderDhPub: initiator.public.dhPub,
    ekPub: init.ekPub,
    opkId: f.card.opkId,
    helloSig: sig,
  );
  final pt = padPlaintext(payload.encode(), innerOverhead(prekey: true));
  final enc = await ratchetEncrypt(rs, pt, init.secret.ad, t0);
  return Inner.parse(
    Inner(
      senderId: initiator.deviceId,
      prekey: prekey,
      header: enc.header,
      ciphertext: enc.ciphertext,
    ).encode(),
  );
}

void main() {
  // 1. 작은 위수·정규형 아닌 Ed25519 공개 열쇠는 서명 확인에 쓰지 않는다.
  test('ed25519_small_order_pubkey_rejected', () async {
    for (final k in [..._smallOrderEd, ..._nonCanonicalEd]) {
      expect(isWeakEd25519PublicKey(k), isTrue, reason: toHex(k));
      for (final msg in [<int>[], 'CONTACT'.codeUnits]) {
        expect(await ed25519Verify(k, msg, _universalSig), isFalse);
      }
    }
    // 보통 열쇠는 약하지 않고 서명 확인도 그대로 된다.
    for (var i = 0; i < 50; i++) {
      final kp = await ed25519NewKeyPair();
      expect(isWeakEd25519PublicKey(kp.publicKey), isFalse);
    }
    final kp = await ed25519NewKeyPair();
    final sig = await ed25519Sign(kp, [1, 2, 3]);
    expect(await ed25519Verify(kp.publicKey, [1, 2, 3], sig), isTrue);

    // 카드: sign_pub 을 항등원으로, 서명을 "만능 서명"으로 바꾼 카드는 거부.
    final f = await makeCard();
    final forged = Uint8List.fromList(f.bytes)
      ..setRange(2, 34, _smallOrderEd[0])
      ..setRange(f.bytes.length - 64, f.bytes.length, _universalSig);
    await expectLater(parseCard(forged), _failsWith('bad_card'));

    // hello: 보낸 이 sign_pub 이 항등원이면 서명 확인 실패.
    await expectLater(
      verifyHello(
        senderSignPub: _smallOrderEd[0],
        responderSignPub: f.card.signPub,
        senderDhPub: randomBytes(32),
        ekPub: randomBytes(32),
        opkId: randomBytes(16),
        signature: _universalSig,
      ),
      _failsWith('bad_signature'),
    );
  });

  // 2. type 0x02 inner 는 sessionReceive 로 열 수 없다(시작 정보 확인을 건너뛰지 못하게).
  test('session_receive_rejects_prekey_inner', () async {
    final i = await IdentityKeys.generate();
    final f = await makeCard();
    final opk = _opk(f);
    final h = await startSession(
      me: i,
      card: f.card,
      hello: hello(ttl: f.card.ttl),
      nowMs: t0,
    );
    final r = await receivePrekey(
      me: f.r,
      inner: await openEnvelope(h.body, f.r),
      opk: opk,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    // I 는 아직 답을 못 받아 두 번째도 type 0x02.
    final second = await sessionSend(
      session: h.session,
      me: i,
      payload: text('둘째'),
      nowMs: t0,
    );
    final inner = await openEnvelope(second.body, f.r);
    expect(inner.prekey, isNotNull);
    await expectLater(
      sessionReceive(session: r.session, inner: inner, nowMs: t0),
      _failsWith('use_receive_prekey'),
    );
    // 시작 정보의 ek 를 바꾼 것은 receivePrekey 가 거부한다(서명 범위).
    final p = inner.prekey!;
    final tampered = Inner(
      senderId: inner.senderId,
      prekey: PrekeyPart(
        senderSignPub: p.senderSignPub,
        senderDhPub: p.senderDhPub,
        ekPub: randomBytes(32),
        opkId: p.opkId,
        helloSig: p.helloSig,
      ),
      header: inner.header,
      ciphertext: inner.ciphertext,
    );
    final used = OpkRecord(
      opkId: f.opkId,
      validUntilMs: _validUntil,
      cardTtl: f.card.ttl,
      usedBySignPub: r.usedBySignPub,
      usedEk: r.usedEk,
    );
    await expectLater(
      receivePrekey(
        me: f.r,
        inner: tampered,
        opk: used,
        envelopeLocalMs: t0,
        nowMs: t0,
        existingSession: r.session,
      ),
      _failsWith('bad_signature'),
    );
    // 바르게 온 것은 receivePrekey 로 열린다.
    final ok = await receivePrekey(
      me: f.r,
      inner: inner,
      opk: used,
      envelopeLocalMs: t0,
      nowMs: t0,
      existingSession: r.session,
    );
    expect((ok.payload as TextPayload).body, '둘째');
  });

  // 4. 테스트 전용 함수(고정 열쇠를 넣는 것)는 앱 코드(lib/)에서 쓰지 않는다.
  test('test_only_crypto_apis_not_used_in_lib', () {
    final uses = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var n = 0; n < lines.length; n++) {
        final line = lines[n];
        if (!line.contains('ForTesting(')) continue;
        // 정의하는 줄만 허용.
        if (RegExp(r'^Future<\w+> \w+ForTesting\(').hasMatch(line)) continue;
        if (line.trimLeft().startsWith('//')) continue;
        uses.add('${f.path}:${n + 1}');
      }
    }
    expect(uses, isEmpty);
  });

  // 6. U+061C 는 금지 문자, 보이지 않는 글자만으로 된 이름은 거부.
  test('name_invisible_only_and_arabic_letter_mark', () {
    expect(canonicalizeName('민\u061C지'), '민지');
    expect(isValidName('민\u061C지'), isFalse);
    for (final n in [
      '\u200B',
      '\u3164',
      '\u115F\u1160',
      '\uFFA0',
      '\u2800',
      '\uFE0F',
      '\u00AD',
      '\u2060\u2063',
      '\u{E0041}',
      'ㅤ', // U+3164 를 글자 그대로
    ]) {
      expect(isValidName(n), isFalse, reason: n.runes.toList().toString());
      // 보내는 쪽 카드에도 넣을 수 없다(정리해도 보이는 글자가 없음).
      expect(isValidName(canonicalizeName(n)), isFalse);
    }
    // 보이는 글자와 섞인 것은 그대로 받는다(이모지 ZWJ·변형 선택자, 페르시아어 ZWNJ).
    for (final n in ['👨\u200D👩\u200D👧', '❤\uFE0F', 'می\u200Cخواهم', '민 지']) {
      expect(isValidName(n), isTrue, reason: n);
    }
  });

  // 7. 자기 자신과는 연결하지 않는다.
  test('self_connection_rejected', () async {
    final me = await IdentityKeys.generate();
    final f = await makeCard(r: me);
    await expectLater(
      startSession(
        me: me,
        card: f.card,
        hello: hello(ttl: f.card.ttl),
        nowMs: t0,
      ),
      _failsWith('self'),
    );
    // 손으로 만든 내 시작 봉투도 받는 쪽에서 거부.
    final inner = await _manualFirstInner(
      initiator: me,
      f: f,
      payload: hello(ttl: f.card.ttl),
    );
    await expectLater(
      receivePrekey(
        me: me,
        inner: inner,
        opk: _opk(f),
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('self'),
    );
  });

  // 8. hello 보다 먼저 온 뒷 메시지는 too_early(나중에 다시), n = 0 인데 hello 아님은 not_hello(버림).
  test('prekey_out_of_order_before_hello_retried', () async {
    final i = await IdentityKeys.generate();
    final f = await makeCard();
    final opk = _opk(f);
    final h = await startSession(
      me: i,
      card: f.card,
      hello: hello(ttl: f.card.ttl),
      nowMs: t0,
    );
    final t = await sessionSend(
      session: h.session,
      me: i,
      payload: text('먼저 도착'),
      nowMs: t0,
    );
    final early = await openEnvelope(t.body, f.r);
    try {
      await receivePrekey(
        me: f.r,
        inner: early,
        opk: opk,
        envelopeLocalMs: t0,
        nowMs: t0,
      );
      fail('too_early 여야 함');
    } on CryptoFailure catch (e) {
      expect(e.code, 'too_early');
      expect(e.retryLater, isTrue);
    }
    // hello 가 오면 세션이 생기고, 남겨 둔 봉투를 다시 처리하면 열린다(잃지 않음).
    final r = await receivePrekey(
      me: f.r,
      inner: await openEnvelope(h.body, f.r),
      opk: opk,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final again = await receivePrekey(
      me: f.r,
      inner: early,
      opk: OpkRecord(
        opkId: f.opkId,
        validUntilMs: _validUntil,
        cardTtl: f.card.ttl,
        usedBySignPub: r.usedBySignPub,
        usedEk: r.usedEk,
      ),
      envelopeLocalMs: t0,
      nowMs: t0,
      existingSession: r.session,
    );
    expect((again.payload as TextPayload).body, '먼저 도착');

    // 첫 메시지(n = 0)가 hello 가 아니면 다시 해도 소용없으므로 not_hello(버리고 ack).
    final f2 = await makeCard();
    final bad = await _manualFirstInner(
      initiator: i,
      f: f2,
      payload: text('hello 아님'),
    );
    try {
      await receivePrekey(
        me: f2.r,
        inner: bad,
        opk: _opk(f2),
        envelopeLocalMs: t0,
        nowMs: t0,
      );
      fail('not_hello 여야 함');
    } on CryptoFailure catch (e) {
      expect(e.code, 'not_hello');
      expect(e.retryLater, isFalse);
    }
    // 다른 실패는 모두 retryLater 가 아니다.
    expect(const CryptoFailure('bad_tag').retryLater, isFalse);
  });

  // 10. 저장 상태의 서로 맞지 않는 값은 거부.
  test('ratchet_state_inconsistent_rejected', () async {
    final i = await IdentityKeys.generate();
    final f = await makeCard();
    final h = await startSession(
      me: i,
      card: f.card,
      hello: hello(ttl: f.card.ttl),
      nowMs: t0,
    );
    final r = await receivePrekey(
      me: f.r,
      inner: await openEnvelope(h.body, f.r),
      opk: _opk(f),
      envelopeLocalMs: t0,
      nowMs: t0,
    );

    // 바른 상태는 그대로 되살아난다.
    final iBytes = h.session.toBytes();
    final rBytes = r.session.toBytes();
    expect((await restoreSession(iBytes)).toBytes(), iBytes);
    expect((await restoreSession(rBytes)).toBytes(), rBytes);

    // R 의 처음 ratchet 상태(flags 0): 2 + 64 + rk 32 + 12 + 2 바이트.
    final fresh = ratchetInitResponder(
      sk: SecretBytes(randomBytes(32)),
      opk: f.opk,
    );
    final fb = fresh.toBytes();
    expect(fb[1], 0);
    expect(RatchetState.fromBytes(fb).toBytes(), fb);
    // CKr 만 있음(flags 4) / DHr 만 있음(flags 1): 길이를 맞춰 넣어도 거부.
    for (final flags in [1, 2, 4, 5, 6]) {
      final extra = [1, 2, 4].where((b) => flags & b != 0).length * 32;
      final bad = Uint8List(fb.length + extra)
        ..setAll(0, fb)
        ..[1] = flags;
      expect(
        () => RatchetState.fromBytes(bad),
        throwsA(isA<CryptoFailure>()),
        reason: 'flags $flags',
      );
    }
    // 체인이 없는데 번호가 있음.
    final withNs = Uint8List.fromList(fb)..[2 + 64 + 32 + 3] = 1;
    expect(() => RatchetState.fromBytes(withNs), throwsA(isA<CryptoFailure>()));

    // DHs 공개 열쇠가 비밀 열쇠와 다름: 구조는 맞아 fromBytes 는 되지만 restore 는 거부.
    final rs = r.session.ratchet.toBytes();
    final wrongPub = Uint8List.fromList(rs)..[2 + 32] ^= 1;
    expect(RatchetState.fromBytes(wrongPub), isA<RatchetState>());
    await expectLater(restoreRatchetState(wrongPub), _failsWith('bad_state'));
    expect((await restoreRatchetState(rs)).toBytes(), rs);

    // 세션 AD 앞머리가 틀림.
    final badPrefix = Uint8List.fromList(iBytes)..[2] ^= 1;
    expect(() => Session.fromBytes(badPrefix), throwsA(isA<CryptoFailure>()));
    // 시작자 device_id 가 AD 의 시작자 sign_pub 과 맞지 않음.
    final badId = Uint8List.fromList(rBytes)..[2 + 138] ^= 1;
    expect(Session.fromBytes(badId), isA<Session>());
    await expectLater(restoreSession(badId), _failsWith('bad_state'));
    // 기다리는 시작 정보의 보낸 이 열쇠가 AD 의 시작자 열쇠와 다름.
    expect(iBytes[1] & 2, 2);
    final badPrekey = Uint8List.fromList(iBytes)..[2 + 138 + 16] ^= 1;
    expect(() => Session.fromBytes(badPrekey), throwsA(isA<CryptoFailure>()));
    // ratchet DHs 가 틀린 세션도 restoreSession 이 거부.
    final sLen = rBytes.length - rs.length;
    final badSessionDhs = Uint8List.fromList(rBytes)..[sLen + 2 + 32] ^= 1;
    await expectLater(restoreSession(badSessionDhs), _failsWith('bad_state'));
  });

  // 11. 실패 경로(0 결과)에서도 오류가 그대로 나고 넘겨준 열쇠는 건드리지 않는다.
  //     (중간 비밀을 지우는 것 자체는 메모리라 테스트로 볼 수 없어 코드 검토로 확인한다.)
  test('x3dh_and_ratchet_init_failure_paths', () async {
    final i = await IdentityKeys.generate();
    final good = await x25519NewKeyPair();
    final ek = await x25519NewKeyPair();
    final ekBefore = Uint8List.fromList(ek.privateKey.bytes);
    for (final p in lowOrderPoints) {
      // DH1 은 성공, DH2 에서 실패.
      await expectLater(
        x3dhInitiateWithEphemeralForTesting(
          me: i,
          responderSignPub: randomBytes(32),
          responderDhPub: p,
          responderOpkPub: good.publicKey,
          ephemeral: ek,
        ),
        _failsWith('zero_dh'),
      );
      // R 쪽: DH1 성공, DH2 에서 실패.
      await expectLater(
        x3dhRespond(
          me: i,
          opk: good,
          initiatorSignPub: randomBytes(32),
          initiatorDhPub: (await x25519NewKeyPair()).publicKey,
          ekPub: p,
        ),
        _failsWith('zero_dh'),
      );
      await expectLater(
        ratchetInitInitiator(
          sk: SecretBytes(randomBytes(32)),
          responderOpkPub: p,
        ),
        _failsWith('zero_dh'),
      );
    }
    expect(ek.privateKey.bytes, ekBefore);
  });

  // 12. 같은 시작자의 보내기 후보 세션이 둘이면 고르지 않는다(두 기기가 다르게 고를 수 있음).
  test('choose_send_session_rejects_same_initiator_twice', () async {
    final i = await IdentityKeys.generate();
    final r = await IdentityKeys.generate();
    final c1 = await makeCard(r: r);
    final c2 = await makeCard(r: r);
    final s1 = await startSession(
      me: i,
      card: c1.card,
      hello: hello(ttl: c1.card.ttl),
      nowMs: t0,
    );
    final s2 = await startSession(
      me: i,
      card: c2.card,
      hello: hello(ttl: c2.card.ttl),
      nowMs: t0,
    );
    expect(
      () => chooseSendSession([s1.session, s2.session]),
      throwsArgumentError,
    );
    expect(chooseSendSession([s1.session]), same(s1.session));
  });
}
