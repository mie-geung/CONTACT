// 대화 주고받기 엔진(S6a) 단위 시험: 실제 저장소 두 벌 + 메모리 가짜 서버.
// 보내기 상태(sending·sent·failed·gone)·다시 보내기·모두에게서 지우기·받기 규칙(만료·순서·차단·중복)·F1·F2.

import 'dart:async';
import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/envelope_store.dart';
import 'package:contact/src/data/repos/outbox_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/envelope_receiver.dart';
import 'package:contact/src/net/envelope_sender.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pairing/pairing_helpers.dart';
import 'chat_helpers.dart';

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  Future<int> outboxRows(Device d) async =>
      (await d.boot.storage.db.query('outbox')).length;

  Future<ChatMessage> onlyMessage(Device d, String roomId) async =>
      (await d.backend.chat.messages(roomId)).single;

  // 내 쪽에서 직접 payload 를 암호화해 outbox 에 넣는다(보낸 쪽 시계·지우기 대상 등을 시험이 정할 때).
  Future<void> sendRaw(Device from, String roomId, Payload p) async {
    final s = from.boot.storage;
    final room = (await s.rooms.get(roomId))!;
    final contact = (await s.contacts.get(room.contactId))!;
    final keys = (await s.identity.loadKeys())!;
    try {
      await from.boot.envelopes.encryptAndSave(
        contact: contact,
        me: keys,
        payload: p,
        request: SendRequest(
          roomId: roomId,
          msgId: p.id,
          ttl: p.ttl,
          expiresAt: s.nowMs() + p.ttl * 1000,
        ),
      );
    } finally {
      keys.destroy();
    }
    await settle(from);
  }

  String newId() => b64uEncode(randomBytes(16));

  group('보내기', () {
    test('send_text_roundtrip_statuses', () async {
      final p = await pair(net);
      expect(await p.chatB.sendText(p.roomB, '  안녕  '), SendResult.queued);
      await settle(p.b);
      final mine = await onlyMessage(p.b, p.roomB);
      expect(mine.status, MessageStatus.sent);
      expect(mine.body, '안녕', reason: '앞뒤 공백을 지움');
      expect(mine.ttl, 86400);
      await p.a.fetch();
      final got = await onlyMessage(p.a, p.roomA);
      expect(got.body, '안녕');
      expect(got.fromMe, isFalse);
      expect(got.status, MessageStatus.received);
      expect(got.ttl, 86400);
      expect(await p.chatB.sendText(p.roomB, ' \n '), SendResult.empty);
      expect(await p.chatB.sendText(p.roomB, 'a' * 4001), SendResult.tooLong);
    });

    // S5 최종 검정 F1: 같은 ms 에 넣은 행도 넣은 순서대로(무작위 행 ID 와 상관없이).
    test('outbox_same_ms_keeps_insert_order', () async {
      final p = await pair(net);
      net.server.sendFailures.add((503, 'internal'));
      expect(await p.chatB.sendText(p.roomB, '첫째'), SendResult.queued);
      await settle(p.b);
      final now = p.b.boot.storage.nowMs();
      final ids = <String>[];
      for (var i = 0; i < 20; i++) {
        final id = newId();
        ids.add(id);
        await p.b.boot.storage.outbox.insert(
          OutboxDraft(
            roomId: p.roomB,
            msgId: id,
            envelope: Uint8List.fromList(randomBytes(64)),
            ttl: 86400,
            expiresAt: now + 86400000,
          ),
        );
      }
      final all = await p.b.boot.storage.outbox.all();
      expect(all, hasLength(21));
      expect(all.map((e) => e.seq).toList(), [for (var i = 1; i <= 21; i++) i]);
      expect(all.skip(1).map((e) => e.msgId).toList(), ids);
      expect(all.every((e) => e.nextTry >= now), isTrue);
    });

    test('outbox_retry_same_bytes', () async {
      final p = await pair(net);
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '다시');
      await settle(p.b);
      final item = (await p.b.boot.storage.outbox.all()).single;
      final stored = await p.b.boot.storage.outbox.envelope(item.id);
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sending);
      net.advance(const Duration(seconds: 1));
      await p.b.backend.sender.flush();
      expect(b64uEncode(net.server.sentBodies.last), b64uEncode(stored!));
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sent);
      expect(await outboxRows(p.b), 0);
    });

    test('outbox_dropped_at_expiry', () async {
      final p = await pair(net, ttl: 3600);
      for (var i = 0; i < 40; i++) {
        net.server.sendFailures.add((503, 'internal'));
      }
      await p.chatB.sendText(p.roomB, '사라짐');
      await settle(p.b);
      final sentBefore = net.server.sentBodies.length;
      net.advance(const Duration(hours: 1, seconds: 1));
      await p.b.backend.sender.flush();
      expect(net.server.sentBodies.length, sentBefore, reason: '만료된 것은 보내지 않음');
      await p.b.boot.engine.sweep();
      expect(await outboxRows(p.b), 0);
      expect(await p.b.boot.storage.db.query('messages'), isEmpty);
      net.server.sendFailures.clear();
    });

    test('send_payload_over_20k_not_stored', () async {
      final p = await pair(net);
      final s = p.b.boot.storage;
      final verBefore = await s.db.query('sessions', columns: ['id', 'ver']);
      final outboxBefore = await outboxRows(p.b);
      // 제어 문자는 JSON 에서 \u0001 (6바이트)이 되므로 4,000 코드 포인트도 20KiB 를 넘는다.
      final text = 'a${'\u0001' * 3999}';
      expect(text.runes.length, maxTextCodePoints);
      expect(await p.chatB.sendText(p.roomB, text), SendResult.tooLong);
      expect(await outboxRows(p.b), outboxBefore);
      expect(await s.db.query('messages'), isEmpty);
      expect(
        await s.db.query('sessions', columns: ['id', 'ver']),
        verBefore,
        reason: '세션 상태(판)도 그대로',
      );
    });

    test('send_404_marks_gone_and_room', () async {
      final p = await pair(net);
      net.server.sendFailures.add((404, 'unknown_recipient'));
      await p.chatB.sendText(p.roomB, '하나');
      await settle(p.b);
      final m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.gone);
      expect((await p.b.boot.storage.rooms.get(p.roomB))!.peerGone, isTrue);
      expect(await outboxRows(p.b), 0);
      expect(await p.chatB.sendText(p.roomB, '둘'), SendResult.recipientGone);
      expect(await p.chatB.retry(m.id), SendResult.recipientGone);
      final sum = (await p.chatB.chats()).single;
      expect(sum.peerGone, isTrue);
    });

    test('send_507_marks_failed', () async {
      for (final f in [
        (507, 'mailbox_full'),
        (507, 'server_full'),
        (400, 'bad_request'),
      ]) {
        final p = await pair(net);
        net.server.sendFailures.add(f);
        await p.chatB.sendText(p.roomB, '꽉 참');
        await settle(p.b);
        expect(
          (await onlyMessage(p.b, p.roomB)).status,
          MessageStatus.failed,
          reason: '$f',
        );
        expect(await outboxRows(p.b), 0);
        expect((await p.b.boot.storage.rooms.get(p.roomB))!.peerGone, isFalse);
      }
    });

    test('retry_failed_reencrypts_same_id', () async {
      final p = await pair(net);
      // ① 실패 → 다시 보내기: 새로 암호화(다른 바이트), 같은 ID.
      net.server.sendFailures.add((507, 'mailbox_full'));
      await p.chatB.sendText(p.roomB, '다시 보내기');
      await settle(p.b);
      final m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.failed);
      final expBefore = m.expiresAt;
      net.advance(const Duration(minutes: 1));
      expect(await p.chatB.retry(m.id), SendResult.queued);
      await settle(p.b);
      final after = await onlyMessage(p.b, p.roomB);
      expect(after.status, MessageStatus.sent);
      expect(after.expiresAt, lessThanOrEqualTo(expBefore), reason: '늘리지 않음');
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['다시 보내기']);
      // ② 이미 상대에게 간 것을 다시 보내도(같은 ID) 받는 쪽은 하나만.
      await p.b.boot.storage.messages.setStatus(m.id, MessageStatus.failed);
      final sentBefore = net.server.sentBodies.length;
      expect(await p.chatB.retry(m.id), SendResult.queued);
      await settle(p.b);
      expect(net.server.sentBodies.length, sentBefore + 1);
      expect(
        b64uEncode(net.server.sentBodies.last),
        isNot(b64uEncode(net.server.sentBodies[sentBefore - 1])),
      );
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['다시 보내기']);
      expect(p.a.inbox(), 0);
      // 보낸 것·받은 것이 아닌 상태는 아무것도 안 함.
      expect(await p.chatA.retry('없는 행'), SendResult.unavailable);
    });

    test('retry_sending_resends_same_bytes', () async {
      final p = await pair(net);
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '기다림');
      await settle(p.b);
      final item = (await p.b.boot.storage.outbox.all()).single;
      expect(item.nextTry, greaterThan(p.b.boot.storage.nowMs()));
      final stored = await p.b.boot.storage.outbox.envelope(item.id);
      final m = await onlyMessage(p.b, p.roomB);
      // 시간을 흘리지 않아도 다시 보내기를 누르면 바로(같은 바이트).
      expect(await p.chatB.retry(m.id), SendResult.queued);
      await settle(p.b);
      expect(b64uEncode(net.server.sentBodies.last), b64uEncode(stored!));
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sent);
    });

    test('send_success_shortens_expiry_by_server_ts', () async {
      final p = await pair(net);
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '줄이기');
      await settle(p.b);
      final before = await onlyMessage(p.b, p.roomB);
      net.advance(const Duration(seconds: 1));
      // 서버가 받은 시각이 1분 이르다고 답한다 → 만료 = server_ts − offset + ttl 로 줄어듦.
      final probe = ProbeApi(p.b.api)..mapServerTs = (ts) => ts - 60000;
      var serverTs = 0;
      probe.mapServerTs = (ts) => serverTs = ts - 60000;
      final offset = p.b.api.time.offsetMs;
      await EnvelopeSender(
        storage: p.b.boot.storage,
        api: probe,
        offsetMs: () => offset,
      ).flush();
      final after = await onlyMessage(p.b, p.roomB);
      expect(after.status, MessageStatus.sent);
      expect(after.expiresAt, serverTs - offset + 86400000);
      expect(after.expiresAt, lessThan(before.expiresAt));
      // 상식 범위 밖의 server_ts 는 쓰지 않는다.
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '그대로');
      await settle(p.b);
      net.advance(const Duration(seconds: 1));
      final bad = ProbeApi(p.b.api)..mapServerTs = (_) => 5;
      await EnvelopeSender(
        storage: p.b.boot.storage,
        api: bad,
        offsetMs: () => offset,
      ).flush();
      final second = (await p.chatB.messages(p.roomB)).last;
      expect(second.status, MessageStatus.sent);
      expect(second.expiresAt, second.createdAt + 86400000);
    });
  });

  group('받기', () {
    // 서버가 받은 시각을 바꾼 봉투(ttl 은 그대로).
    void retime(Device d, int Function(int serverTs) f) {
      final inbox = d.net.server.inboxOf(d.id);
      for (var i = 0; i < inbox.length; i++) {
        final e = inbox[i];
        final ts = f(e.serverTs);
        inbox[i] = FetchedEnvelope(
          seq: e.seq,
          id: e.id,
          serverTs: ts,
          expiresAt: ts + (e.expiresAt - e.serverTs),
          body: e.body,
        );
      }
    }

    test('expiry_uses_min_server_and_local', () async {
      final p = await pair(net);
      final offset = p.a.api.time.offsetMs;
      final now = p.a.boot.storage.nowMs();
      // ① 서버가 2시간 전에 받은 것: 만료 = server_ts − offset + ttl, 순서 = server_ts − offset.
      await p.chatB.sendText(p.roomB, '옛날');
      await settle(p.b);
      retime(p.a, (ts) => ts - 2 * 3600000);
      await p.a.fetch();
      var m = await onlyMessage(p.a, p.roomA);
      expect(m.expiresAt, now - 2 * 3600000 - offset + 86400000);
      expect(m.sortAt, now - 2 * 3600000 - offset);
      // ② 서버 시각이 미래(엉터리)여도 처리한 때 + ttl 을 넘지 않고 순서도 처리한 때보다 늦지 않음.
      // (b 는 아직 답을 못 받아 시작 봉투로 보내므로 QR 유효 30분 안의 미래로)
      await p.chatB.sendText(p.roomB, '미래');
      await settle(p.b);
      retime(p.a, (ts) => ts + 10 * 60000);
      await p.a.fetch();
      m = (await p.chatA.messages(p.roomA)).last;
      expect(m.body, '미래');
      expect(m.expiresAt, now + 86400000);
      expect(m.sortAt, now);
    });

    test('sender_clock_ignored_for_expiry', () async {
      final p = await pair(net);
      final now = p.a.boot.storage.nowMs();
      final offset = p.a.api.time.offsetMs;
      for (final at in [now + 365 * 86400000, 1]) {
        await sendRaw(
          p.b,
          p.roomB,
          TextPayload(id: newId(), at: at, ttl: 86400, ep: 0, body: '$at'),
        );
      }
      await p.a.fetch();
      final ms = await p.chatA.messages(p.roomA);
      expect(ms, hasLength(2));
      for (final m in ms) {
        expect(m.expiresAt, now - offset + 86400000);
        expect(m.sortAt, now - offset);
      }
    });

    test('sync_ack_after_commit', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '저장 뒤 ack');
      await settle(p.b);
      final probe = ProbeApi(p.a.api);
      final seen = <int>[];
      probe.beforeAck = (ids) async {
        seen.add((await p.a.boot.storage.db.query('messages')).length);
      };
      final receiver = EnvelopeReceiver(
        storage: p.a.boot.storage,
        store: p.a.boot.envelopes,
        offsetMs: () => p.a.api.time.offsetMs,
        onChange: (_) {},
      );
      expect(await receiver.fetchOnce(probe, await authOf(p.a)), 1);
      expect(seen, [1], reason: 'ack 할 때 이미 저장(커밋)돼 있음');
      expect(p.a.inbox(), 0);
    });

    test('sync_duplicate_envelope_only_acked', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '한 번만');
      await settle(p.b);
      final inbox = net.server.inboxOf(p.a.id);
      final e = inbox.single;
      inbox.add(
        FetchedEnvelope(
          seq: e.seq + 1,
          id: e.id,
          serverTs: e.serverTs,
          expiresAt: e.expiresAt,
          body: e.body,
        ),
      );
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['한 번만']);
      expect(p.a.inbox(), 0);
    });

    test('sync_crash_between_commit_and_ack', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '꺼짐');
      await settle(p.b);
      final probe = ProbeApi(p.a.api)
        ..beforeAck = (_) async =>
            throw const ApiException(ApiErrorKind.network);
      final receiver = EnvelopeReceiver(
        storage: p.a.boot.storage,
        store: p.a.boot.envelopes,
        offsetMs: () => 0,
        onChange: (_) {},
      );
      await expectLater(
        receiver.fetchOnce(probe, await authOf(p.a)),
        throwsA(isA<ApiException>()),
      );
      expect(await bodies(p.a, p.roomA), ['꺼짐'], reason: '저장은 됨');
      expect(p.a.inbox(), 1, reason: 'ack 는 못 함');
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['꺼짐'], reason: '다시 와도 한 번만');
      expect(p.a.inbox(), 0);
    });

    test('blocked_sender_dropped', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '보임');
      await settle(p.b);
      await p.a.fetch();
      final room = (await p.a.boot.storage.rooms.get(p.roomA))!;
      await p.a.boot.storage.contacts.setBlocked(room.contactId, true);
      // 글: 저장하지 않고 ack.
      await p.chatB.sendText(p.roomB, '차단 뒤');
      await settle(p.b);
      // 지우기: 적용하지 않고 ack.
      final mine = (await p.chatB.messages(p.roomB)).first;
      expect(await p.chatB.deleteForEveryone(mine.id), DeleteResult.everyone);
      await settle(p.b);
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['보임']);
      expect(p.a.inbox(), 0);
      // 차단을 풀면 그 뒤 것은 다시 받는다(세션은 계속 맞춰 두었음).
      await p.a.boot.storage.contacts.setBlocked(room.contactId, false);
      await p.chatB.sendText(p.roomB, '풀림');
      await settle(p.b);
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['보임', '풀림']);
    });
  });

  group('모두에게서 지우기', () {
    test('delete_for_everyone_local_and_remote', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '지울 것');
      await p.chatB.sendText(p.roomB, '남길 것');
      await settle(p.b);
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['지울 것', '남길 것']);
      final target = (await p.chatB.messages(p.roomB)).first;
      expect(await p.chatB.deleteForEveryone(target.id), DeleteResult.everyone);
      expect(await bodies(p.b, p.roomB), ['남길 것']);
      await settle(p.b);
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['남길 것']);
      // 받은 메시지는 지울 수 없다.
      final received = (await p.chatA.messages(p.roomA)).single;
      expect(await p.chatA.deleteForEveryone(received.id), DeleteResult.failed);
      expect(await bodies(p.a, p.roomA), ['남길 것']);
    });

    test(
      'delete_while_sending_removes_outbox_and_still_sends_delete',
      () async {
        final p = await pair(net);
        net.server.sendFailures.add((503, 'internal'));
        await p.chatB.sendText(p.roomB, '아직 안 나감');
        await settle(p.b);
        final m = await onlyMessage(p.b, p.roomB);
        expect(await p.chatB.deleteForEveryone(m.id), DeleteResult.everyone);
        final items = await p.b.boot.storage.outbox.all();
        expect(items, hasLength(1), reason: '글은 빠지고 delete 만 남음');
        expect(items.single.msgId, isNot(m.id));
        net.advance(const Duration(seconds: 2));
        await p.b.backend.sender.flush();
        await p.a.fetch();
        expect(await p.chatA.messages(p.roomA), isEmpty);
      },
    );

    test('delete_only_senders_own_messages', () async {
      final p = await pair(net);
      await p.chatA.sendText(p.roomA, 'A 의 글');
      await settle(p.a);
      await p.chatB.sendText(p.roomB, 'B 의 글');
      await settle(p.b);
      await p.b.fetch();
      await p.a.fetch();
      final bMsgs = await p.chatB.messages(p.roomB);
      expect(bMsgs.map((m) => m.body), containsAll(['A 의 글', 'B 의 글']));
      // A 가 B 의 메시지 ID 를 지우라고 보내도 B 의 메시지는 그대로.
      final bOwn = await p.b.boot.storage.db.query(
        'messages',
        columns: ['msg_id'],
        where: 'from_me = 1',
      );
      await sendRaw(
        p.a,
        p.roomA,
        DeletePayload(
          id: newId(),
          at: 0,
          ttl: 86400,
          ep: 0,
          targets: [bOwn.single['msg_id'] as String],
        ),
      );
      await p.b.fetch();
      expect(await p.chatB.messages(p.roomB), hasLength(2));
      expect(p.b.inbox(), 0);
    });

    test('delete_unknown_target_ignored', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '그대로');
      await settle(p.b);
      await p.a.fetch();
      await sendRaw(
        p.b,
        p.roomB,
        DeletePayload(
          id: newId(),
          at: 0,
          ttl: 86400,
          ep: 0,
          targets: [newId(), newId()],
        ),
      );
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['그대로']);
      expect(p.a.inbox(), 0);
    });
  });

  group('대화 목록', () {
    test('chats_summary_order_and_cleared', () async {
      final a = await Device.create(net, 'Alex', ttl: 3600);
      final friends = <Device>[];
      for (final (name, ttl) in [
        ('Bo', 3600),
        ('Chris', 86400),
        ('Dana', 86400),
      ]) {
        final f = await Device.create(net, name, ttl: ttl);
        final qr = await f.backend.createQr();
        final c = await a.backend.check(qr.text);
        await a.backend.connect((c as dynamic).card);
        await settle(a);
        await f.fetch();
        friends.add(f);
        net.advance(const Duration(seconds: 1));
      }
      final rooms = {for (final r in await a.backend.rooms()) r.name: r.id};
      // Bo: 1시간 방(곧 사라짐). Chris: 긴 글 두 줄. Dana: 아무것도 없음.
      await a.backend.chat.sendText(rooms['Bo']!, 'Bo 에게');
      net.advance(const Duration(seconds: 1));
      final long = '${'가' * 100}\n둘째 줄';
      await a.backend.chat.sendText(rooms['Chris']!, long);
      await settle(a);
      var list = await a.backend.chat.chats();
      expect(list.map((c) => c.name).toList(), ['Chris', 'Bo', 'Dana']);
      expect(list[0].preview, '가' * previewMaxCodePoints);
      expect(list[0].lastKind, 'text');
      expect(list[0].earliestTtl, 86400);
      expect(list[1].preview, 'Bo 에게');
      expect(list[1].earliestTtl, 3600);
      expect(list[1].earliestExpiresAt, isNotNull);
      expect(list[2].cleared, isTrue);
      expect(list[2].lastSortAt, isNull);
      // 1시간 뒤: Bo 방은 사라진 대화가 되어 아래로(방 만든 때 늦은 순: Dana, Bo).
      net.advance(const Duration(hours: 1));
      list = await a.backend.chat.chats();
      expect(list.map((c) => c.name).toList(), ['Chris', 'Dana', 'Bo']);
      expect(list[2].cleared, isTrue);
      expect(list[2].preview, isNull);
      expect(list[2].earliestExpiresAt, isNull);
    });

    test('chat_changes_on_receive_send_and_expiry', () async {
      final p = await pair(net, ttl: 3600);
      final seen = <String?>[];
      final sub = p.chatA.changes.listen((c) => seen.add(c.roomId));
      await p.chatB.sendText(p.roomB, '알림');
      await settle(p.b);
      await p.a.fetch();
      await Future<void>.delayed(Duration.zero);
      expect(seen, contains(p.roomA));
      seen.clear();
      await p.chatA.sendText(p.roomA, '답');
      await settle(p.a);
      await Future<void>.delayed(Duration.zero);
      expect(seen, contains(p.roomA));
      seen.clear();
      net.advance(const Duration(hours: 1, seconds: 1));
      await p.a.boot.engine.sweep();
      await Future<void>.delayed(Duration.zero);
      expect(seen, contains(null), reason: '만료 sweep 은 모든 방');
      await sub.cancel();
    });
  });

  group('S6a 넓은 검정 고침', () {
    // 1번: 오프라인에서 한 방에 두 통이 쌓여 앞 통이 다시 보내기를 기다리는 동안, 실제 시간이 흘러도 보내기 예약이
    // 0ms 로 헛돌지 않는다(시계는 멈춰 있으니 고치기 전에는 0.7초에 수천 번 돌았다).
    test('sender_no_busy_loop_when_room_head_backing_off', () async {
      final p = await pair(net);
      final sender = p.b.backend.sender;
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '하나');
      await settle(p.b);
      await p.chatB.sendText(p.roomB, '둘');
      await settle(p.b);
      final items = await p.b.boot.storage.outbox.all();
      expect(items, hasLength(2));
      expect(items.first.nextTry, greaterThan(p.b.boot.storage.nowMs()));
      expect(items.last.nextTry, lessThanOrEqualTo(p.b.boot.storage.nowMs()));
      final sentBefore = net.server.sentBodies.length;
      final rounds = sender.flushRounds;
      sender.start();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(
        sender.flushRounds - rounds,
        lessThanOrEqualTo(2),
        reason: '앞 통의 차례(1초 뒤) 전에는 다시 훑지 않음',
      );
      expect(sender.retryScheduled, isTrue);
      expect(net.server.sentBodies.length, sentBefore);
      // 앞 통의 차례가 오면(실제 시간 약 1초 뒤 예약이 깸) 둘 다 차례대로 나간다.
      net.advance(const Duration(seconds: 1));
      for (var i = 0; i < 60; i++) {
        if ((await p.b.boot.storage.outbox.all()).isEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      sender.stop();
      expect(await outboxRows(p.b), 0);
      expect(sender.flushRounds - rounds, lessThanOrEqualTo(4));
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), ['하나', '둘']);
    });

    // 2번: 404 로 "더 보낼 수 없음"이 된 방도 상대가 보낸 글을 받으면 풀린다.
    test('peer_gone_cleared_when_peer_writes_again', () async {
      final p = await pair(net);
      net.server.sendFailures.add((404, 'unknown_recipient'));
      await p.chatB.sendText(p.roomB, '닿지 않음');
      await settle(p.b);
      expect((await p.b.boot.storage.rooms.get(p.roomB))!.peerGone, isTrue);
      final seen = <String?>[];
      final sub = p.chatB.changes.listen((c) => seen.add(c.roomId));
      await p.chatA.sendText(p.roomA, '돌아왔어');
      await settle(p.a);
      await p.b.fetch();
      await Future<void>.delayed(Duration.zero);
      expect(seen, contains(p.roomB));
      await sub.cancel();
      expect((await p.b.boot.storage.rooms.get(p.roomB))!.peerGone, isFalse);
      expect((await p.chatB.chats()).single.peerGone, isFalse);
      expect(await p.chatB.sendText(p.roomB, '다시'), SendResult.queued);
      await settle(p.b);
      await p.a.fetch();
      expect(await bodies(p.a, p.roomA), contains('다시'));
      // 차단한 상대의 글로는 풀지 않는다.
      net.server.sendFailures.add((404, 'unknown_recipient'));
      await p.chatB.sendText(p.roomB, '또 닿지 않음');
      await settle(p.b);
      final room = (await p.b.boot.storage.rooms.get(p.roomB))!;
      expect(room.peerGone, isTrue);
      await p.b.boot.storage.contacts.setBlocked(room.contactId, true);
      await p.chatA.sendText(p.roomA, '차단 중');
      await settle(p.a);
      await p.b.fetch();
      expect((await p.b.boot.storage.rooms.get(p.roomB))!.peerGone, isTrue);
    });

    // 3번: 다시 보내기가 상태를 읽은 뒤 그사이 보내기가 끝나 sent 가 되면, 새로 암호화해 또 보내지 않는다.
    test('retry_race_with_send_success_does_not_reencrypt', () async {
      final p = await pair(net);
      net.server.sendFailures.add((507, 'mailbox_full'));
      await p.chatB.sendText(p.roomB, '경쟁');
      await settle(p.b);
      final m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.failed);
      final s = p.b.boot.storage;
      final room = (await s.rooms.get(p.roomB))!;
      final contact = (await s.contacts.get(room.contactId))!;
      final ver = await s.db.query('sessions', columns: ['id', 'ver']);
      final gate = Completer<void>();
      final holding = Completer<void>();
      // 상대 잠금을 잡아 다시 보내기를 "읽은 뒤·저장 전"에 세운다.
      final held = p.b.boot.envelopes.withPeerLock(contact.lockKey, () async {
        holding.complete();
        await gate.future;
      });
      await holding.future;
      final retrying = p.chatB.retry(m.id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await s.messages.setStatus(m.id, MessageStatus.sent);
      gate.complete();
      await held;
      expect(await retrying, SendResult.queued);
      expect(await outboxRows(p.b), 0, reason: '새 봉투를 넣지 않음');
      expect(
        await s.db.query('sessions', columns: ['id', 'ver']),
        ver,
        reason: '세션 상태도 그대로',
      );
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sent);
      // markResending 은 sent 를 sending 으로 되돌리지 않는다.
      expect(
        await s.messages.markResending(
          m.id,
          resendExpiresAt: s.nowMs() + 3600000,
          ttl: 3600,
        ),
        isFalse,
      );
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sent);
    });

    // 4번: "30초 넘게 보내는 중" 판단용 시각은 다시 보내기를 누를 때마다 새로.
    test('sending_since_resets_on_retry', () async {
      final p = await pair(net);
      final s = p.b.boot.storage;
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '기다림');
      await settle(p.b);
      var m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.sending);
      expect(m.sendingSince, m.createdAt);
      net.advance(const Duration(minutes: 2));
      net.server.sendFailures.add((503, 'internal'));
      expect(await p.chatB.retry(m.id), SendResult.queued);
      await settle(p.b);
      m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.sending);
      expect(m.sendingSince, s.nowMs());
      expect(m.createdAt, lessThan(m.sendingSince!));
      // failed → 다시 보내기도 새로.
      await s.outbox.deleteByRoom(p.roomB);
      await s.messages.setStatus(m.id, MessageStatus.failed);
      net.advance(const Duration(minutes: 3));
      expect(await p.chatB.retry(m.id), SendResult.queued);
      m = await onlyMessage(p.b, p.roomB);
      expect(m.sendingSince, s.nowMs());
      await settle(p.b);
      await p.a.fetch();
      final got = (await p.chatA.messages(p.roomA)).single;
      expect(got.sendingSince, isNull, reason: '받은 것은 없음');
    });

    // 5번: 429 의 Retry-After 보다 일찍 다시 보내지 않는다(최대 1시간).
    test('sender_honors_retry_after', () async {
      final p = await pair(net);
      final s = p.b.boot.storage;
      net.server.sendFailures.add((503, 'internal'));
      await p.chatB.sendText(p.roomB, '한도');
      await settle(p.b);
      final probe = ProbeApi(p.b.api);
      final sender = EnvelopeSender(storage: s, api: probe);
      for (final (ra, want) in [
        (const Duration(minutes: 10), const Duration(minutes: 10)),
        (const Duration(hours: 5), maxRetryAfterWait),
      ]) {
        net.advance(const Duration(minutes: 61));
        probe.sendThrows.add(
          ApiException(ApiErrorKind.rateLimited, status: 429, retryAfter: ra),
        );
        await sender.flush();
        final item = (await s.outbox.all()).single;
        expect(item.nextTry - s.nowMs(), want.inMilliseconds, reason: '$ra');
        final calls = probe.sendCalls;
        net.advance(want - const Duration(seconds: 1));
        await sender.flush();
        expect(probe.sendCalls, calls, reason: 'Retry-After 전에는 안 보냄');
      }
      net.advance(const Duration(seconds: 1));
      await sender.flush();
      expect(await outboxRows(p.b), 0);
      expect((await onlyMessage(p.b, p.roomB)).status, MessageStatus.sent);
    });

    // 6번: 다시 해도 같은 4xx(413·415 등)는 실패로, 408·3xx 는 다시.
    test('sender_final_on_other_4xx', () async {
      for (final f in [(413, 'too_large'), (415, 'unsupported')]) {
        final p = await pair(net);
        net.server.sendFailures.add(f);
        await p.chatB.sendText(p.roomB, '큼');
        await settle(p.b);
        expect(
          (await onlyMessage(p.b, p.roomB)).status,
          MessageStatus.failed,
          reason: '$f',
        );
        expect(await outboxRows(p.b), 0);
      }
      for (final f in [
        (408, 'timeout'),
        (302, 'moved'),
        (502, 'bad_gateway'),
      ]) {
        final p = await pair(net);
        net.server.sendFailures.add(f);
        await p.chatB.sendText(p.roomB, '다시');
        await settle(p.b);
        expect(
          (await onlyMessage(p.b, p.roomB)).status,
          MessageStatus.sending,
          reason: '$f',
        );
        expect(await outboxRows(p.b), 1);
      }
    });

    // 8번: 메시지 행이 없는 hello 가 507 이면 버리지 않고, 같은 방의 뒤 글도 hello 뒤에 간다.
    test('hello_full_keeps_order_no_silent_loss', () async {
      final a = await Device.create(net, 'Alex');
      final b = await Device.create(net, '민지');
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      net.server.sendFailures.add((507, 'mailbox_full'));
      final roomB = await b.backend.connect((c as CardFresh).card);
      await b.backend.sender.flush();
      expect(await b.backend.chat.sendText(roomB, '먼저 쓴 글'), SendResult.queued);
      await settle(b);
      expect(net.server.sentBodies, isEmpty);
      expect(await outboxRows(b), 2);
      final m = await onlyMessage(b, roomB);
      expect(m.status, MessageStatus.sending, reason: '조용히 sent 가 되지 않음');
      net.advance(const Duration(seconds: 1));
      await b.backend.sender.flush();
      expect(await outboxRows(b), 0);
      await a.fetch();
      final roomA = (await a.backend.rooms()).single.id;
      expect(await bodies(a, roomA), ['먼저 쓴 글']);
      expect((await onlyMessage(b, roomB)).status, MessageStatus.sent);
    });

    // 11번: 지우기 신호를 저장하지 못하면 내 기기에서도 지우지 않는다.
    test('delete_for_everyone_save_failure_keeps_local', () async {
      final p = await pair(net);
      await p.chatB.sendText(p.roomB, '남음');
      await settle(p.b);
      final m = await onlyMessage(p.b, p.roomB);
      final s = p.b.boot.storage;
      await s.db.delete('sessions');
      expect(await p.chatB.deleteForEveryone(m.id), DeleteResult.failed);
      expect(await bodies(p.b, p.roomB), ['남음']);
      expect(await outboxRows(p.b), 0);
      // 더 보낼 수 없는 방은 내 기기에서만.
      await s.rooms.setPeerGone(p.roomB, true);
      expect(
        await p.chatB.deleteForEveryone(m.id),
        DeleteResult.thisDeviceOnly,
      );
      expect(await bodies(p.b, p.roomB), isEmpty);
    });
  });
}
