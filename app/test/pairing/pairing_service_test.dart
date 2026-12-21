// 친구 연결(S5) 단위 시험: 실제 저장소 두 벌 + 가짜 서버. 카드·초대·hello·받기 규칙(PROTOCOL 5·6.2·7·8장).

import 'dart:convert';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/envelope.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:contact/src/crypto/seal.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/net/envelope_receiver.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';
import 'pairing_helpers.dart';

void main() {
  late FakeNet net;

  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  Future<ContactCard> freshCard(Device reader, String text) async {
    final c = await reader.backend.check(text);
    expect(c, isA<CardFresh>());
    return (c as CardFresh).card;
  }

  test('pairing_service_qr_flow', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    expect(qr.text, startsWith('$testWeb/i/#'));
    expect(await a.boot.storage.opks.count(), 1);
    // b 가 a 의 QR 을 찍고 연결: 친구·방 생기고 hello 가 a 의 편지함으로.
    final card = await freshCard(b, qr.text);
    expect(card.kind, CardKind.qr);
    final changes = <RoomChange>[];
    final sub = a.backend.changes.listen(changes.add);
    final roomB = await b.backend.connect(card);
    expect((await b.backend.room(roomB))!.name, 'Alex');
    expect(a.inbox(), 1);
    expect(await b.boot.storage.outbox.all(), isEmpty);
    // a 가 가져오면 방이 생기고, 화면 4 가 알아챌 수 있게 opk ID 가 알림에 실린다.
    expect(await a.fetch(), 1);
    await Future<void>.delayed(Duration.zero);
    final rooms = await a.backend.rooms();
    expect(rooms.single.name, '민지');
    expect(rooms.single.ttl, 86400);
    expect(changes.single.opkId, qr.opkId);
    expect(changes.single.connected, isTrue);
    expect(a.inbox(), 0, reason: 'ack 됨');
    await sub.cancel();
  });

  test(
    'pairing_service_invite_flow + invite_claim_second_person_fails',
    () async {
      final a = await Device.create(net, 'Alex');
      final b = await Device.create(net, '민지');
      final c = await Device.create(net, 'Chris');
      final link = await a.backend.createInviteLink();
      expect(net.server.liveInvites, 1);
      final card = await freshCard(b, link);
      expect(card.kind, CardKind.invite);
      await b.backend.connect(card);
      expect(net.server.liveInvites, 0, reason: 'claim 으로 지워짐');
      await a.fetch();
      expect((await a.backend.rooms()).single.name, '민지');
      // 같은 링크를 다른 사람이 쓰면 claim 404 → linkUsed, 아무것도 생기지 않음.
      final card2 = await freshCard(c, link);
      await expectLater(
        c.backend.connect(card2),
        throwsA(
          isA<PairingException>().having(
            (e) => e.error,
            'error',
            PairingError.linkUsed,
          ),
        ),
      );
      expect(await c.backend.rooms(), isEmpty);
    },
  );

  test('invite_409_retries_new_id_once', () async {
    final a = await Device.create(net, 'Alex');
    net.server.inviteFailures.add((409, 'conflict'));
    final link = await a.backend.createInviteLink();
    expect(link, startsWith('$testWeb/i/#'));
    final invites = net.server.requests
        .where((r) => r.requestUri == '/v1/invites')
        .map((r) => jsonDecode(utf8.decode(r.body))['id'])
        .toList();
    expect(invites, hasLength(2));
    expect(invites[0], isNot(invites[1]), reason: '새 ID 로 다시');
    // 두 번 연속 409 면 실패하고 opk 를 저장하지 않는다.
    net.server.inviteFailures.addAll([(409, 'conflict'), (409, 'conflict')]);
    final before = await a.boot.storage.opks.count();
    await expectLater(
      a.backend.createInviteLink(),
      throwsA(isA<PairingException>()),
    );
    expect(await a.boot.storage.opks.count(), before);
  });

  test('invite_link_not_given_and_opk_not_saved_on_error', () async {
    final a = await Device.create(net, 'Alex');
    for (final f in [(429, 'too_many_invites'), (503, 'internal')]) {
      net.server.inviteFailures.add(f);
      await expectLater(
        a.backend.createInviteLink(),
        throwsA(isA<PairingException>()),
      );
    }
    expect(await a.boot.storage.opks.count(), 0);
  });

  test('invite_opk_valid_until_from_server_expires', () async {
    final a = await Device.create(net, 'Alex');
    final link = await a.backend.createInviteLink();
    final card = await parseCard(cardOf(link));
    final opk = await a.boot.storage.opks.find(card.opkId);
    final serverExp = net.clock.now().millisecondsSinceEpoch + 24 * 3600 * 1000;
    // offset 은 0(시계가 같음) → valid_until = 서버 expires_at.
    expect(opk!.record.validUntilMs, serverExp);
  });

  test('opk_single_use_second_hello_dropped', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final c = await Device.create(net, 'Chris');
    final qr = await a.backend.createQr();
    await b.backend.connect(await freshCard(b, qr.text));
    await c.backend.connect(await freshCard(c, qr.text));
    expect(a.inbox(), 2);
    await a.fetch();
    final rooms = await a.backend.rooms();
    expect(rooms.map((r) => r.name), ['민지'], reason: '먼저 온 hello 만');
    expect(a.inbox(), 0, reason: '늦은 hello 는 버리고 ack');
  });

  test('opk_expired_hello_dropped (server_ts 기준)', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    final card = await freshCard(b, qr.text);
    // 30분 넘게 지난 뒤 서버에 도착 → 받지 않음.
    net.advance(const Duration(minutes: 31));
    await b.backend.connect(card);
    await a.fetch();
    expect(await a.backend.rooms(), isEmpty);
    expect(a.inbox(), 0);
  });

  test('opk_valid_when_hello_arrived_in_time_even_if_fetched_late', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    await b.backend.connect(await freshCard(b, qr.text));
    net.advance(const Duration(hours: 5));
    await a.fetch();
    expect((await a.backend.rooms()).single.name, '민지');
  });

  // I 쪽을 손으로 돌린다(봉투 순서를 시험이 정하려고).
  Future<({IdentityKeys me, Session session, List<int> hello})> manualStart(
    Device r,
    MyQr qr, {
    Payload? first,
  }) async {
    final me = await IdentityKeys.generate();
    final card = await parseCard(cardOf(qr.text));
    final now = net.clock.now().millisecondsSinceEpoch;
    final hello = HelloPayload(
      id: b64uEncode(randomBytes(16)),
      at: now,
      ttl: card.ttl,
      name: 'Manual',
      token: b64uEncode(randomBytes(32)),
    );
    final s = await startSession(me: me, card: card, hello: hello, nowMs: now);
    return (me: me, session: s.session, hello: s.body);
  }

  TextPayload textP(String body, {int ttl = 86400}) => TextPayload(
    id: b64uEncode(randomBytes(16)),
    at: base,
    ttl: ttl,
    ep: 0,
    body: body,
  );

  test('text_before_hello_not_acked_then_delivered', () async {
    final a = await Device.create(net, 'Alex');
    final qr = await a.backend.createQr();
    final m = await manualStart(a, qr);
    final t = await sessionSend(
      session: m.session,
      me: m.me,
      payload: textP('안녕'),
      nowMs: base,
    );
    // 서버가 n=1(글)을 hello 보다 먼저 준다.
    net.server.deliver(a.id, t.body, ttlMs: 86400000);
    net.server.deliver(a.id, m.hello, ttlMs: 86400000);
    await a.fetch();
    final room = (await a.backend.rooms()).single;
    final msgs = await a.boot.storage.messages.listByRoom(room.id);
    expect(msgs.single.kind, 'text');
    expect(utf8.decode(msgs.single.body!), '안녕');
    expect(a.inbox(), 0, reason: '둘 다 ack');
  });

  test('too_early_without_hello_left_unacked', () async {
    final a = await Device.create(net, 'Alex');
    final qr = await a.backend.createQr();
    final m = await manualStart(a, qr);
    final t = await sessionSend(
      session: m.session,
      me: m.me,
      payload: textP('먼저'),
      nowMs: base,
    );
    net.server.deliver(a.id, t.body, ttlMs: 86400000);
    await a.fetch();
    expect(a.inbox(), 1, reason: 'ack 하지 않고 남김');
    expect(await a.backend.rooms(), isEmpty);
    // 다음 가져오기에 hello 가 오면 둘 다 처리된다.
    net.server.deliver(a.id, m.hello, ttlMs: 86400000);
    await a.fetch();
    expect(a.inbox(), 0);
    final room = (await a.backend.rooms()).single;
    expect(await a.boot.storage.messages.listByRoom(room.id), hasLength(1));
  });

  // S5 넓은 검정 2번: too_early 로 남기는 봉투는 opk 하나당 20통, 한 가져오기에 50통까지, 서버가 받은 지
  // 10분이 지나면 버린다(카드 하나로 편지함을 7일 동안 막지 못하게).
  test('too_early_capped_and_dropped_after_window', () async {
    final a = await Device.create(net, 'Alex');
    // 시작 셋(서로 다른 QR): 첫째 25통, 둘째·셋째 각 20통 → 남기는 것은 20 + 20 + 10 = 50(한 가져오기 상한).
    Future<void> junk(int count) async {
      final qr = await a.backend.createQr();
      final m = await manualStart(a, qr);
      var session = m.session;
      for (var i = 0; i < count; i++) {
        final t = await sessionSend(
          session: session,
          me: m.me,
          payload: textP('$i'),
          nowMs: base,
        );
        session = t.session;
        net.server.deliver(a.id, t.body, ttlMs: 604800000);
      }
    }

    await junk(25);
    await a.fetch();
    expect(a.inbox(), maxTooEarlyPerOpk, reason: '같은 opk 는 20통만 남김');
    await junk(20);
    await junk(20);
    await a.fetch();
    expect(a.inbox(), maxTooEarlyPerFetch, reason: '한 가져오기에 50통만 남김');
    expect(await a.backend.rooms(), isEmpty);
    // 9분 뒤에는 아직 남긴다(hello 가 조금 늦을 수 있음).
    net.advance(const Duration(minutes: 9));
    await a.fetch();
    expect(a.inbox(), maxTooEarlyPerFetch);
    // 서버가 받은 지 10분이 넘으면 모두 버리고 ack.
    net.advance(const Duration(minutes: 2));
    await a.fetch();
    expect(a.inbox(), 0);
    expect(await a.backend.rooms(), isEmpty);
  });

  test('too_early_within_window_still_delivered_after_late_hello', () async {
    final a = await Device.create(net, 'Alex');
    final qr = await a.backend.createQr();
    final m = await manualStart(a, qr);
    final t = await sessionSend(
      session: m.session,
      me: m.me,
      payload: textP('먼저'),
      nowMs: base,
    );
    net.server.deliver(a.id, t.body, ttlMs: 86400000);
    await a.fetch();
    expect(a.inbox(), 1);
    // 8분 뒤 hello 가 오면 둘 다 처리된다(창 안).
    net.advance(const Duration(minutes: 8));
    net.server.deliver(a.id, m.hello, ttlMs: 86400000);
    await a.fetch();
    expect(a.inbox(), 0);
    final room = (await a.backend.rooms()).single;
    expect(await a.boot.storage.messages.listByRoom(room.id), hasLength(1));
  });

  // S5 넓은 검정 1번: I 는 30분 + 여유 10분이 지난 QR 카드로 새 연결을 하지 않는다(상대에게 닿지 않는 방 방지).
  test('stale_qr_card_rejected', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    // 29분: 아직 쓸 수 있음.
    net.advance(const Duration(minutes: 29));
    expect(await b.backend.check(qr.text), isA<CardFresh>());
    // 41분(30분 + 여유 10분 넘음): 쓸 수 없는 코드.
    net.advance(const Duration(minutes: 12));
    expect(await b.backend.check(qr.text), isA<CardInvalid>());
    expect(await b.backend.rooms(), isEmpty);
    expect(a.inbox(), 0);
  });

  test('stale_qr_card_connect_refused_after_long_wait', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    final card = await freshCard(b, qr.text);
    // 판정한 뒤 확인 화면을 오래 띄워 둠: 연결할 때 다시 보고 거절한다.
    net.advance(const Duration(minutes: 45));
    await expectLater(
      b.backend.connect(card),
      throwsA(
        isA<PairingException>().having(
          (e) => e.error,
          'error',
          PairingError.invalid,
        ),
      ),
    );
    expect(await b.backend.rooms(), isEmpty);
    expect(a.inbox(), 0);
  });

  test('stale_check_skips_invite_and_future_issued', () async {
    final b = await Device.create(net, '민지');
    final now = net.clock.now().millisecondsSinceEpoch;
    final keys = await IdentityKeys.generate();
    Future<ContactCard> card(CardKind kind, int issued) async => parseCard(
      await buildCard(
        me: keys,
        kind: kind,
        opkId: randomBytes(16),
        opkPub: (await x25519NewKeyPair()).publicKey,
        token: newDeliveryToken(),
        ttl: 86400,
        issuedMs: issued,
        name: 'Alex',
      ),
    );
    final day = const Duration(days: 1).inMilliseconds;
    // 초대 카드는 issued 를 보지 않는다(claim 이 막음).
    expect(isStaleQrCard(await card(CardKind.invite, now - day), now), isFalse);
    // 미래 시각(상대 시계가 앞섬)은 거부하지 않는다.
    expect(isStaleQrCard(await card(CardKind.qr, now + day), now), isFalse);
    expect(isStaleQrCard(await card(CardKind.qr, now - day), now), isTrue);
    expect(await b.backend.check('x'), isA<CardInvalid>());
  });

  test('hello_must_be_first_payload', () async {
    final a = await Device.create(net, 'Alex');
    final qr = await a.backend.createQr();
    final m = await manualStart(a, qr);
    // 첫 hello(n=0)의 ttl 이 opk 기록의 카드 ttl 과 다르게(기록을 1시간으로 바꿔 둠): 세션을 만들지
    // 않고 버린다(ack). 다시 해도 같은 결과이므로 남기지 않는다(PROTOCOL 7장 2 not_hello).
    await a.boot.storage.db.rawUpdate('UPDATE opks SET card_ttl = 3600');
    net.server.deliver(a.id, m.hello, ttlMs: 86400000);
    await a.fetch();
    expect(await a.backend.rooms(), isEmpty);
    expect(a.inbox(), 0);
    final card = await parseCard(cardOf(qr.text));
    final opk = await a.boot.storage.opks.find(card.opkId);
    expect(opk!.record.isUsed, isFalse);
  });

  test('own_hello_dropped', () async {
    final a = await Device.create(net, 'Alex');
    final qr = await a.backend.createQr();
    // 앱 판정은 내 카드를 막는다(아무것도 보내지 않음).
    expect(await a.backend.check(qr.text), isA<CardOwn>());
    expect(a.inbox(), 0);
    // 보낸 이 열쇠가 내 것인 시작 봉투(내 카드를 내가 읽은 것)가 와도 세션을 만들지 않고 버리고 ack.
    // receivePrekey 는 복호화 전에 보낸 이 열쇠부터 보므로 암호문은 아무 값이어도 된다.
    final card = await parseCard(cardOf(qr.text));
    final inner = Inner(
      senderId: a.keys.deviceId,
      prekey: PrekeyPart(
        senderSignPub: a.keys.public.signPub,
        senderDhPub: a.keys.public.dhPub,
        ekPub: (await x25519NewKeyPair()).publicKey,
        opkId: card.opkId,
        helloSig: randomBytes(64),
      ),
      header: RatchetHeader(dhPub: randomBytes(32), pn: 0, n: 0),
      ciphertext: randomBytes(512 - 234),
    ).encode();
    expect(inner.length, 512);
    net.server.deliver(
      a.id,
      await seal(inner, a.keys.public.dhPub),
      ttlMs: 86400000,
    );
    await a.fetch();
    expect(a.inbox(), 0);
    expect(await a.backend.rooms(), isEmpty);
    expect(
      (await a.boot.storage.opks.find(card.opkId))!.record.isUsed,
      isFalse,
    );
  });

  test('known_friend_card_and_mismatch', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    final roomB = await b.backend.connect(await freshCard(b, qr.text));
    final qr2 = await a.backend.createQr();
    final c = await b.backend.check(qr2.text);
    expect(c, isA<CardKnownFriend>());
    expect((c as CardKnownFriend).roomId, roomB);
    expect(a.inbox(), 1, reason: '알려진 친구면 hello 를 보내지 않음');
    expect(
      await b.backend.check('https://evil.example/contact/i/#AAAA'),
      isA<CardInvalid>(),
    );
    expect(await b.backend.check('$testWeb/i/#AAAA'), isA<CardInvalid>());
  });

  test('same_sign_pub_other_dh_rejected', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    await b.backend.connect(
      await freshCard(b, (await a.backend.createQr()).text),
    );
    // a 의 서명 열쇠 + 다른 교환 열쇠로 만든 카드(같은 서명 공개 열쇠, 다른 dh_pub).
    final other = await IdentityKeys.generate();
    final forged = await IdentityKeys.restore(
      signSeed: a.keys.signSeed.bytes,
      dhPrivate: other.dhPrivate.bytes,
    );
    final opk = await IdentityKeys.generate();
    final bytes = await buildCard(
      me: forged,
      kind: CardKind.qr,
      opkId: randomBytes(16),
      opkPub: opk.public.dhPub,
      token: SecretBytes(randomBytes(32)),
      ttl: 86400,
      issuedMs: base,
      name: 'Alex',
    );
    final before = a.inbox();
    final c = await b.backend.check(cardWebLink(bytes, testWeb));
    expect(c, isA<CardInvalid>());
    expect(a.inbox(), before, reason: '아무것도 보내지 않음');
    expect((await b.backend.rooms()).length, 1);
  });

  test('known_identity_rehello_replaces_session', () async {
    final a = await Device.create(net, 'Alex', ttl: 86400);
    final b = await Device.create(net, '민지');
    final qr = await a.backend.createQr();
    await b.backend.connect(await freshCard(b, qr.text));
    await a.fetch();
    final room = (await a.backend.rooms()).single;
    final contactId = (await a.boot.storage.contacts.list()).single.id;
    expect(
      await a.boot.storage.sessions.listForContact(contactId),
      hasLength(1),
    );
    // b 가 같은 신분으로 a 의 새 QR(ttl 1시간)에 다시 hello 를 보낸다(재연결).
    final a1h = StoragePairingBackend(
      storage: a.boot.storage,
      profile: RepoProfileStore(a.boot.storage.identity),
      api: a.api,
      time: a.api.time,
      webBase: testWeb,
      defaultTtl: 3600,
      startPolling: false,
    );
    final qr2 = await a1h.createQr();
    await a1h.close();
    final card2 = await parseCard(cardOf(qr2.text));
    final s = await startSession(
      me: b.keys,
      card: card2,
      hello: HelloPayload(
        id: b64uEncode(randomBytes(16)),
        at: base,
        ttl: 3600,
        name: '민지2',
        token: b64uEncode(randomBytes(32)),
      ),
      nowMs: base,
    );
    net.server.deliver(a.id, s.body, ttlMs: 3600000);
    await a.fetch();
    final rooms = await a.backend.rooms();
    expect(rooms, hasLength(1), reason: '방은 유지');
    expect(rooms.single.id, room.id);
    expect(rooms.single.ttl, 3600, reason: '방 시간 = hello ttl');
    expect(rooms.single.name, '민지2');
    final r = await a.boot.storage.rooms.get(room.id);
    expect(r!.ep, 0);
    final sessions = await a.boot.storage.sessions.listForContact(contactId);
    expect(sessions, hasLength(2));
    expect(sessions.where((x) => x.sendCandidate), hasLength(1));
  });

  test(
    'simultaneous_scan_tiebreak + simultaneous_scan_room_ttl_agrees',
    () async {
      for (var round = 0; round < 3; round++) {
        final a = await Device.create(net, 'Alex', ttl: 3600);
        final b = await Device.create(net, '민지', ttl: 86400);
        final qa = await a.backend.createQr();
        final qb = await b.backend.createQr();
        final ca = await freshCard(a, qb.text);
        final cb = await freshCard(b, qa.text);
        await a.backend.connect(ca);
        await b.backend.connect(cb);
        await a.fetch();
        await b.fetch();
        final ra = (await a.backend.rooms()).single;
        final rb = (await b.backend.rooms()).single;
        expect(ra.ttl, rb.ttl, reason: '양쪽 방 시간이 같음');
        final aSmaller = compareBytes(a.keys.deviceId, b.keys.deviceId) < 0;
        // 보내기 세션 = 시작자 ID 가 더 작은 쪽. a 가 작으면 a 가 찍은 b 카드의 ttl(86400).
        expect(ra.ttl, aSmaller ? 86400 : 3600);
        // 두 기기가 같은 세션(같은 시작자)을 보내기로 고른다.
        final ac = (await a.boot.storage.contacts.list()).single;
        final bc = (await b.boot.storage.contacts.list()).single;
        final sa = await a.boot.storage.sessions.chooseForSend(ac.id);
        final sb = await b.boot.storage.sessions.chooseForSend(bc.id);
        expect(
          b64uEncode(sa!.session.initiatorDeviceId),
          b64uEncode(sb!.session.initiatorDeviceId),
        );
        await a.dispose();
        await b.dispose();
        net.devices.removeWhere((d) => d == a || d == b);
      }
    },
  );
}
