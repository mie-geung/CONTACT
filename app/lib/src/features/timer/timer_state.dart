// 방 시간 바꾸기 상태 기계(PROTOCOL 10장, S8). 순수 함수만 — DB·화면·시계를 모른다(시각은 넘겨받음).
//
// 방 상태 = 지금 시간(ttl, 초), 판(ep), 요청(pending: 없음 | 내 요청 | 받은 요청 | 숨은 내 요청).
// - 보이는 요청이 있을 때만 화면에 작은 한 줄이 보이고, 그동안 새 요청은 보낼 수 없다.
// - 숨은 내 요청(제안): 내가 취소한 요청을 원래 만료까지 남겨 둔 것. 화면에도, 새 요청 막기에도 쓰이지 않고,
//   취소가 닿기 전에 상대가 이미 보낸 수락이 오면 그 수락을 받아들이는 데만 쓴다(취소-수락 엇갈림 때 두 기기를
//   맞춤).
// - 동시 요청: 내 요청이 보이는데 상대 요청이 오면 device_id 바이트가 작은 쪽 요청만 남는다. 진 쪽은 자기 요청에
//   취소 신호를 보낸다(제안) — 이긴 쪽이 그사이 자기 요청을 취소하고 진 요청을 받아들였을 때 어긋나지 않게.
// - 수락 받기는 `req` 와 `to` 가 모두 내 요청과 같을 때만 적용한다(상대가 다른 값을 정할 수 없게).
//
// 각 함수는 [TimerStep] 을 돌려준다: 새 상태, 보낼 신호(있으면), 화면이 바뀌는지, 안 되는 이유(있으면).

import 'package:meta/meta.dart';

/// 방 시간으로 쓸 수 있는 값(초).
const List<int> timerTtls = [3600, 86400, 604800];

/// 시간 바꾸기 요청 하나.
@immutable
class TimerPending {
  const TimerPending({
    required this.req,
    required this.to,
    required this.fromMe,
    required this.expiresAt,
    this.hidden = false,
  }) : assert(!hidden || fromMe);

  /// 요청 ID(b64u 16바이트).
  final String req;

  /// 바꾸려는 시간(초).
  final int to;

  /// 내가 보낸 요청인지.
  final bool fromMe;

  /// 사라지는 때(내 시계 ms).
  final int expiresAt;

  /// 숨은 내 요청(내가 취소함 — 늦게 온 수락만 받아들임).
  final bool hidden;

  TimerPending hide() => TimerPending(
    req: req,
    to: to,
    fromMe: true,
    expiresAt: expiresAt,
    hidden: true,
  );

  @override
  bool operator ==(Object other) =>
      other is TimerPending &&
      other.req == req &&
      other.to == to &&
      other.fromMe == fromMe &&
      other.expiresAt == expiresAt &&
      other.hidden == hidden;

  @override
  int get hashCode => Object.hash(req, to, fromMe, expiresAt, hidden);

  @override
  String toString() =>
      'TimerPending(to: $to, fromMe: $fromMe, hidden: $hidden)';
}

/// 방의 시간 상태.
@immutable
class TimerRoom {
  const TimerRoom({required this.ttl, required this.ep, this.pending});

  final int ttl;
  final int ep;

  /// 요청(만료된 것은 넣지 않는다 — 부르는 쪽이 [alive] 로 거름).
  final TimerPending? pending;

  /// [nowMs] 에 살아 있는 요청만 남긴 상태.
  TimerRoom alive(int nowMs) {
    final p = pending;
    if (p == null || p.expiresAt > nowMs) return this;
    return TimerRoom(ttl: ttl, ep: ep);
  }

  /// 화면에 보이는 요청(숨은 것·만료된 것 제외).
  TimerPending? visible(int nowMs) {
    final p = pending;
    if (p == null || p.hidden || p.expiresAt <= nowMs) return null;
    return p;
  }

  TimerRoom withPending(TimerPending? p) =>
      TimerRoom(ttl: ttl, ep: ep, pending: p);

  @override
  bool operator ==(Object other) =>
      other is TimerRoom &&
      other.ttl == ttl &&
      other.ep == ep &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(ttl, ep, pending);

  @override
  String toString() => 'TimerRoom(ttl: $ttl, ep: $ep, pending: $pending)';
}

/// 보낼 신호의 종류.
enum TimerSignal { request, accept, decline, cancel }

/// 보낼 신호 하나. [envelopeTtl] = 이 봉투의 사라지는 시간(payload `ttl`), [ep] = payload `ep`.
@immutable
class TimerOut {
  const TimerOut({
    required this.signal,
    required this.req,
    required this.envelopeTtl,
    required this.ep,
    this.to,
  });

  final TimerSignal signal;
  final String req;
  final int envelopeTtl;
  final int ep;

  /// request·accept 의 `to`.
  final int? to;

  @override
  bool operator ==(Object other) =>
      other is TimerOut &&
      other.signal == signal &&
      other.req == req &&
      other.envelopeTtl == envelopeTtl &&
      other.ep == ep &&
      other.to == to;

  @override
  int get hashCode => Object.hash(signal, req, envelopeTtl, ep, to);

  @override
  String toString() => 'TimerOut($signal, to: $to, ttl: $envelopeTtl)';
}

/// 안 되는 이유.
enum TimerRefusal {
  /// 이미 답을 기다리는 요청이 있음.
  busy,

  /// 지금 시간과 같음.
  same,

  /// 쓸 수 없는 값.
  badValue,

  /// 답할 요청이 없음(사라졌거나 내 것이 아님).
  noRequest,
}

/// 한 걸음의 결과.
@immutable
class TimerStep {
  const TimerStep(this.room, {this.out, this.changed = false, this.refusal});

  const TimerStep.refuse(this.room, this.refusal) : out = null, changed = false;

  /// 새 상태.
  final TimerRoom room;

  /// 보낼 신호.
  final TimerOut? out;

  /// 화면(방 머리·요청 줄)이 바뀌는지.
  final bool changed;

  /// 안 되면 이유(그때 상태는 그대로).
  final TimerRefusal? refusal;

  bool get ok => refusal == null;
}

// ---------------------------------------------------------------- 내가 하는 일

/// 요청 보내기: 보이는 요청이 없고, [to] 가 세 값 중 하나이며 지금과 다를 때만. 봉투 ttl = 지금 방 시간,
/// 내 요청의 만료 = 지금 + 방 시간.
TimerStep requestChange(
  TimerRoom room, {
  required int to,
  required String req,
  required int nowMs,
}) {
  final r = room.alive(nowMs);
  if (!timerTtls.contains(to)) {
    return TimerStep.refuse(r, TimerRefusal.badValue);
  }
  if (r.visible(nowMs) != null) return TimerStep.refuse(r, TimerRefusal.busy);
  if (to == r.ttl) return TimerStep.refuse(r, TimerRefusal.same);
  final p = TimerPending(
    req: req,
    to: to,
    fromMe: true,
    expiresAt: nowMs + r.ttl * 1000,
  );
  return TimerStep(
    r.withPending(p),
    out: TimerOut(
      signal: TimerSignal.request,
      req: req,
      envelopeTtl: r.ttl,
      ep: r.ep,
      to: to,
    ),
    changed: true,
  );
}

/// 수락 보내기: 받은 요청이 살아 있을 때만. 보내는 순간 `ttl = to`, `ep += 1`, 요청 지움.
/// 봉투 ttl = max(옛 시간, 새 시간)(S8 최종 검정 F1): 시간을 **줄일** 때 수락 봉투를 새(짧은) 시간으로 보내면,
/// 요청한 쪽이 새 시간보다 오래(요청 만료보다는 짧게) 앱을 열지 않았을 때 수락이 서버에서 먼저 사라져 요청한
/// 쪽만 옛 시간에 남는다(그 뒤 그쪽 글이 합의보다 오래 남음). 요청한 쪽 요청은 늦어도 "요청이 올라간 때 + 옛
/// 시간"에 사라지고 수락은 그보다 늦게 올라가므로, 옛 시간 이상이면 요청이 살아 있는 동안 늘 닿는다.
TimerStep acceptChange(TimerRoom room, {required int nowMs}) {
  final r = room.alive(nowMs);
  final p = r.visible(nowMs);
  if (p == null || p.fromMe) {
    return TimerStep.refuse(r, TimerRefusal.noRequest);
  }
  final ep = r.ep + 1;
  return TimerStep(
    TimerRoom(ttl: p.to, ep: ep),
    out: TimerOut(
      signal: TimerSignal.accept,
      req: p.req,
      envelopeTtl: p.to > r.ttl ? p.to : r.ttl,
      ep: ep,
      to: p.to,
    ),
    changed: true,
  );
}

/// 거절 보내기: 받은 요청이 살아 있을 때만. 요청 지움.
TimerStep declineChange(TimerRoom room, {required int nowMs}) {
  final r = room.alive(nowMs);
  final p = r.visible(nowMs);
  if (p == null || p.fromMe) {
    return TimerStep.refuse(r, TimerRefusal.noRequest);
  }
  return TimerStep(
    r.withPending(null),
    out: TimerOut(
      signal: TimerSignal.decline,
      req: p.req,
      envelopeTtl: r.ttl,
      ep: r.ep,
    ),
    changed: true,
  );
}

/// 취소 보내기: 내 요청이 보일 때만. 요청은 숨은 내 요청으로 원래 만료까지 남긴다(늦게 온 수락을 받으려고).
TimerStep cancelChange(TimerRoom room, {required int nowMs}) {
  final r = room.alive(nowMs);
  final p = r.visible(nowMs);
  if (p == null || !p.fromMe) {
    return TimerStep.refuse(r, TimerRefusal.noRequest);
  }
  return TimerStep(
    r.withPending(p.hide()),
    out: TimerOut(
      signal: TimerSignal.cancel,
      req: p.req,
      envelopeTtl: r.ttl,
      ep: r.ep,
    ),
    changed: true,
  );
}

// ---------------------------------------------------------------- 받은 신호

/// 요청 받기. [expiresAt] = 그 요청 줄이 사라지는 때(메시지와 같은 규칙, 부르는 쪽이 계산).
/// [peerWins] = 상대 device_id 바이트가 내 것보다 작음(동시 요청에서 상대 요청이 남음).
///
/// - 이미 지난 요청은 무시.
/// - 내 요청이 보이는데 내가 이기면 무시(상대가 자기 요청을 버린다).
/// - 내 요청이 보이는데 상대가 이기면 상대 요청으로 바꾸고, 내 요청에 취소 신호를 보낸다(진 쪽 취소, 제안).
/// - 그 밖(요청 없음·받은 요청·숨은 내 요청)은 상대 요청으로 바꾼다. `to` 가 지금과 같아도 받는다(어긋난 두 기기를
///   수락으로 다시 맞출 수 있게).
TimerStep receiveRequest(
  TimerRoom room, {
  required String req,
  required int to,
  required int expiresAt,
  required bool peerWins,
  required int nowMs,
}) {
  final r = room.alive(nowMs);
  if (expiresAt <= nowMs || !timerTtls.contains(to)) return TimerStep(r);
  final mine = r.visible(nowMs);
  final theirs = TimerPending(
    req: req,
    to: to,
    fromMe: false,
    expiresAt: expiresAt,
  );
  if (mine != null && mine.fromMe) {
    if (!peerWins) return TimerStep(r);
    return TimerStep(
      r.withPending(theirs),
      out: TimerOut(
        signal: TimerSignal.cancel,
        req: mine.req,
        envelopeTtl: r.ttl,
        ep: r.ep,
      ),
      changed: true,
    );
  }
  return TimerStep(r.withPending(theirs), changed: true);
}

/// 수락 받기: `req`·`to` 가 내 요청(보이는 것 또는 숨은 것)과 같을 때만 `ttl = to`. 판(`ep`)은
/// `max(지금, min(받은 ep, 지금 + 1))` — 한 번의 수락으로 판은 많아야 1 오른다. 상대가 아주 큰 `ep`(예: u32
/// 끝값)를 보내 내 다음 수락의 `ep + 1` 이 넘쳐 그 방에서 더는 수락할 수 없게 되는 일을 막는다(S8 넓은 검정 10번).
TimerStep receiveAccept(
  TimerRoom room, {
  required String req,
  required int to,
  required int ep,
  required int nowMs,
}) {
  final r = room.alive(nowMs);
  final p = r.pending;
  if (p == null || !p.fromMe || p.req != req || p.to != to) {
    return TimerStep(r);
  }
  final capped = ep > r.ep + 1 ? r.ep + 1 : ep;
  return TimerStep(
    TimerRoom(ttl: to, ep: capped > r.ep ? capped : r.ep),
    changed: true,
  );
}

/// 거절 받기: 내 요청(숨은 것 포함)과 `req` 가 같으면 지움.
TimerStep receiveDecline(
  TimerRoom room, {
  required String req,
  required int nowMs,
}) {
  final r = room.alive(nowMs);
  final p = r.pending;
  if (p == null || !p.fromMe || p.req != req) return TimerStep(r);
  return TimerStep(r.withPending(null), changed: !p.hidden);
}

/// 취소 받기: 받은 요청과 `req` 가 같으면 지움.
TimerStep receiveCancel(
  TimerRoom room, {
  required String req,
  required int nowMs,
}) {
  final r = room.alive(nowMs);
  final p = r.pending;
  if (p == null || p.fromMe || p.req != req) return TimerStep(r);
  return TimerStep(r.withPending(null), changed: true);
}

/// 방 시간(초) → 화면 글(arb select)의 값. 시트·요청 줄·방 머리·설정이 함께 쓴다(S8 넓은 검정 13번).
String ttlKey(int ttl) => switch (ttl) {
  3600 => 'hour',
  604800 => 'week',
  _ => 'day',
};

/// 지우기 신호(`delete`)의 ttl(초) = **대상 메시지의 ttl**([targetTtl]). 모르거나 이상한 값이면 가장 긴 7일.
/// 지우기는 같은 방 순서상 대상보다 늦게 서버에 올라가므로, 같은 ttl 이면 서버에서 늘 대상보다 늦게(또는 같이)
/// 사라진다 — 대상이 늦게 올라갔어도, 방 시간을 줄인 뒤에도(S6a 넓은 검정 13번 → S8 넓은 검정 2번).
int deleteTtlFor(int? targetTtl) =>
    targetTtl != null && timerTtls.contains(targetTtl)
    ? targetTtl
    : timerTtls.last;
