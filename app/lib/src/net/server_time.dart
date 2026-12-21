// 서버 시각 다루기(PROTOCOL 9장).
//
// 서버는 모든 응답에 `X-Contact-Now`(서버 시계, ms)를 붙인다. 앱은 이것으로 두 가지를 한다.
//
// 1. 시계 차이(offset): `offset = 서버 시각 − 앱 Clock.now()`(응답 받은 순간). 서명 시각
//    `X-Contact-Ts` 를 `Clock.now() + offset` 으로 써서 기기 시계가 틀려도 서버가 받게 한다.
//    메모리에만 둔다.
// 2. 최고 시각(되감기 막기) 고치기:
//    - **올리기**: 서버 시각이 최고 시각 + 5분보다 늦으면 최고 시각을 서버 시각으로 올리고
//      저장한 뒤 지난 것을 지운다(sweep). 앱이 멈춰 있던 동안 흐른 시간을 채워 "강제 종료 →
//      기기 시계 되감기"로 만료된 메시지가 되살아나는 것을 막는다. 5분 여유는 보통의 기기 시계
//      오차로 Clock 이 자꾸 멈추지 않게 하려는 것(되감기로 얻을 수 있는 것은 최대 5분).
//    - **낮추기**: 기기 시계가 서버와 5분 안으로 맞는데 최고 시각이 서버 시각 + 10분보다 미래면
//      (기기 시계가 한 번 크게 앞으로 갔다 돌아온 경우) 최고 시각을 max(기기 시각, 서버 시각)으로
//      낮추고 저장한 뒤 만료 타이머를 다시 건다. 기기 시계가 서버와 맞지 않으면 낮추지 않는다.
//
// 요청을 보낸 때부터 응답 머리를 받은 때까지 2초가 넘은 응답의 시각은 쓰지 않는다(너무 늦게 와서
// 믿을 수 없음). 헤더가 없거나 10진수 정수가 아니면 무시한다.
//
// 한계(받아들임): 서버 시각을 믿는다(TLS 로 우리 서버만 보낼 수 있음). 서버가 미래 시각을 보내면
// 메시지가 일찍 사라질 수 있으나, 서버는 어차피 봉투를 지울 수 있으므로 새 위험은 아니다.

import '../core/clock.dart';

/// 응답 시각을 쓸 수 있는 가장 긴 왕복 시간(ms).
const int maxRoundTripMs = 2000;

/// 최고 시각 올리기 여유(5분).
const int raiseMarginMs = 5 * 60 * 1000;

/// 낮추기: 기기 시계가 서버와 이만큼 안으로 맞아야 함(5분).
const int lowerDeviceAgreeMs = 5 * 60 * 1000;

/// 낮추기: 최고 시각이 서버 시각보다 이만큼 넘게 미래여야 함(10분).
const int lowerMarginMs = 10 * 60 * 1000;

/// 최고 시각을 어떻게 할지.
sealed class HighWaterDecision {
  const HighWaterDecision();
}

/// 그대로 둔다.
final class KeepHighWater extends HighWaterDecision {
  const KeepHighWater();

  @override
  bool operator ==(Object other) => other is KeepHighWater;

  @override
  int get hashCode => 0;

  @override
  String toString() => 'keep';
}

/// [toMs] 로 올린다.
final class RaiseHighWater extends HighWaterDecision {
  const RaiseHighWater(this.toMs);
  final int toMs;

  @override
  bool operator ==(Object other) =>
      other is RaiseHighWater && other.toMs == toMs;

  @override
  int get hashCode => toMs.hashCode;

  @override
  String toString() => 'raise($toMs)';
}

/// [toMs] 로 낮춘다.
final class LowerHighWater extends HighWaterDecision {
  const LowerHighWater(this.toMs);
  final int toMs;

  @override
  bool operator ==(Object other) =>
      other is LowerHighWater && other.toMs == toMs;

  @override
  int get hashCode => toMs.hashCode;

  @override
  String toString() => 'lower($toMs)';
}

/// 최고 시각 판단(순수 함수).
///
/// [tSrv] 서버 시각(`X-Contact-Now`), [tDev] 응답 받은 순간의 **기기 시계**, [hw] 지금 최고 시각,
/// [rttMs] 요청 보낸 때부터 응답 머리까지 걸린 시간.
HighWaterDecision decideHighWater({
  required int tSrv,
  required int tDev,
  required int hw,
  required int rttMs,
}) {
  if (rttMs < 0 || rttMs > maxRoundTripMs) return const KeepHighWater();
  if (tSrv > hw + raiseMarginMs) return RaiseHighWater(tSrv);
  if ((tDev - tSrv).abs() <= lowerDeviceAgreeMs && hw > tSrv + lowerMarginMs) {
    return LowerHighWater(tDev > tSrv ? tDev : tSrv);
  }
  return const KeepHighWater();
}

/// `X-Contact-Now` 헤더 값을 읽는다. 10진수(앞자리 0 없음, 부호 없음)가 아니면 null.
int? parseServerNow(String? value) {
  if (value == null) return null;
  if (!RegExp(r'^(0|[1-9][0-9]{0,15})$').hasMatch(value)) return null;
  return int.parse(value);
}

/// 최고 시각을 실제로 바꾸는 쪽(앱: MonotonicClock + 저장 + 만료 엔진). 테스트는 가짜.
abstract interface class HighWaterControl {
  /// 지금 최고 시각(ms).
  int get highWaterMs;

  /// 올리고 → 저장 → sweep.
  Future<void> raiseTo(int ms);

  /// 낮추고 → 저장 → 만료 타이머 다시.
  Future<void> lowerTo(int ms);
}

/// 서버 시계 차이와 최고 시각 고치기를 맡는다.
class ServerTime {
  ServerTime({required this.clock, required this.deviceClock, this.control});

  /// 앱 시계(실제 앱에서는 MonotonicClock).
  final Clock clock;

  /// 기기 시계(되감기 막기 없는 실제 시계). 낮추기 판단에 쓴다.
  final Clock deviceClock;

  /// 최고 시각을 바꾸는 쪽. 없으면(e2e 등) offset 만 잰다.
  final HighWaterControl? control;

  int _offsetMs = 0;
  bool _measured = false;

  /// 서버 시계 − 앱 시계(ms). 아직 재지 않았으면 0.
  int get offsetMs => _offsetMs;

  /// 서버 시각을 한 번이라도 쟀는지.
  bool get measured => _measured;

  /// 서버 시계에 맞춘 지금 시각(ms). 서명 시각에 쓴다.
  int serverNowMs() => clock.now().millisecondsSinceEpoch + _offsetMs;

  /// `clock_skew` 응답 본문의 `now` 로 offset 만 고친다(왕복 시간과 상관없이, 다시 보내기 전).
  void adoptSkewNow(int serverNow) {
    _offsetMs = serverNow - clock.now().millisecondsSinceEpoch;
    _measured = true;
  }

  /// 응답 하나의 서버 시각을 반영한다. 왕복이 2초를 넘으면 아무것도 하지 않는다.
  /// 최고 시각 저장·sweep 이 실패해도 요청은 실패시키지 않는다(다음 응답에서 다시).
  Future<void> observe({required int serverNow, required int rttMs}) async {
    if (rttMs < 0 || rttMs > maxRoundTripMs) return;
    final c = control;
    if (c != null) {
      final decision = decideHighWater(
        tSrv: serverNow,
        tDev: deviceClock.now().millisecondsSinceEpoch,
        hw: c.highWaterMs,
        rttMs: rttMs,
      );
      try {
        switch (decision) {
          case RaiseHighWater(:final toMs):
            await c.raiseTo(toMs);
          case LowerHighWater(:final toMs):
            await c.lowerTo(toMs);
          case KeepHighWater():
            break;
        }
      } catch (_) {
        // 저장 실패 등. 내용은 남기지 않는다.
      }
    }
    // offset 은 최고 시각을 고친 뒤의 앱 시계로 잰다(올렸다면 Clock.now() 가 바뀌었으므로).
    _offsetMs = serverNow - clock.now().millisecondsSinceEpoch;
    _measured = true;
  }
}
