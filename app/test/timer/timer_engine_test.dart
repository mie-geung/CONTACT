// 방 시간 바꾸기(S8) 엔진 시험: 실제 저장소 두 벌 + 메모리 가짜 서버 + 가짜 시계.
// 요청·수락·거절·취소가 두 기기 DB 에 같은 결과를 남기는지, 봉투 ttl, 요청 줄 만료, 차단·더 보낼 수 없음,
// 새 대화 기본 시간, 지우기 신호 ttl(S6a 넓은 검정 13번)을 본다.

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/data/repos/room_repo.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/chat_helpers.dart';
import '../pairing/pairing_helpers.dart';

const int hour = 3600;
const int day = 86400;
const int week = 604800;

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  Future<Room> roomOf(Device d, String id) async =>
      (await d.boot.storage.rooms.get(id))!;

  // 받기 → (진 쪽 취소가 있으면) 저장·보내기까지.
  Future<void> fetchAll(Device d) async {
    await d.fetch();
    await pumpEventQueue();
    await (d.backend.chat as StorageChatService).timerIdle();
    await settle(d);
  }

  // 받는 편지함의 봉투 ttl(초) 목록(서버가 정한 만료 − 받은 시각).
  List<int> inboxTtls(Device d) => [
    for (final e in net.server.inboxOf(d.id))
      (e.expiresAt - e.serverTs) ~/ 1000,
  ];

  test('messages_after_accept_use_new_ttl', () async {
    final p = await pair(net);
    expect(await p.chatA.requestTimer(p.roomA, hour), TimerResult.queued);
    await settle(p.a);
    expect(inboxTtls(p.b), [day], reason: '요청 봉투 = 지금 방 시간');
    final sumA = (await p.chatA.chat(p.roomA))!;
    expect(sumA.pendingTo, hour);
    expect(sumA.pendingFromMe, isTrue);
    expect(sumA.roomTtl, day);

    await fetchAll(p.b);
    final sumB = (await p.chatB.chat(p.roomB))!;
    expect(sumB.pendingTo, hour);
    expect(sumB.pendingFromMe, isFalse);

    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    final rb = await roomOf(p.b, p.roomB);
    expect(rb.ttl, hour);
    expect(rb.ep, 1);
    expect(rb.pending, isNull);
    expect((await p.chatB.chat(p.roomB))!.roomTtl, hour, reason: '방 머리 글');
    expect(inboxTtls(p.a), [
      day,
    ], reason: '줄일 때 수락 봉투 = 옛 시간(요청이 살아 있는 동안 닿게, 최종 검정 F1)');

    // 수락 뒤 B 가 보내는 글은 새 시간.
    await p.chatB.sendText(p.roomB, '새 시간');
    await settle(p.b);
    expect(inboxTtls(p.a), [day, hour]);
    expect((await p.chatB.messages(p.roomB)).single.ttl, hour);

    await fetchAll(p.a);
    final ra = await roomOf(p.a, p.roomA);
    expect(ra.ttl, hour);
    expect(ra.ep, 1);
    expect(ra.pending, isNull);
    expect((await p.chatA.messages(p.roomA)).single.ttl, hour);
    await p.chatA.sendText(p.roomA, '나도');
    await settle(p.a);
    expect(inboxTtls(p.b), [hour]);
  });

  test('messages_in_flight_keep_old_ttl', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    // 수락 전에 저장된 글은 서버가 잠시 받지 않아 outbox 에서 기다린다.
    net.server.sendFailures.add((503, 'internal'));
    await p.chatB.sendText(p.roomB, '수락 전');
    await settle(p.b);
    await p.chatB.acceptTimer(p.roomB);
    await settle(p.b);
    net.advance(const Duration(seconds: 2));
    await settle(p.b);
    // 앞 = 수락 전 글(옛 시간), 뒤 = 수락 봉투(줄일 때는 옛 시간, 최종 검정 F1).
    expect(inboxTtls(p.a), [day, day], reason: '먼저 저장된 글은 옛 시간 그대로');
    final mine = (await p.chatB.messages(p.roomB)).single;
    expect(mine.ttl, day, reason: '이미 있는 메시지 만료는 그대로');
    await p.chatB.sendText(p.roomB, '수락 뒤');
    await settle(p.b);
    expect(inboxTtls(p.a), [day, day, hour], reason: '수락 뒤 글은 새 시간, 순서도 그대로');
  });

  test('decline_and_cancel_clear_both', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, week);
    await settle(p.a);
    await fetchAll(p.b);
    expect(await p.chatB.declineTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    expect((await roomOf(p.b, p.roomB)).pending, isNull);
    await fetchAll(p.a);
    expect((await roomOf(p.a, p.roomA)).pending, isNull);
    expect((await roomOf(p.a, p.roomA)).hiddenPending, isNull);
    expect((await roomOf(p.a, p.roomA)).ttl, day);

    await p.chatA.requestTimer(p.roomA, week);
    await settle(p.a);
    await fetchAll(p.b);
    expect(await p.chatA.cancelTimer(p.roomA), TimerResult.queued);
    await settle(p.a);
    expect((await p.chatA.chat(p.roomA))!.pendingTo, isNull);
    await fetchAll(p.b);
    expect((await p.chatB.chat(p.roomB))!.pendingTo, isNull);
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.noRequest);
    expect((await roomOf(p.b, p.roomB)).ttl, day);
  });

  test('cannot_request_while_pending_and_same_value', () async {
    final p = await pair(net);
    expect(await p.chatA.requestTimer(p.roomA, day), TimerResult.same);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    expect(await p.chatA.requestTimer(p.roomA, week), TimerResult.busy);
    await fetchAll(p.b);
    expect(await p.chatB.requestTimer(p.roomB, week), TimerResult.busy);
    expect(net.server.inboxOf(p.a.id), isEmpty);
  });

  test('cancel_accept_race_converges', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatB.acceptTimer(p.roomB);
    await settle(p.b);
    // A 는 수락을 받기 전에 취소한다.
    expect(await p.chatA.cancelTimer(p.roomA), TimerResult.queued);
    await settle(p.a);
    final hidden = (await roomOf(p.a, p.roomA)).hiddenPending;
    expect(hidden, isNotNull, reason: '숨은 내 요청');
    expect(
      (await p.chatA.chat(p.roomA))!.pendingTo,
      isNull,
      reason: '화면 줄은 사라짐',
    );
    await fetchAll(p.a);
    await fetchAll(p.b);
    final ra = await roomOf(p.a, p.roomA);
    final rb = await roomOf(p.b, p.roomB);
    expect(ra.ttl, hour);
    expect(rb.ttl, hour);
    expect(ra.ep, rb.ep);
    expect(ra.hiddenPending, isNull);
  });

  test('simultaneous_requests_smaller_id_wins_both_sides', () async {
    final p = await pair(net);
    // B 가 A 에게서 무엇이든 한 통 받아 두어 두 쪽 모두 보통 봉투로 보내게 한다.
    await p.chatA.sendText(p.roomA, '안녕');
    await settle(p.a);
    await fetchAll(p.b);
    final aSmaller = compareBytes(p.a.keys.deviceId, p.b.keys.deviceId) < 0;
    expect(await p.chatA.requestTimer(p.roomA, hour), TimerResult.queued);
    expect(await p.chatB.requestTimer(p.roomB, week), TimerResult.queued);
    await settle(p.a);
    await settle(p.b);
    await fetchAll(p.a);
    await fetchAll(p.b);
    await fetchAll(p.a);
    await fetchAll(p.b);
    final ra = (await roomOf(p.a, p.roomA)).pending!;
    final rb = (await roomOf(p.b, p.roomB)).pending!;
    expect(ra.req, rb.req, reason: '두 기기에 같은 요청이 남음');
    expect(ra.to, aSmaller ? hour : week);
    expect(ra.fromMe, aSmaller);
    expect(rb.fromMe, !aSmaller);
    // 진 쪽이 수락 → 두 기기 같은 시간.
    final loser = aSmaller ? p.b : p.a;
    final loserRoom = aSmaller ? p.roomB : p.roomA;
    expect(await loser.backend.chat.acceptTimer(loserRoom), TimerResult.queued);
    await settle(loser);
    await fetchAll(p.a);
    await fetchAll(p.b);
    final fa = await roomOf(p.a, p.roomA);
    final fb = await roomOf(p.b, p.roomB);
    expect(fa.ttl, aSmaller ? hour : week);
    expect(fb.ttl, fa.ttl);
    expect(fb.ep, fa.ep);
    expect(fa.pending, isNull);
    expect(fb.pending, isNull);
  });

  test('simultaneous_winner_cancels_first_loser_cancel_clears', () async {
    final p = await pair(net);
    await p.chatA.sendText(p.roomA, '안녕');
    await settle(p.a);
    await fetchAll(p.b);
    final aSmaller = compareBytes(p.a.keys.deviceId, p.b.keys.deviceId) < 0;
    final win = aSmaller ? p.a : p.b;
    final lose = aSmaller ? p.b : p.a;
    final winRoom = aSmaller ? p.roomA : p.roomB;
    final loseRoom = aSmaller ? p.roomB : p.roomA;
    await win.backend.chat.requestTimer(winRoom, hour);
    await lose.backend.chat.requestTimer(loseRoom, week);
    await settle(win);
    await settle(lose);
    // 진 쪽이 이긴 요청을 받음 → 자기 요청에 취소 신호.
    await fetchAll(lose);
    expect((await roomOf(lose, loseRoom)).pending!.fromMe, isFalse);
    // 이긴 쪽은 진 요청을 받기 전에 자기 요청을 취소.
    await win.backend.chat.cancelTimer(winRoom);
    await settle(win);
    // 이긴 쪽은 진 요청(보임)과 진 쪽 취소를 차례로 받는다 → 아무것도 남지 않음.
    await fetchAll(win);
    await fetchAll(lose);
    expect((await win.backend.chat.chat(winRoom))!.pendingTo, isNull);
    expect((await lose.backend.chat.chat(loseRoom))!.pendingTo, isNull);
    expect((await roomOf(win, winRoom)).ttl, day);
    expect((await roomOf(lose, loseRoom)).ttl, day);
  });

  test('received_request_expiry_like_message', () async {
    final p = await pair(net, ttl: hour);
    final sent = p.a.boot.storage.nowMs();
    await p.chatA.requestTimer(p.roomA, day);
    await settle(p.a);
    net.advance(const Duration(minutes: 30));
    await fetchAll(p.b);
    final got = (await p.chatB.chat(p.roomB))!;
    expect(got.pendingTo, day);
    // 서버가 받은 때 + 1시간(처리한 때 + 1시간이 아님).
    expect(got.pendingExpiresAt! - sent, lessThanOrEqualTo(hour * 1000 + 1000));
    net.advance(const Duration(minutes: 31));
    expect((await p.chatB.chat(p.roomB))!.pendingTo, isNull);
    expect((await p.chatA.chat(p.roomA))!.pendingTo, isNull);
    await p.a.boot.engine.sweep();
    await p.b.boot.engine.sweep();
    for (final d in [p.a, p.b]) {
      final rows = await d.boot.storage.db.query(
        'rooms',
        columns: ['pending_req', 'pending_to', 'pending_expires_at'],
      );
      expect(
        rows.single.values.every((v) => v == null),
        isTrue,
        reason: '흔적 없음',
      );
    }
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.noRequest);
  });

  test('blocked_contact_timer_ignored', () async {
    final p = await pair(net);
    final rb = await roomOf(p.b, p.roomB);
    await p.b.boot.storage.contacts.setBlocked(rb.contactId, true);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    expect((await roomOf(p.b, p.roomB)).pending, isNull);
    expect(p.b.inbox(), 0, reason: '처리하고 ack');
  });

  test('peer_gone_cannot_request', () async {
    final p = await pair(net);
    await p.a.boot.storage.rooms.setPeerGone(p.roomA, true);
    expect(
      await p.chatA.requestTimer(p.roomA, hour),
      TimerResult.recipientGone,
    );
    expect((await roomOf(p.a, p.roomA)).pending, isNull);
    expect(await p.a.boot.storage.db.query('outbox'), isEmpty);
  });

  test('default_ttl_used_for_card', () async {
    final a = await Device.create(net, 'Alex');
    final b = await Device.create(net, '민지');
    await a.boot.storage.settings.setInt(SettingKeys.defaultTtl, week);
    final qr = await a.backend.createQr();
    final opk = (await a.boot.storage.db.query('opks')).single;
    expect(opk['card_ttl'], week);
    final c = await b.backend.check(qr.text);
    final roomB = await b.backend.connect((c as dynamic).card);
    await b.backend.sender.flush();
    await a.fetch();
    expect((await b.boot.storage.rooms.get(roomB))!.ttl, week);
    expect((await a.boot.storage.rooms.list()).single.ttl, week);
    // 이상한 값이면 기본 24시간.
    await a.boot.storage.settings.setString(SettingKeys.defaultTtl, '99');
    await a.backend.createQr();
    final rows = await a.boot.storage.db.query('opks', orderBy: 'created');
    expect(rows.map((r) => r['card_ttl']), contains(day));
  });

  test('delete_ttl_covers_target_after_ttl_shrink', () async {
    final p = await pair(net, ttl: week);
    // B 가 7일 방에서 글을 보낸다. A 는 아직 받지 않는다(꺼져 있음).
    await p.chatB.sendText(p.roomB, '오래 남는 글');
    await settle(p.b);
    final target = (await p.chatB.messages(p.roomB)).single;
    expect(target.ttl, week);
    // 방 시간을 1시간으로 줄인다(B 가 요청, A 가 수락).
    await p.chatB.requestTimer(p.roomB, hour);
    await settle(p.b);
    await fetchAll(p.a);
    await p.chatA.acceptTimer(p.roomA);
    await settle(p.a);
    await fetchAll(p.b);
    expect((await roomOf(p.b, p.roomB)).ttl, hour);
    // A 는 글을 아직 받지 않았다(편지함에 있음). 이제 B 가 모두에게서 지운다.
    expect(await p.chatB.deleteForEveryone(target.id), DeleteResult.everyone);
    final outbox = (await p.b.boot.storage.outbox.all()).single;
    expect(outbox.ttl, week, reason: '대상의 남은 시간(약 7일)을 덮는 값');
    expect(outbox.expiresAt, greaterThanOrEqualTo(target.expiresAt));
    await settle(p.b);
    final deleteEnv = net.server.inboxOf(p.a.id).last;
    expect((deleteEnv.expiresAt - deleteEnv.serverTs) ~/ 1000, week);
    // A 가 2시간 뒤에(1시간 방 시간보다 오래) 받아도 지우기가 남아 있어 대상이 지워진다.
    net.advance(const Duration(hours: 2));
    await fetchAll(p.a);
    expect(await p.chatA.messages(p.roomA), isEmpty);
    // 남은 시간이 짧은 대상은 짧은 ttl.
    await p.chatB.sendText(p.roomB, '1시간 글');
    await settle(p.b);
    final short = (await p.chatB.messages(p.roomB)).single;
    await p.chatB.deleteForEveryone(short.id);
    expect(
      (net.server.inboxOf(p.a.id).last.expiresAt -
              net.server.inboxOf(p.a.id).last.serverTs) ~/
          1000,
      hour,
    );
  });

  // S8 넓은 검정 1번(R1): 요청 봉투가 늦게 올라가도 요청한 쪽 요청 만료가 서버가 받은 때 + ttl 로 늘어나,
  // 받는 쪽 줄과 같은 때 사라진다. 그 사이 수락하면 두 기기가 같은 시간.
  test('request_expiry_extends_from_upload_time', () async {
    final p = await pair(net, ttl: hour);
    for (var i = 0; i < 200; i++) {
      net.server.sendFailures.add((503, 'internal'));
    }
    final pressed = p.a.boot.storage.nowMs();
    expect(await p.chatA.requestTimer(p.roomA, day), TimerResult.queued);
    await settle(p.a);
    expect(
      (await roomOf(p.a, p.roomA)).pending!.expiresAt,
      pressed + hour * 1000,
    );
    net.advance(const Duration(minutes: 50));
    net.server.sendFailures.clear();
    await settle(p.a); // 50분 늦게 올라감
    final uploaded = net.server.inboxOf(p.b.id).single.serverTs;
    final mine = (await roomOf(p.a, p.roomA)).pending!;
    expect(mine.expiresAt, uploaded + hour * 1000, reason: '서버가 받은 때 + ttl');
    await fetchAll(p.b);
    final theirs = (await roomOf(p.b, p.roomB)).pending!;
    expect(theirs.expiresAt, mine.expiresAt, reason: '두 기기 요청 만료가 같음');
    net.advance(const Duration(minutes: 20)); // 누른 때부터는 70분, 올라간 때부터는 20분
    expect(
      (await p.chatA.chat(p.roomA))!.pendingTo,
      day,
      reason: 'A 에도 아직 살아 있음',
    );
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    await fetchAll(p.a);
    final ra = await roomOf(p.a, p.roomA);
    final rb = await roomOf(p.b, p.roomB);
    expect(rb.ttl, day);
    expect(ra.ttl, day, reason: '두 기기 같은 시간');
    expect(ra.ep, rb.ep);
  });

  test('request_expiry_extends_hidden_too', () async {
    // 늦게 올라가는 동안 취소해 숨은 요청이 되어도, 올라간 때로 늘어나 늦게 온 수락을 받는다.
    final p = await pair(net, ttl: hour);
    for (var i = 0; i < 200; i++) {
      net.server.sendFailures.add((503, 'internal'));
    }
    await p.chatA.requestTimer(p.roomA, day);
    await settle(p.a);
    net.advance(const Duration(minutes: 50));
    net.server.sendFailures.clear();
    await settle(p.a);
    await fetchAll(p.b);
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    expect(await p.chatA.cancelTimer(p.roomA), TimerResult.queued);
    await settle(p.a);
    net.advance(const Duration(minutes: 20));
    expect((await roomOf(p.a, p.roomA)).hiddenPending, isNotNull);
    await fetchAll(p.a);
    await fetchAll(p.b);
    expect((await roomOf(p.a, p.roomA)).ttl, day);
    expect((await roomOf(p.b, p.roomB)).ttl, day);
  });

  // S8 넓은 검정 2번(R3): 대상 글이 늦게 올라간 뒤 지워도 지우기 봉투가 서버에서 대상보다 먼저 사라지지 않는다.
  test('delete_ttl_covers_late_uploaded_target', () async {
    final p = await pair(net, ttl: week);
    for (var i = 0; i < 400; i++) {
      net.server.sendFailures.add((503, 'internal'));
    }
    await p.chatB.sendText(p.roomB, '늦게 올라가는 글');
    await settle(p.b);
    net.advance(const Duration(hours: 3));
    net.server.sendFailures.clear();
    await settle(p.b);
    final target = (await p.chatB.messages(p.roomB)).single;
    final targetEnv = net.server.inboxOf(p.a.id).single;
    net.advance(const Duration(days: 5, hours: 21, minutes: 30));
    expect(await p.chatB.deleteForEveryone(target.id), DeleteResult.everyone);
    await settle(p.b);
    final delEnv = net.server.inboxOf(p.a.id).last;
    expect(delEnv.expiresAt, greaterThanOrEqualTo(targetEnv.expiresAt));
    // A 가 대상 만료 직전에 받아도 글이 지워진다.
    net.advance(const Duration(hours: 1));
    await fetchAll(p.a);
    expect(await p.chatA.messages(p.roomA), isEmpty);
  });

  // S8 넓은 검정 3번: 수락을 누른 뒤 저장 전에 상대 취소가 도착하면(트랜잭션 안 다시 읽기) 아무것도 바꾸지 않는다.
  test('accept_after_cancel_arrived_does_nothing', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatA.cancelTimer(p.roomA);
    await settle(p.a);
    final svcB = p.chatB as StorageChatService;
    var hooked = 0;
    svcB.debugBeforeTimerSave = () async {
      hooked++;
      await p.b.fetch(); // 첫 판단 뒤, 저장 전에 취소가 도착
    };
    final before = await roomOf(p.b, p.roomB);
    expect(before.pending, isNotNull);
    final outboxBefore = (await p.b.boot.storage.outbox.all()).length;
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.noRequest);
    expect(hooked, 1);
    svcB.debugBeforeTimerSave = null;
    final after = await roomOf(p.b, p.roomB);
    expect(after.ttl, day);
    expect(after.ep, 0);
    expect(after.pending, isNull);
    expect(
      (await p.b.boot.storage.outbox.all()).length,
      outboxBefore,
      reason: '수락 신호를 넣지 않음',
    );
    await settle(p.b);
    await fetchAll(p.a);
    final ra = await roomOf(p.a, p.roomA);
    expect(ra.ttl, day);
    expect(ra.ep, 0);
  });

  test('request_raced_by_incoming_request_busy', () async {
    final p = await pair(net);
    await p.chatA.sendText(p.roomA, '안녕');
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    final svcB = p.chatB as StorageChatService;
    svcB.debugBeforeTimerSave = () => p.b.fetch();
    expect(await p.chatB.requestTimer(p.roomB, week), TimerResult.busy);
    svcB.debugBeforeTimerSave = null;
    final rb = await roomOf(p.b, p.roomB);
    expect(rb.pending!.fromMe, isFalse, reason: '받은 요청만 남음');
    expect(rb.pending!.to, hour);
  });

  test('decline_raced_by_cancel_no_request', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatA.cancelTimer(p.roomA);
    await settle(p.a);
    final svcB = p.chatB as StorageChatService;
    svcB.debugBeforeTimerSave = () => p.b.fetch();
    expect(await p.chatB.declineTimer(p.roomB), TimerResult.noRequest);
    svcB.debugBeforeTimerSave = null;
    expect((await roomOf(p.b, p.roomB)).pending, isNull);
  });

  test('cancel_raced_by_accept_no_request', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatB.acceptTimer(p.roomB);
    await settle(p.b);
    final svcA = p.chatA as StorageChatService;
    svcA.debugBeforeTimerSave = () => p.a.fetch();
    expect(await p.chatA.cancelTimer(p.roomA), TimerResult.noRequest);
    svcA.debugBeforeTimerSave = null;
    final ra = await roomOf(p.a, p.roomA);
    expect(ra.ttl, hour, reason: '수락이 먼저 적용됨');
    expect(ra.pending, isNull);
    expect(ra.hiddenPending, isNull);
  });

  test('timer_signals_not_logged_as_messages', () async {
    final p = await pair(net);
    await p.chatA.requestTimer(p.roomA, hour);
    await settle(p.a);
    await fetchAll(p.b);
    await p.chatB.acceptTimer(p.roomB);
    await settle(p.b);
    await fetchAll(p.a);
    for (final d in [p.a, p.b]) {
      expect(
        await d.boot.storage.db.query('messages'),
        isEmpty,
        reason: '말풍선 없음',
      );
    }
  });

  // S8 최종 검정 F1: 시간을 줄이는 요청을 상대가 곧 수락했는데, 요청한 쪽이 새(짧은) 시간보다 오래 앱을 열지
  // 않았다. 수락 봉투가 새 시간으로 서버에서 먼저 사라지면 요청한 쪽만 옛 시간에 남아, 그 뒤 그쪽 글이 합의보다
  // 오래 남는다. 수락 봉투 ttl = max(옛, 새) 이므로 요청이 살아 있는 동안 늘 닿는다.
  test('shrink_accept_reaches_requester_away_longer_than_new_ttl', () async {
    final p = await pair(net); // 24시간 방
    expect(await p.chatA.requestTimer(p.roomA, hour), TimerResult.queued);
    await settle(p.a);
    await fetchAll(p.b);
    net.advance(const Duration(minutes: 1));
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    net.advance(const Duration(hours: 2)); // A 는 2시간 동안 앱을 열지 않음
    await fetchAll(p.a);
    final ra = await roomOf(p.a, p.roomA);
    final rb = await roomOf(p.b, p.roomB);
    expect(rb.ttl, hour);
    expect(ra.ttl, hour, reason: '두 기기 같은 시간');
    expect(ra.ep, rb.ep);
    expect(ra.pending, isNull, reason: '요청 줄도 사라짐');
    await p.chatA.sendText(p.roomA, '줄인 뒤');
    await settle(p.a);
    expect(inboxTtls(p.b), [hour], reason: 'A 의 다음 글도 새 시간');
  });

  test('grow_accept_envelope_uses_new_ttl', () async {
    final p = await pair(net, ttl: hour);
    await p.chatA.requestTimer(p.roomA, day);
    await settle(p.a);
    await fetchAll(p.b);
    expect(await p.chatB.acceptTimer(p.roomB), TimerResult.queued);
    await settle(p.b);
    expect(inboxTtls(p.a), [day], reason: '늘릴 때 수락 봉투 = 새 시간');
  });
}
