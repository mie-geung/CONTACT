// 방 시간 바꾸기 상태 기계(S8, PROTOCOL 10장) 순수 시험. 두 기기를 상태 두 개로 흉내 내어 신호를 주고받는다.

import 'package:contact/src/features/timer/timer_state.dart';
import 'package:flutter_test/flutter_test.dart';

const int day = 86400;
const int hour = 3600;
const int week = 604800;
const int t0 = 1000000000;

/// 받은 쪽에서 요청 줄 만료(시험에서는 보낸 때 + ttl 과 같게 둠).
int expOf(TimerRoom sender, int now) => now + sender.ttl * 1000;

/// 한 기기의 신호 [out] 을 상대 상태 [r] 에 적용한다(받기).
TimerStep deliver(
  TimerRoom r,
  TimerOut out, {
  required int now,
  required bool senderSmaller,
}) {
  switch (out.signal) {
    case TimerSignal.request:
      return receiveRequest(
        r,
        req: out.req,
        to: out.to!,
        expiresAt: now + out.envelopeTtl * 1000,
        peerWins: senderSmaller,
        nowMs: now,
      );
    case TimerSignal.accept:
      return receiveAccept(
        r,
        req: out.req,
        to: out.to!,
        ep: out.ep,
        nowMs: now,
      );
    case TimerSignal.decline:
      return receiveDecline(r, req: out.req, nowMs: now);
    case TimerSignal.cancel:
      return receiveCancel(r, req: out.req, nowMs: now);
  }
}

void main() {
  const start = TimerRoom(ttl: day, ep: 0);

  test('request_creates_pending', () {
    final s = requestChange(start, to: hour, req: 'r1', nowMs: t0);
    expect(s.ok, isTrue);
    expect(s.changed, isTrue);
    final p = s.room.pending!;
    expect(p.fromMe, isTrue);
    expect(p.to, hour);
    expect(p.expiresAt, t0 + day * 1000, reason: '내 요청 만료 = 보낸 때 + 지금 방 시간');
    expect(s.out!.signal, TimerSignal.request);
    expect(s.out!.envelopeTtl, day, reason: '요청 봉투는 지금 방 시간');
    expect(s.out!.ep, 0);
    expect(s.room.ttl, day, reason: '요청만으로는 시간이 바뀌지 않음');
  });

  test('cannot_request_while_pending', () {
    final a = requestChange(start, to: hour, req: 'r1', nowMs: t0).room;
    final again = requestChange(a, to: week, req: 'r2', nowMs: t0 + 1);
    expect(again.refusal, TimerRefusal.busy);
    expect(again.out, isNull);
    expect(again.room, a);
    // 받은 요청이 있어도 못 보냄.
    final got = receiveRequest(
      start,
      req: 'x',
      to: week,
      expiresAt: t0 + 1000,
      peerWins: false,
      nowMs: t0,
    ).room;
    expect(
      requestChange(got, to: hour, req: 'r3', nowMs: t0).refusal,
      TimerRefusal.busy,
    );
    // 숨은 내 요청(취소함)은 막지 않는다.
    final hidden = cancelChange(a, nowMs: t0 + 2).room;
    expect(
      requestChange(hidden, to: week, req: 'r4', nowMs: t0 + 3).ok,
      isTrue,
    );
  });

  test('request_same_as_current_rejected', () {
    expect(
      requestChange(start, to: day, req: 'r', nowMs: t0).refusal,
      TimerRefusal.same,
    );
    expect(
      requestChange(start, to: 1234, req: 'r', nowMs: t0).refusal,
      TimerRefusal.badValue,
    );
  });

  test('accept_applies_on_send', () {
    final got = receiveRequest(
      start,
      req: 'r1',
      to: hour,
      expiresAt: t0 + day * 1000,
      peerWins: false,
      nowMs: t0,
    );
    expect(got.changed, isTrue);
    final s = acceptChange(got.room, nowMs: t0 + 5);
    expect(s.ok, isTrue);
    expect(s.room.ttl, hour, reason: '보내는 순간 적용');
    expect(s.room.ep, 1);
    expect(s.room.pending, isNull);
    expect(s.out!.signal, TimerSignal.accept);
    expect(s.out!.envelopeTtl, day, reason: '줄일 때 수락 봉투는 옛 시간(최종 검정 F1)');
    expect(s.out!.ep, 1);
    expect(s.out!.req, 'r1');
    // 받은 요청이 없으면 수락할 것이 없다.
    expect(acceptChange(start, nowMs: t0).refusal, TimerRefusal.noRequest);
    // 내 요청은 내가 수락할 수 없다.
    final mine = requestChange(start, to: hour, req: 'm', nowMs: t0).room;
    expect(acceptChange(mine, nowMs: t0).refusal, TimerRefusal.noRequest);
  });

  test('accept_received_applies_when_req_matches', () {
    final a = requestChange(start, to: week, req: 'r1', nowMs: t0).room;
    final s = receiveAccept(a, req: 'r1', to: week, ep: 1, nowMs: t0 + 10);
    expect(s.changed, isTrue);
    expect(s.room.ttl, week);
    expect(s.room.ep, 1);
    expect(s.room.pending, isNull);
  });

  test('accept_with_wrong_req_ignored', () {
    final a = requestChange(start, to: week, req: 'r1', nowMs: t0).room;
    final s = receiveAccept(a, req: 'other', to: week, ep: 1, nowMs: t0 + 10);
    expect(s.changed, isFalse);
    expect(s.room, a);
    // 요청이 없을 때 온 수락도 무시(상대가 혼자 정할 수 없음).
    expect(
      receiveAccept(start, req: 'r1', to: week, ep: 1, nowMs: t0).room,
      start,
    );
  });

  test('accept_with_wrong_to_ignored', () {
    final a = requestChange(start, to: week, req: 'r1', nowMs: t0).room;
    final s = receiveAccept(a, req: 'r1', to: hour, ep: 1, nowMs: t0 + 10);
    expect(s.room, a, reason: '상대가 다른 값을 정할 수 없게');
  });

  test('accept_huge_ep_capped', () {
    // 악의적 상대가 u32 끝값 ep 로 수락해도 판은 한 칸만 오른다(내 다음 수락 ep + 1 이 넘치지 않게).
    final a = requestChange(start, to: week, req: 'r1', nowMs: t0).room;
    final s = receiveAccept(
      a,
      req: 'r1',
      to: week,
      ep: 0xFFFFFFFF,
      nowMs: t0 + 10,
    );
    expect(s.room.ttl, week);
    expect(s.room.ep, 1);
    // 받은 ep 가 지금보다 작으면 지금 그대로.
    const high = TimerRoom(ttl: day, ep: 5);
    final b = requestChange(high, to: week, req: 'r2', nowMs: t0).room;
    expect(
      receiveAccept(b, req: 'r2', to: week, ep: 2, nowMs: t0 + 10).room.ep,
      5,
    );
  });

  test('decline_clears', () {
    final a = requestChange(start, to: hour, req: 'r1', nowMs: t0);
    final bGot = deliver(start, a.out!, now: t0 + 1, senderSmaller: true);
    final bDecl = declineChange(bGot.room, nowMs: t0 + 2);
    expect(bDecl.room.pending, isNull);
    expect(bDecl.room.ttl, day);
    expect(bDecl.out!.signal, TimerSignal.decline);
    final aAfter = deliver(
      a.room,
      bDecl.out!,
      now: t0 + 3,
      senderSmaller: false,
    );
    expect(aAfter.room.pending, isNull);
    expect(aAfter.room.ttl, day);
    expect(aAfter.changed, isTrue);
    // 다른 요청의 거절은 무시.
    expect(receiveDecline(a.room, req: 'x', nowMs: t0).room, a.room);
  });

  test('cancel_clears_both_sides', () {
    final a = requestChange(start, to: hour, req: 'r1', nowMs: t0);
    final bGot = deliver(start, a.out!, now: t0 + 1, senderSmaller: true);
    final aCancel = cancelChange(a.room, nowMs: t0 + 2);
    expect(aCancel.out!.signal, TimerSignal.cancel);
    expect(aCancel.room.visible(t0 + 2), isNull, reason: '내 화면 줄은 사라짐');
    expect(aCancel.room.pending!.hidden, isTrue, reason: '숨은 내 요청으로 남음');
    final bAfter = deliver(
      bGot.room,
      aCancel.out!,
      now: t0 + 3,
      senderSmaller: true,
    );
    expect(bAfter.room.pending, isNull);
    expect(bAfter.changed, isTrue);
    // 숨은 것은 원래 만료에 사라진다.
    expect(aCancel.room.alive(t0 + day * 1000).pending, isNull);
  });

  test('cancel_accept_race_converges', () {
    // A 가 요청, B 가 수락을 보낸 뒤에 A 의 취소가 B 에 닿는다(엇갈림).
    final a = requestChange(start, to: hour, req: 'r1', nowMs: t0);
    final bGot = deliver(start, a.out!, now: t0 + 1, senderSmaller: true);
    final bAcc = acceptChange(bGot.room, nowMs: t0 + 2);
    final aCancel = cancelChange(a.room, nowMs: t0 + 3);
    final bAfter = deliver(
      bAcc.room,
      aCancel.out!,
      now: t0 + 4,
      senderSmaller: true,
    );
    final aAfter = deliver(
      aCancel.room,
      bAcc.out!,
      now: t0 + 5,
      senderSmaller: false,
    );
    expect(bAfter.room.ttl, hour);
    expect(aAfter.room.ttl, hour, reason: '숨은 내 요청이 늦은 수락을 받아들임');
    expect(aAfter.room.ep, bAfter.room.ep);
    expect(aAfter.room.pending, isNull);
    expect(bAfter.room.pending, isNull);
  });

  group('simultaneous_requests_smaller_id_wins_both_sides', () {
    for (final cancelFirst in [false, true]) {
      test(cancelFirst ? '이긴 쪽이 먼저 취소' : '보통', () {
        // A = 작은 ID, B = 큰 ID. 둘이 동시에 요청.
        final a = requestChange(start, to: hour, req: 'ra', nowMs: t0);
        final b = requestChange(start, to: week, req: 'rb', nowMs: t0);
        var aRoom = a.room;
        var bRoom = b.room;
        final outs = <TimerOut>[];
        // B 가 A 의 요청을 받음: B 가 짐 → A 요청으로 바꾸고 자기 요청에 취소를 보냄.
        final bGot = deliver(bRoom, a.out!, now: t0 + 1, senderSmaller: true);
        bRoom = bGot.room;
        expect(bRoom.visible(t0 + 1)!.req, 'ra');
        expect(bRoom.visible(t0 + 1)!.fromMe, isFalse);
        expect(bGot.out!.signal, TimerSignal.cancel);
        expect(bGot.out!.req, 'rb');
        outs.add(bGot.out!);
        if (cancelFirst) {
          // A 가 B 의 요청을 받기 전에 자기 요청을 취소함.
          final c = cancelChange(aRoom, nowMs: t0 + 2);
          aRoom = c.room;
          bRoom = deliver(bRoom, c.out!, now: t0 + 3, senderSmaller: true).room;
        }
        // A 가 B 의 요청을 받음.
        aRoom = deliver(aRoom, b.out!, now: t0 + 4, senderSmaller: false).room;
        // 진 쪽 취소가 A 에 닿음.
        aRoom = deliver(
          aRoom,
          outs.single,
          now: t0 + 5,
          senderSmaller: false,
        ).room;
        if (cancelFirst) {
          expect(aRoom.visible(t0 + 5), isNull);
          expect(bRoom.visible(t0 + 5), isNull);
        } else {
          final pa = aRoom.visible(t0 + 5)!;
          final pb = bRoom.visible(t0 + 5)!;
          expect(pa.req, 'ra');
          expect(pa.fromMe, isTrue);
          expect(pb.req, 'ra');
          expect(pb.fromMe, isFalse);
          // B 가 수락 → 두 기기 같은 결과.
          final acc = acceptChange(bRoom, nowMs: t0 + 6);
          aRoom = deliver(
            aRoom,
            acc.out!,
            now: t0 + 7,
            senderSmaller: false,
          ).room;
          expect(aRoom, acc.room);
          expect(aRoom.ttl, hour);
        }
      });
    }
  });

  test('received_request_replaces_received', () {
    final got = receiveRequest(
      start,
      req: 'r1',
      to: hour,
      expiresAt: t0 + 1000,
      peerWins: false,
      nowMs: t0,
    ).room;
    final again = receiveRequest(
      got,
      req: 'r2',
      to: week,
      expiresAt: t0 + 2000,
      peerWins: false,
      nowMs: t0 + 1,
    ).room;
    expect(again.pending!.req, 'r2');
    expect(again.pending!.to, week);
  });

  test('received_request_same_as_current_accepted', () {
    final got = receiveRequest(
      start,
      req: 'r1',
      to: day,
      expiresAt: t0 + 1000,
      peerWins: false,
      nowMs: t0,
    );
    expect(got.room.pending!.to, day, reason: '어긋난 두 기기를 수락으로 맞출 수 있게');
    final acc = acceptChange(got.room, nowMs: t0 + 1);
    expect(acc.room.ttl, day);
    expect(acc.room.ep, 1);
  });

  test('request_expires_with_ttl', () {
    final a = requestChange(
      const TimerRoom(ttl: hour, ep: 0),
      to: day,
      req: 'r1',
      nowMs: t0,
    ).room;
    expect(a.visible(t0 + hour * 1000 - 1), isNotNull);
    expect(a.visible(t0 + hour * 1000), isNull);
    // 만료 뒤에는 새 요청을 보낼 수 있고, 늦은 수락은 무시된다(PROTOCOL 10장 한계).
    expect(
      requestChange(a, to: week, req: 'r2', nowMs: t0 + hour * 1000).ok,
      isTrue,
    );
    expect(
      receiveAccept(
        a,
        req: 'r1',
        to: day,
        ep: 1,
        nowMs: t0 + hour * 1000,
      ).changed,
      isFalse,
    );
    // 이미 지난 요청은 받지 않는다.
    expect(
      receiveRequest(
        start,
        req: 'x',
        to: hour,
        expiresAt: t0,
        peerWins: false,
        nowMs: t0,
      ).room.pending,
      isNull,
    );
    // 받은 요청이 만료되면 수락할 수 없다.
    final got = receiveRequest(
      start,
      req: 'y',
      to: hour,
      expiresAt: t0 + 10,
      peerWins: false,
      nowMs: t0,
    ).room;
    expect(acceptChange(got, nowMs: t0 + 10).refusal, TimerRefusal.noRequest);
  });

  test('delete_ttl_is_target_ttl', () {
    expect(deleteTtlFor(hour), hour);
    expect(deleteTtlFor(day), day);
    expect(deleteTtlFor(week), week);
    expect(deleteTtlFor(null), week, reason: '모르면 가장 긴 값');
    expect(deleteTtlFor(5), week, reason: '이상한 값이면 가장 긴 값');
  });

  test('ttl_key_values', () {
    expect(ttlKey(hour), 'hour');
    expect(ttlKey(day), 'day');
    expect(ttlKey(week), 'week');
  });
}
