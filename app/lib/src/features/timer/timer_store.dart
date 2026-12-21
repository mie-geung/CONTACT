// 방 시간 상태 기계([timer_state.dart])와 DB(rooms 표)·payload 를 잇는 도우미(S8).

import 'package:sqflite/sqflite.dart';

import '../../crypto/payload.dart';
import '../../data/repos/room_repo.dart';
import '../../data/storage.dart';
import 'timer_state.dart';

/// DB 의 방 → 상태 기계의 방(보이는 요청 또는 숨은 내 요청).
TimerRoom timerRoomOf(Room r) {
  final p = r.pending ?? r.hiddenPending;
  return TimerRoom(
    ttl: r.ttl,
    ep: r.ep,
    pending: p == null
        ? null
        : TimerPending(
            req: p.req,
            to: p.to,
            fromMe: p.fromMe,
            expiresAt: p.expiresAt,
            hidden: p.hidden,
          ),
  );
}

/// 상태 기계의 새 상태 [after] 를 방 [roomId] 에 쓴다([before] = 읽은 상태). 같은 트랜잭션 [ex] 안에서 부른다.
Future<void> writeTimerRoom(
  Storage s,
  DatabaseExecutor ex,
  String roomId,
  TimerRoom before,
  TimerRoom after,
) async {
  if (after.ttl != before.ttl || after.ep != before.ep) {
    // 시간·판이 바뀜(요청도 함께 지워짐).
    await s.rooms.setTtl(roomId, ttl: after.ttl, ep: after.ep, ex: ex);
  }
  final p = after.pending;
  if (p == null) {
    await s.rooms.clearPending(roomId, ex: ex);
  } else if (p != before.pending ||
      after.ttl != before.ttl ||
      after.ep != before.ep) {
    await s.rooms.setPending(
      roomId,
      PendingRequest(
        req: p.req,
        to: p.to,
        fromMe: p.fromMe,
        expiresAt: p.expiresAt,
        hidden: p.hidden,
      ),
      ex: ex,
    );
  }
}

/// 보낼 신호 → payload.
Payload timerPayload(TimerOut out, {required String id, required int at}) {
  switch (out.signal) {
    case TimerSignal.request:
      return TimerRequestPayload(
        id: id,
        at: at,
        ttl: out.envelopeTtl,
        ep: out.ep,
        req: out.req,
        to: out.to!,
      );
    case TimerSignal.accept:
      return TimerAcceptPayload(
        id: id,
        at: at,
        ttl: out.envelopeTtl,
        ep: out.ep,
        req: out.req,
        to: out.to!,
      );
    case TimerSignal.decline:
      return TimerDeclinePayload(
        id: id,
        at: at,
        ttl: out.envelopeTtl,
        ep: out.ep,
        req: out.req,
      );
    case TimerSignal.cancel:
      return TimerCancelPayload(
        id: id,
        at: at,
        ttl: out.envelopeTtl,
        ep: out.ep,
        req: out.req,
      );
  }
}
