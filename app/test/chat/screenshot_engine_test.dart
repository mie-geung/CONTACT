// 캡처 알림(S9b) 엔진 시험: 실제 저장소 두 벌 + 메모리 가짜 서버.
// 보내는 쪽은 outbox 만(메시지 행 없음), 더 보낼 수 없는 방·차단한 상대에는 보내지 않음. 받는 쪽은 내용 없는 표시 줄
// 행(칸 열쇠 없음), 차단한 상대 것은 버림, 같은 ID 는 한 번, 만료 때 sweep 이 지움(흔적 없음).

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/envelope_store.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pairing/pairing_helpers.dart';
import 'chat_helpers.dart';

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  Future<List<Map<String, Object?>>> outbox(Device d) =>
      d.boot.storage.db.query('outbox');

  Future<List<Map<String, Object?>>> rows(Device d) =>
      d.boot.storage.db.query('messages');

  test('send_screenshot_outbox_only', () async {
    final p = await pair(net, ttl: 3600);
    final s = p.b.boot.storage;
    // 서버가 받지 못하게 막아 outbox 에 남은 모양을 본다.
    net.server.sendFailures.add((503, 'internal'));
    final now = s.nowMs();
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.queued);
    final ob = await outbox(p.b);
    expect(ob, hasLength(1));
    expect(ob.single['room_id'], p.roomB);
    expect(ob.single['expires_at'], now + 3600 * 1000, reason: '방 시간');
    expect(await rows(p.b), isEmpty, reason: '보낸 쪽 방에는 줄이 없다');
    expect(await p.chatB.messages(p.roomB), isEmpty);
    net.server.sendFailures.clear();
    await settle(p.b);
    expect(await outbox(p.b), isEmpty);
  });

  test('send_screenshot_refused_peer_gone_or_blocked', () async {
    final p = await pair(net);
    final s = p.b.boot.storage;
    final room = (await s.rooms.get(p.roomB))!;
    // 차단한 상대: 아무것도 저장하지 않음.
    await s.contacts.setBlocked(room.contactId, true);
    final ver = await s.db.query('sessions', columns: ['id', 'ver']);
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.unavailable);
    expect(await outbox(p.b), isEmpty);
    expect(await s.db.query('sessions', columns: ['id', 'ver']), ver);
    await s.contacts.setBlocked(room.contactId, false);
    // 더 보낼 수 없는 방.
    await s.rooms.setPeerGone(p.roomB, true);
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.recipientGone);
    expect(await outbox(p.b), isEmpty);
    // 없는 방.
    expect(await p.chatB.sendScreenshot('nope'), SendResult.unavailable);
  });

  test('receive_screenshot_row_no_key', () async {
    final p = await pair(net, ttl: 3600);
    final a = p.a.boot.storage;
    final bucketsBefore = await a.db.query('expiry_key_buckets');
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.queued);
    await settle(p.b);
    await p.a.fetch();
    final r = (await rows(p.a)).single;
    expect(r['kind'], 'screenshot');
    expect(r['from_me'], 0);
    expect(r['status'], MessageStatus.received);
    expect(r['body'], isNull);
    expect(r['photo_key'], isNull);
    expect(r['ttl'], 3600);
    expect(
      await a.db.query('expiry_key_buckets'),
      bucketsBefore,
      reason: '칸 열쇠를 만들지 않음',
    );
    final m = (await p.chatA.messages(p.roomA)).single;
    expect(m.kind, 'screenshot');
    expect(m.fromMe, isFalse);
    expect(m.body, isNull);
    final sum = (await p.chatA.chats()).single;
    expect(sum.lastKind, 'screenshot');
    expect(p.a.inbox(), 0);
  });

  test('receive_screenshot_same_id_once', () async {
    final p = await pair(net);
    final s = p.b.boot.storage;
    final room = (await s.rooms.get(p.roomB))!;
    final contact = (await s.contacts.get(room.contactId))!;
    final id = b64uEncode(randomBytes(16));
    for (var i = 0; i < 2; i++) {
      final keys = (await s.identity.loadKeys())!;
      try {
        await p.b.boot.envelopes.encryptAndSave(
          contact: contact,
          me: keys,
          payload: ScreenshotPayload(
            id: id,
            at: s.nowMs(),
            ttl: room.ttl,
            ep: room.ep,
          ),
          request: SendRequest(
            roomId: p.roomB,
            msgId: id,
            ttl: room.ttl,
            expiresAt: s.nowMs() + room.ttl * 1000,
          ),
        );
      } finally {
        keys.destroy();
      }
    }
    await settle(p.b);
    await p.a.fetch();
    expect(await rows(p.a), hasLength(1));
    expect(p.a.inbox(), 0);
  });

  test('receive_screenshot_from_blocked_dropped', () async {
    final p = await pair(net);
    final a = p.a.boot.storage;
    final room = (await a.rooms.get(p.roomA))!;
    await a.contacts.setBlocked(room.contactId, true);
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.queued);
    await settle(p.b);
    await p.a.fetch();
    expect(await rows(p.a), isEmpty);
    expect(p.a.inbox(), 0, reason: '버리고 ack');
  });

  test('screenshot_row_swept_at_expiry', () async {
    final p = await pair(net, ttl: 3600);
    expect(await p.chatB.sendScreenshot(p.roomB), SendResult.queued);
    await settle(p.b);
    await p.a.fetch();
    expect(await rows(p.a), hasLength(1));
    net.advance(const Duration(minutes: 59));
    await p.a.boot.engine.sweep();
    expect(await p.chatA.messages(p.roomA), hasLength(1));
    net.advance(const Duration(minutes: 1));
    expect(await p.chatA.messages(p.roomA), isEmpty, reason: '화면 거름');
    await p.a.boot.engine.sweep();
    expect(await rows(p.a), isEmpty, reason: '흔적 없음');
    final sum = (await p.chatA.chats()).single;
    expect(sum.cleared, isTrue);
  });
}
