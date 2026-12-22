// 세션(고수준 보내기·받기)·R 쪽 prekey 판정·동시 연결·안전 번호 테스트.

import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/envelope.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/safety_number.dart';
import 'package:contact/src/crypto/seal.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Matcher _failsWith([String? code]) => throwsA(
  code == null
      ? isA<CryptoFailure>()
      : isA<CryptoFailure>().having((e) => e.code, 'code', code),
);

const int _validUntil = t0 + 30 * 60 * 1000;

/// I 가 R 의 카드를 읽고 hello 를 보낸 상황.
class _Start {
  _Start(this.i, this.f, this.opkRecord, this.iSession, this.helloBody);

  final IdentityKeys i;
  final CardFixture f;
  final OpkRecord opkRecord;
  Session iSession;
  final Uint8List helloBody;

  IdentityKeys get r => f.r;
}

Future<_Start> _start({IdentityKeys? i, CardFixture? card}) async {
  final me = i ?? await IdentityKeys.generate();
  final f = card ?? await makeCard();
  final sent = await startSession(
    me: me,
    card: f.card,
    hello: hello(ttl: f.card.ttl),
    nowMs: t0,
  );
  return _Start(
    me,
    f,
    OpkRecord(
      opkId: f.opkId,
      keyPair: f.opk,
      validUntilMs: _validUntil,
      cardTtl: f.card.ttl,
    ),
    sent.session,
    sent.body,
  );
}

// 쓰인 opk: 비밀 열쇠는 지웠다(null).
OpkRecord _used(OpkRecord o, List<int> signPub, List<int> ek) => OpkRecord(
  opkId: o.opkId,
  validUntilMs: o.validUntilMs,
  cardTtl: o.cardTtl,
  usedBySignPub: signPub,
  usedEk: ek,
);

void main() {
  test('session_initiator_sends_prekey_until_reply', () async {
    final s = await _start();
    expect(s.iSession.awaitingReply, isTrue);
    // hello 는 type 0x02, n = 0.
    final first = await openEnvelope(s.helloBody, s.r);
    expect(first.type, innerTypePrekey);
    expect(first.header.n, 0);
    expect(first.senderId, s.i.deviceId);
    // 답을 받기 전 두 번째 메시지도 type 0x02(같은 ek·opk).
    final second = await sessionSend(
      session: s.iSession,
      me: s.i,
      payload: text('둘째'),
      nowMs: t0,
    );
    s.iSession = second.session;
    final secondInner = await openEnvelope(second.body, s.r);
    expect(secondInner.type, innerTypePrekey);
    expect(secondInner.prekey!.encode(), first.prekey!.encode());

    // R: hello 로 세션 생성.
    final got = await receivePrekey(
      me: s.r,
      inner: first,
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    expect(got.isNewSession, isTrue);
    expect(got.payload, isA<HelloPayload>());
    expect(got.usedBySignPub, s.i.public.signPub);
    expect(got.usedEk, first.prekey!.ekPub);
    var rSession = got.session;
    expect(rSession.isInitiator, isFalse);
    expect(rSession.peerSignPub, s.i.public.signPub);
    expect(rSession.initiatorDeviceId, s.i.deviceId);

    // R 의 답(type 0x01).
    final reply = await sessionSend(
      session: rSession,
      me: s.r,
      payload: text('안녕'),
      nowMs: t0,
    );
    rSession = reply.session;
    final replyInner = await openEnvelope(reply.body, s.i);
    expect(replyInner.type, innerTypeNormal);
    final recv = await sessionReceive(
      session: s.iSession,
      inner: replyInner,
      nowMs: t0,
    );
    expect((recv.payload as TextPayload).body, '안녕');
    s.iSession = recv.session;
    expect(s.iSession.awaitingReply, isFalse);

    // 그 뒤로는 type 0x01.
    final third = await sessionSend(
      session: s.iSession,
      me: s.i,
      payload: text('셋째'),
      nowMs: t0,
    );
    final thirdInner = await openEnvelope(third.body, s.r);
    expect(thirdInner.type, innerTypeNormal);
    final r3 = await sessionReceive(
      session: rSession,
      inner: thirdInner,
      nowMs: t0,
    );
    expect((r3.payload as TextPayload).body, '셋째');
    // 앞서 보낸 type 0x02 둘째 메시지도 R 이 늦게 받아 열 수 있다(같은 시작 재사용).
    final late = await receivePrekey(
      me: s.r,
      inner: secondInner,
      opk: _used(s.opkRecord, got.usedBySignPub, got.usedEk),
      envelopeLocalMs: t0,
      nowMs: t0,
      existingSession: r3.session,
    );
    expect((late.payload as TextPayload).body, '둘째');

    // 세션 직렬화 왕복(답을 기다리는 시작자 상태 포함).
    final waiting = (await _start()).iSession;
    final back = Session.fromBytes(waiting.toBytes());
    expect(back.toBytes(), waiting.toBytes());
    expect(back.awaitingReply, isTrue);
    expect(Session.fromBytes(rSession.toBytes()).toBytes(), rSession.toBytes());
    expect(
      () => Session.fromBytes([2, ...rSession.toBytes().skip(1)]),
      _failsWith('bad_state'),
    );
    expect(
      () => Session.fromBytes(rSession.toBytes().sublist(0, 100)),
      _failsWith('bad_state'),
    );
  });

  test('inner_length_multiple_of_256_end_to_end', () async {
    final s = await _start();
    final first = await unseal(s.helloBody, s.r.dh);
    expect(first.length % 256, 0);
    expect(first.length, greaterThanOrEqualTo(512));
    for (final n in [1, 100, 177, 178, 300, 4000]) {
      final sent = await sessionSend(
        session: s.iSession,
        me: s.i,
        payload: text('가' * n),
        nowMs: t0,
      );
      final inner = await unseal(sent.body, s.r.dh);
      expect(inner.length % 256, 0, reason: 'n=$n');
      expect(inner.length, greaterThanOrEqualTo(512), reason: 'n=$n');
    }
  });

  // S13: 모든 종류의 짧은 봉투는 type 0x01·0x02 모두 가장 작은 칸(body 585)에 들어간다.
  test('all_envelope_kinds_same_min_size', () async {
    final s = await _start();
    expect(s.helloBody.length, 585, reason: 'hello');
    // R 이 hello 로 세션을 만든다(R 은 0x01 로 보냄).
    final got = await receivePrekey(
      me: s.r,
      inner: await openEnvelope(s.helloBody, s.r),
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final req = newMsgId();
    List<Payload> kinds() => [
      text('a'),
      DeletePayload(
        id: newMsgId(),
        at: t0,
        ttl: 86400,
        ep: 0,
        targets: [newMsgId()],
      ),
      TimerRequestPayload(
        id: req,
        at: t0,
        ttl: 86400,
        ep: 0,
        req: req,
        to: 3600,
      ),
      TimerAcceptPayload(
        id: newMsgId(),
        at: t0,
        ttl: 86400,
        ep: 1,
        req: req,
        to: 3600,
      ),
      TimerDeclinePayload(id: newMsgId(), at: t0, ttl: 86400, ep: 0, req: req),
      TimerCancelPayload(id: newMsgId(), at: t0, ttl: 86400, ep: 0, req: req),
      ScreenshotPayload(id: newMsgId(), at: t0, ttl: 86400, ep: 0),
      ProfilePayload(id: newMsgId(), at: t0, ttl: 86400, ep: 0, name: '민지'),
      PhotoPayload(
        id: newMsgId(),
        at: t0,
        ttl: 86400,
        ep: 0,
        blob: newMsgId(),
        key: b64uEncode(randomBytes(32)),
        sha256: b64uEncode(randomBytes(32)),
        size: 123456,
        w: 1080,
        h: 1440,
      ),
    ];
    // 시작자(답 받기 전 → type 0x02): 시작 정보(176바이트)가 붙어도 모두 585.
    var iSession = s.iSession;
    for (final p in kinds()) {
      final sent = await sessionSend(
        session: iSession,
        me: s.i,
        payload: p,
        nowMs: t0,
      );
      iSession = sent.session;
      expect((await openEnvelope(sent.body, s.r)).type, innerTypePrekey);
      expect(sent.body.length, 585, reason: '0x02 ${p.type}');
    }
    // 받는 쪽(type 0x01): 모두 585.
    var rSession = got.session;
    for (final p in kinds()) {
      final sent = await sessionSend(
        session: rSession,
        me: s.r,
        payload: p,
        nowMs: t0,
      );
      rSession = sent.session;
      expect((await openEnvelope(sent.body, s.i)).type, innerTypeNormal);
      expect(sent.body.length, 585, reason: '0x01 ${p.type}');
    }
  });

  // S13: 서버가 봉투 크기만으로 연결 시작(type 0x02)을 가려낼 수 없다.
  test('pairing_indistinguishable_by_size', () async {
    // type 0x01 text 로 나올 수 있는 봉투 크기들(글 길이를 바꿔 가며).
    final s = await _start();
    final got = await receivePrekey(
      me: s.r,
      inner: await openEnvelope(s.helloBody, s.r),
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    var rSession = got.session;
    final normalSizes = <int>{};
    for (final n in [1, 50, 100, 200, 300, 500, 700]) {
      final sent = await sessionSend(
        session: rSession,
        me: s.r,
        payload: text('a' * n, ttl: 604800),
        nowMs: t0,
      );
      rSession = sent.session;
      normalSizes.add(sent.body.length);
    }
    expect(normalSizes.reduce((a, b) => a < b ? a : b), 585);
    // 가장 작은 0x01 봉투와 짧은 이름의 hello 봉투는 같은 크기.
    expect(s.helloBody.length, 585);
    // 이름 규칙의 가장 짧은 이름·가장 긴 이름(30글자·UTF-8 120바이트), 가장 긴 ttl.
    for (final name in ['A', '가' * 30, '😀' * 30, '"' * 30]) {
      for (final ttl in [3600, 604800]) {
        final f = await makeCard(ttl: ttl);
        final sent = await startSession(
          me: await IdentityKeys.generate(),
          card: f.card,
          hello: hello(ttl: ttl, name: name),
          nowMs: t0,
        );
        expect(
          normalSizes,
          contains(sent.body.length),
          reason: 'hello name=${name.runes.length}자 ttl=$ttl',
        );
        expect(sent.body.length, lessThanOrEqualTo(841));
      }
    }
  });

  // S13 넓은 검정 1번: 이름 길이(UTF-8 1~120바이트)마다 hello 봉투는 585 또는 841 칸뿐이고,
  // 841 칸으로 넘어가는 곳은 PROTOCOL 7장에 적은 대로 이름 110바이트(ttl 7일)다.
  test('hello_size_buckets_by_name_bytes', () async {
    // b 바이트 이름: 4바이트 글자로 채우고 남는 1~3바이트는 한 글자로(30 코드 포인트 안).
    String nameOf(int b) => '😀' * (b ~/ 4) + const ['', 'A', 'é', '가'][b % 4];
    final me = await IdentityKeys.generate();
    for (final ttl in [3600, 604800]) {
      final f = await makeCard(ttl: ttl);
      for (var b = 1; b <= maxNameBytes; b++) {
        final name = nameOf(b);
        expect(isValidName(name), isTrue, reason: 'b=$b');
        final sent = await startSession(
          me: me,
          card: f.card,
          hello: hello(ttl: ttl, name: name),
          nowMs: t0,
        );
        expect([585, 841], contains(sent.body.length), reason: 'b=$b');
        if (ttl == 604800) {
          expect(sent.body.length, b < 110 ? 585 : 841, reason: 'b=$b');
        }
      }
    }
  });

  test('hello_wrong_device_id_rejected', () async {
    final s = await _start();
    final inner = await openEnvelope(s.helloBody, s.r);
    final forged = Inner(
      senderId: randomBytes(16),
      prekey: inner.prekey,
      header: inner.header,
      ciphertext: inner.ciphertext,
    );
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: forged,
        opk: s.opkRecord,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('wrong_sender'),
    );
    // hello 서명이 다른 사람 것.
    final mallory = await IdentityKeys.generate();
    final p = inner.prekey!;
    final swapped = Inner(
      senderId: mallory.deviceId,
      prekey: PrekeyPart(
        senderSignPub: mallory.public.signPub,
        senderDhPub: p.senderDhPub,
        ekPub: p.ekPub,
        opkId: p.opkId,
        helloSig: p.helloSig,
      ),
      header: inner.header,
      ciphertext: inner.ciphertext,
    );
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: swapped,
        opk: s.opkRecord,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('bad_signature'),
    );
    // 모르는 opk.
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: inner,
        opk: null,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('unknown_opk'),
    );
    // 아직 안 쓰인 opk 인데 비밀 열쇠가 없음(지워짐) → 모르는 opk 로 다룸.
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: inner,
        opk: OpkRecord(
          opkId: s.opkRecord.opkId,
          validUntilMs: _validUntil,
          cardTtl: s.opkRecord.cardTtl,
        ),
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('unknown_opk'),
    );
    // 보통 세션에서 sender_id 가 상대가 아님.
    final got = await receivePrekey(
      me: s.r,
      inner: inner,
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final reply = await sessionSend(
      session: got.session,
      me: s.r,
      payload: text('a'),
      nowMs: t0,
    );
    final rInner = await openEnvelope(reply.body, s.i);
    await expectLater(
      sessionReceive(
        session: s.iSession,
        inner: Inner(
          senderId: mallory.deviceId,
          prekey: null,
          header: rInner.header,
          ciphertext: rInner.ciphertext,
        ),
        nowMs: t0,
      ),
      _failsWith('wrong_sender'),
    );
  });

  test('prekey_opk_expired_rejected', () async {
    final s = await _start();
    final inner = await openEnvelope(s.helloBody, s.r);
    // 봉투의 server_ts − offset 이 유효 기한보다 늦으면 거부.
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: inner,
        opk: s.opkRecord,
        envelopeLocalMs: _validUntil + 1,
        nowMs: t0,
      ),
      _failsWith('opk_expired'),
    );
    // 기한과 같으면 받음 — 처리 시각(now)이 며칠 뒤여도 서버가 받은 시각으로 판단.
    final ok = await receivePrekey(
      me: s.r,
      inner: inner,
      opk: s.opkRecord,
      envelopeLocalMs: _validUntil,
      nowMs: t0 + 3 * 24 * 60 * 60 * 1000,
    );
    expect(ok.isNewSession, isTrue);
  });

  test('prekey_opk_used_by_other_rejected', () async {
    final s = await _start();
    final inner = await openEnvelope(s.helloBody, s.r);
    final first = await receivePrekey(
      me: s.r,
      inner: inner,
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final used = _used(s.opkRecord, first.usedBySignPub, first.usedEk);
    // 다른 사람이 같은 카드를 읽고 보냄 → 버림.
    final other = await _start(card: s.f);
    final otherInner = await openEnvelope(other.helloBody, s.r);
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: otherInner,
        opk: used,
        envelopeLocalMs: t0,
        nowMs: t0,
        existingSession: first.session,
      ),
      _failsWith('opk_used'),
    );
    // 같은 사람이지만 다른 ek(다시 시작) → 버림.
    final again = await _start(i: s.i, card: s.f);
    final againInner = await openEnvelope(again.helloBody, s.r);
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: againInner,
        opk: used,
        envelopeLocalMs: t0,
        nowMs: t0,
        existingSession: first.session,
      ),
      _failsWith('opk_used'),
    );
  });

  test('prekey_same_sender_ek_reuses_session', () async {
    final s = await _start();
    final m2 = await sessionSend(
      session: s.iSession,
      me: s.i,
      payload: text('두 번째'),
      nowMs: t0,
    );
    final m3 = await sessionSend(
      session: m2.session,
      me: s.i,
      payload: text('세 번째'),
      nowMs: t0,
    );
    final hInner = await openEnvelope(s.helloBody, s.r);
    final first = await receivePrekey(
      me: s.r,
      inner: hInner,
      opk: s.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final used = _used(s.opkRecord, first.usedBySignPub, first.usedEk);
    // 순서가 바뀌어 와도 같은 세션으로 열린다.
    final r3 = await receivePrekey(
      me: s.r,
      inner: await openEnvelope(m3.body, s.r),
      opk: used,
      envelopeLocalMs: t0,
      nowMs: t0,
      existingSession: first.session,
    );
    expect(r3.isNewSession, isFalse);
    expect((r3.payload as TextPayload).body, '세 번째');
    final r2 = await receivePrekey(
      me: s.r,
      inner: await openEnvelope(m2.body, s.r),
      opk: used,
      envelopeLocalMs: t0,
      nowMs: t0,
      existingSession: r3.session,
    );
    expect((r2.payload as TextPayload).body, '두 번째');
    // 세션 없이 오면 거부. hello 가 다시 오면(같은 봉투) 이미 쓴 번호라 실패.
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: await openEnvelope(m2.body, s.r),
        opk: used,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('opk_used'),
    );
    await expectLater(
      receivePrekey(
        me: s.r,
        inner: hInner,
        opk: used,
        envelopeLocalMs: t0,
        nowMs: t0,
        existingSession: r2.session,
      ),
      _failsWith(),
    );
  });

  test('prekey_first_payload_not_hello_rejected', () async {
    final i = await IdentityKeys.generate();
    final f = await makeCard();
    final opk = OpkRecord(
      opkId: f.opkId,
      keyPair: f.opk,
      validUntilMs: _validUntil,
      cardTtl: f.card.ttl,
    );
    // hello 자리에 text 를 보내는 시작자(규칙을 어긴 상대).
    final h = await startSession(
      me: i,
      card: f.card,
      hello: hello(ttl: f.card.ttl),
      nowMs: t0,
    );
    final t = await sessionSend(
      session: h.session,
      me: i,
      payload: text('hello 아님'),
      nowMs: t0,
    );
    final tInner = await openEnvelope(t.body, f.r);
    // hello(n = 0)가 오기 전에 text(n = 1)가 먼저 와도 세션을 만들지 않는다.
    // 진짜 뒷 메시지이므로 버리지 않고 나중에 다시 처리하라고 알린다(too_early, 7장 2).
    await expectLater(
      receivePrekey(
        me: f.r,
        inner: tInner,
        opk: opk,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      throwsA(
        isA<CryptoFailure>()
            .having((e) => e.code, 'code', 'too_early')
            .having((e) => e.retryLater, 'retryLater', isTrue),
      ),
    );
    // opk 는 그대로 쓸 수 있다(상태를 바꾸지 않았으므로 hello 가 오면 연결).
    final ok = await receivePrekey(
      me: f.r,
      inner: await openEnvelope(h.body, f.r),
      opk: opk,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    expect(ok.payload, isA<HelloPayload>());
    // hello 의 ttl 이 카드 ttl 과 다르면 보내는 쪽에서부터 막는다.
    await expectLater(
      startSession(me: i, card: f.card, hello: hello(ttl: 3600), nowMs: t0),
      _failsWith('bad_payload'),
    );
    // 받는 쪽도: 카드 ttl 기록과 다르면 거부.
    final wrongTtl = OpkRecord(
      opkId: f.opkId,
      keyPair: f.opk,
      validUntilMs: _validUntil,
      cardTtl: 3600,
    );
    await expectLater(
      receivePrekey(
        me: f.r,
        inner: await openEnvelope(h.body, f.r),
        opk: wrongTtl,
        envelopeLocalMs: t0,
        nowMs: t0,
      ),
      _failsWith('not_hello'),
    );
  });

  test('session_duplicate_tiebreak', () async {
    // 서로 동시에 카드를 읽음: A→B 세션과 B→A 세션.
    final a = await IdentityKeys.generate();
    final b = await IdentityKeys.generate();
    final aCard = await makeCard(r: a);
    final bCard = await makeCard(r: b);
    final ab = await _start(i: a, card: bCard); // A 가 시작자
    final ba = await _start(i: b, card: aCard); // B 가 시작자
    // A 쪽: B 의 hello 를 받음 → simultaneous.
    final relA = classifyHello(
      senderSignPub: b.public.signPub,
      senderDhPub: b.public.dhPub,
      friendSignPub: b.public.signPub,
      friendDhPub: b.public.dhPub,
      currentSession: ab.iSession,
    );
    expect(relA, HelloRelation.simultaneous);
    final aGot = await receivePrekey(
      me: a,
      inner: await openEnvelope(ba.helloBody, a),
      opk: ba.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    final bGot = await receivePrekey(
      me: b,
      inner: await openEnvelope(ab.helloBody, b),
      opk: ab.opkRecord,
      envelopeLocalMs: t0,
      nowMs: t0,
    );
    // 두 기기가 같은 세션(작은 시작자 ID)을 고른다.
    final aPick = chooseSendSession([ab.iSession, aGot.session]);
    final bPick = chooseSendSession([ba.iSession, bGot.session]);
    final smaller = compareBytes(a.deviceId, b.deviceId) < 0 ? a : b;
    expect(aPick.initiatorDeviceId, smaller.deviceId);
    expect(bPick.initiatorDeviceId, smaller.deviceId);
    expect(aPick.ad, bPick.ad);
    // 순서를 바꿔 넣어도 같다.
    expect(
      chooseSendSession([aGot.session, ab.iSession]).initiatorDeviceId,
      smaller.deviceId,
    );
    // 고른 세션으로 실제로 주고받을 수 있다(시작자 쪽이 먼저 답을 받아야 하면 받는 쪽이 보냄).
    final (sender, senderSession, receiver, receiverSession) = aPick.isInitiator
        ? (b, bPick, a, aPick)
        : (a, aPick, b, bPick);
    final sent = await sessionSend(
      session: senderSession,
      me: sender,
      payload: text('같은 세션'),
      nowMs: t0,
    );
    final got = await sessionReceive(
      session: receiverSession,
      inner: await openEnvelope(sent.body, receiver),
      nowMs: t0,
    );
    expect((got.payload as TextPayload).body, '같은 세션');

    // 재연결·새 친구·신분 불일치.
    expect(
      classifyHello(
        senderSignPub: b.public.signPub,
        senderDhPub: b.public.dhPub,
      ),
      HelloRelation.newFriend,
    );
    expect(
      classifyHello(
        senderSignPub: b.public.signPub,
        senderDhPub: b.public.dhPub,
        friendSignPub: b.public.signPub,
        friendDhPub: b.public.dhPub,
        currentSession: got.session,
      ),
      HelloRelation.reconnect,
    );
    expect(
      classifyHello(
        senderSignPub: b.public.signPub,
        senderDhPub: a.public.dhPub,
        friendSignPub: b.public.signPub,
        friendDhPub: b.public.dhPub,
      ),
      HelloRelation.identityMismatch,
    );
    expect(() => chooseSendSession(const []), throwsArgumentError);
  });

  test('safety_number_symmetric_60_digits', () async {
    final a = await IdentityKeys.generate();
    final b = await IdentityKeys.generate();
    final ab = await safetyNumber(a.public, b.public);
    final ba = await safetyNumber(b.public, a.public);
    expect(ab, ba);
    expect(ab.length, 60);
    expect(RegExp(r'^[0-9]{60}$').hasMatch(ab), isTrue);
    final groups = safetyNumberGroups(ab);
    expect(groups.length, 12);
    expect(groups.every((g) => g.length == 5), isTrue);
    // 작은 device_id 의 30자리가 앞.
    final c = await IdentityKeys.generate();
    final ac = await safetyNumber(a.public, c.public);
    final aFirst = compareBytes(a.deviceId, b.deviceId) < 0;
    final aHalf = aFirst ? ab.substring(0, 30) : ab.substring(30);
    final aFirstC = compareBytes(a.deviceId, c.deviceId) < 0;
    expect(aFirstC ? ac.substring(0, 30) : ac.substring(30), aHalf);
    // 한 열쇠만 달라도 번호가 바뀐다(중간자 탐지).
    final m = await IdentityKeys.generate();
    final fake = await PublicIdentity.of(b.public.signPub, m.public.dhPub);
    expect(await safetyNumber(a.public, fake), isNot(ab));
    // 정의대로 계산(fp 앞 5바이트 → u40 mod 100000).
    final fp = await sha256([
      ...'CONTACT-v1 safety'.codeUnits,
      ...a.public.signPub,
      ...a.public.dhPub,
    ]);
    var v = 0;
    for (var j = 0; j < 5; j++) {
      v = v * 256 + fp[j];
    }
    expect(aHalf.substring(0, 5), (v % 100000).toString().padLeft(5, '0'));
    expect(b64uEncode(a.deviceId).length, 22);
  });
}
