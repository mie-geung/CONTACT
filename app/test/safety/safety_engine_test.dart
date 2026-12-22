// 안전·설정 엔진(S11a) 시험: 실제 저장소 두·세 벌 + 메모리 가짜 서버.
// 이름 바꾸기(profile 보내기·받기), 차단(목록에서 숨김·받은 것 버림·outbox 비우기), 차단 해제, 차단한 사람의
// 카드, 안전 번호를 본다.

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/safety_number.dart';
import 'package:contact/src/data/envelope_store.dart';
import 'package:contact/src/data/renamed.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/chat_helpers.dart';
import '../pairing/pairing_helpers.dart';

SafetyService safetyOf(Device d) => d.backend.safety;

Future<String> peerName(Device d, String roomId) async =>
    (await d.backend.room(roomId))!.name;

/// [a] 와 새 기기 [name] 을 연결한다(새 기기가 a 의 QR 을 찍음). (새 기기, a 쪽 방, 새 기기 쪽 방).
Future<(Device, String, String)> addFriend(
  FakeNet net,
  Device a,
  String name,
) async {
  final before = {for (final r in await a.backend.rooms()) r.id};
  final c = await Device.create(net, name);
  final qr = await a.backend.createQr();
  final check = await c.backend.check(qr.text);
  final roomC = await c.backend.connect((check as CardFresh).card);
  await c.backend.sender.flush();
  await a.fetch();
  final roomA = (await a.backend.rooms())
      .map((r) => r.id)
      .firstWhere((id) => !before.contains(id));
  return (c, roomA, roomC);
}

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  test('name_change_sends_profile_to_all', () async {
    final p = await pair(net);
    final (c, roomAC, roomCA) = await addFriend(net, p.a, 'Sam');
    final (d, roomAD, _) = await addFriend(net, p.a, 'Dee');
    // C 는 차단, D 는 서버에서 사라진 상대(보내기 404).
    expect(await safetyOf(p.a).block(roomAC), isTrue);
    await p.a.boot.storage.rooms.setPeerGone(roomAD, true);
    final cInbox = c.inbox();
    final dInbox = d.inbox();

    expect(await safetyOf(p.a).changeName('  Alexa '), NameChangeResult.saved);
    await settle(p.a);
    expect(await safetyOf(p.a).myName(), 'Alexa');
    expect(p.b.inbox(), 1, reason: '보통 친구에게 profile 하나');
    expect(c.inbox(), cInbox, reason: '차단한 사람에게는 보내지 않음');
    expect(d.inbox(), dInbox, reason: '사라진 상대에게는 보내지 않음');

    await p.b.fetch();
    expect(await peerName(p.b, p.roomB), 'Alexa');
    // 받는 쪽 방에 이름 바뀜 줄 하나(S11a 넓은 검정 6번, (제안)).
    final lines = await p.chatB.messages(p.roomB);
    expect(lines, hasLength(1));
    expect(lines.single.kind, renamedKind);
    expect(lines.single.renamedFrom, 'Alex');
    expect(lines.single.renamedTo, 'Alexa');
    expect(await peerName(c, roomCA), 'Alex');

    // 새로 만드는 카드부터 새 이름.
    final qr = await p.a.backend.createQr();
    final e = await Device.create(net, 'Eve');
    final check = await e.backend.check(qr.text);
    expect((check as CardFresh).name, 'Alexa');
    check.card.token.destroy();
  });

  test('name_change_rejects_invalid_or_same', () async {
    final p = await pair(net);
    expect(await safetyOf(p.a).changeName('Alex'), NameChangeResult.invalid);
    expect(await safetyOf(p.a).changeName('   '), NameChangeResult.invalid);
    expect(
      await safetyOf(p.a).changeName('\u3164\u3164'),
      NameChangeResult.invalid,
      reason: '보이는 글자가 없는 이름',
    );
    await settle(p.a);
    expect(p.b.inbox(), 0);
    expect(await safetyOf(p.a).myName(), 'Alex');
  });

  test('profile_received_updates_name', () async {
    final p = await pair(net);
    final changes = <RoomChange>[];
    final sub = p.b.backend.changes.listen(changes.add);
    await safetyOf(p.a).changeName('Lex');
    await settle(p.a);
    await p.b.fetch();
    await pumpEventQueue();
    expect(await peerName(p.b, p.roomB), 'Lex');
    expect((await p.chatB.chat(p.roomB))!.name, 'Lex');
    expect(
      changes.map((c) => c.roomId),
      contains(p.roomB),
      reason: '목록 다시 그리기',
    );
    expect(p.b.inbox(), 0, reason: 'ack 됨');
    await sub.cancel();
  });

  test(
    'peer_rename_line_shown_undeletable_and_expires (S11a 넓은 검정 6번)',
    () async {
      final p = await pair(net);
      await safetyOf(p.a).changeName('Mina');
      await settle(p.a);
      await p.b.fetch();
      final line = (await p.chatB.messages(p.roomB)).single;
      expect(line.kind, renamedKind);
      expect((line.renamedFrom, line.renamedTo), ('Alex', 'Mina'));
      expect(line.fromMe, isFalse);
      // 대화 목록 미리보기는 종류만(화면이 "이름이 바뀌었어요").
      expect((await p.chatB.chats()).single.lastKind, renamedKind);
      // 다시 바꾸면 줄이 하나 더(옛 이름 → 새 이름).
      await safetyOf(p.a).changeName('Mia');
      await settle(p.a);
      await p.b.fetch();
      final lines = await p.chatB.messages(p.roomB);
      expect(lines.map((m) => (m.renamedFrom, m.renamedTo)), [
        ('Alex', 'Mina'),
        ('Mina', 'Mia'),
      ]);

      // 상대가 이 줄을 `delete` 로 지우려 해도 지워지지 않는다(바꾼 흔적 감추기 막기).
      final rows = await p.b.boot.storage.db.query(
        'messages',
        columns: ['msg_id'],
        where: 'kind = ?',
        whereArgs: [renamedKind],
      );
      final s = p.a.boot.storage;
      final room = (await s.rooms.get(p.roomA))!;
      final contact = (await s.contacts.get(room.contactId))!;
      final keys = (await s.identity.loadKeys())!;
      final del = DeletePayload(
        id: b64uEncode(randomBytes(16)),
        at: 0,
        ttl: 86400,
        ep: 0,
        targets: [for (final r in rows) r['msg_id'] as String],
      );
      try {
        await p.a.boot.envelopes.encryptAndSave(
          contact: contact,
          me: keys,
          payload: del,
          request: SendRequest(
            roomId: p.roomA,
            msgId: del.id,
            ttl: del.ttl,
            expiresAt: s.nowMs() + del.ttl * 1000,
          ),
        );
      } finally {
        keys.destroy();
      }
      await settle(p.a);
      await p.b.fetch();
      expect(await p.chatB.messages(p.roomB), hasLength(2));
      expect(p.b.inbox(), 0);

      // 방의 사라지는 시간(하루)이 지나면 줄(옛 이름 포함)도 사라진다.
      net.advance(const Duration(days: 1, seconds: 1));
      await p.b.boot.engine.sweep();
      expect(await p.chatB.messages(p.roomB), isEmpty);
      expect(
        await p.b.boot.storage.db.query(
          'messages',
          where: 'kind = ?',
          whereArgs: [renamedKind],
        ),
        isEmpty,
      );
    },
  );

  test('profile_from_blocked_ignored', () async {
    final p = await pair(net);
    await safetyOf(p.b).block(p.roomB);
    await safetyOf(p.a).changeName('Lex');
    await settle(p.a);
    await p.b.fetch();
    expect(p.b.inbox(), 0, reason: '버리고 ack');
    await safetyOf(
      p.b,
    ).unblock((await safetyOf(p.b).blocked()).single.contactId);
    expect(await peerName(p.b, p.roomB), 'Alex', reason: '차단 중 온 이름은 적용 안 함');
  });

  test('block_hides_room_and_drops_messages', () async {
    final p = await pair(net);
    await p.chatA.sendText(p.roomA, '전');
    await settle(p.a);
    await p.b.fetch();
    expect(await bodies(p.b, p.roomB), ['전']);

    final bInboxBefore = p.a.inbox();
    expect(await safetyOf(p.b).block(p.roomB), isTrue);
    expect(await p.chatB.chats(), isEmpty, reason: '대화 목록에서 숨김');
    expect(await p.b.backend.rooms(), isEmpty);
    expect(await safetyOf(p.b).peer(p.roomB), isNull);
    expect((await safetyOf(p.b).blocked()).single.name, 'Alex');
    expect(p.a.inbox(), bInboxBefore, reason: '상대에게 아무것도 보내지 않음');

    await p.chatA.sendText(p.roomA, '차단 뒤');
    await settle(p.a);
    await p.b.fetch();
    expect(p.b.inbox(), 0, reason: '버리고 ack');
    expect(await bodies(p.b, p.roomB), [
      '전',
    ], reason: '차단 뒤 글은 저장 안 함, 이미 받은 것은 제 시간까지');
  });

  test('block_clears_outbox', () async {
    final p = await pair(net);
    net.server.sendFailures.add((503, 'internal'));
    await p.chatB.sendText(p.roomB, '아직');
    await settle(p.b);
    expect(await p.b.boot.storage.outbox.all(), isNotEmpty);
    await safetyOf(p.b).block(p.roomB);
    expect(await p.b.boot.storage.outbox.all(), isEmpty);
    final m = await p.b.boot.storage.messages.listByRoom(p.roomB);
    expect(m.single.status, MessageStatus.failed);
    net.advance(const Duration(seconds: 5));
    await settle(p.b);
    expect(p.a.inbox(), 0, reason: '차단한 사람에게 나가지 않음');
  });

  test('unblock_restores', () async {
    final p = await pair(net);
    await safetyOf(p.b).block(p.roomB);
    await p.chatA.sendText(p.roomA, '버려짐');
    await settle(p.a);
    await p.b.fetch();
    final who = (await safetyOf(p.b).blocked()).single;
    expect(await safetyOf(p.b).unblock(who.contactId), isTrue);
    expect(await safetyOf(p.b).blocked(), isEmpty);
    expect((await p.chatB.chats()).single.roomId, p.roomB);
    expect(await bodies(p.b, p.roomB), isEmpty, reason: '차단 중 버린 글은 돌아오지 않음');
    await p.chatA.sendText(p.roomA, '다시');
    await settle(p.a);
    await p.b.fetch();
    expect(await bodies(p.b, p.roomB), ['다시']);
    // 보내기도 다시 된다.
    expect(await p.chatB.sendText(p.roomB, '응'), SendResult.queued);
    await settle(p.b);
    expect(p.a.inbox(), 1);
  });

  test('blocked_card_shows_line', () async {
    final p = await pair(net);
    await safetyOf(p.b).block(p.roomB);
    final qr = await p.a.backend.createQr();
    expect(await p.b.backend.check(qr.text), isA<CardBlockedFriend>());
    await safetyOf(
      p.b,
    ).unblock((await safetyOf(p.b).blocked()).single.contactId);
    final qr2 = await p.a.backend.createQr();
    final c = await p.b.backend.check(qr2.text);
    expect(c, isA<CardKnownFriend>());
    expect((c as CardKnownFriend).roomId, p.roomB);
  });

  test('safety_number_matches_s2', () async {
    final p = await pair(net);
    final ga = await safetyOf(p.a).safetyNumber(p.roomA);
    final gb = await safetyOf(p.b).safetyNumber(p.roomB);
    expect(ga, hasLength(12));
    expect(ga, gb, reason: '두 기기에서 같은 숫자');
    expect(
      ga,
      safetyNumberGroups(await safetyNumber(p.a.keys.public, p.b.keys.public)),
    );
    await safetyOf(p.b).block(p.roomB);
    expect(await safetyOf(p.b).safetyNumber(p.roomB), isNull);
  });
}
