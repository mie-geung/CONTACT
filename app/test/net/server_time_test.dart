// 서버 시각으로 최고 시각 올리기·낮추기(PROTOCOL 9장). 경계값을 표로 확인한다.
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

const int t = 1766307600000;
const int min = 60000;

class _Control implements HighWaterControl {
  _Control(this.clock);
  final MonotonicClock clock;
  final List<String> calls = [];
  bool fail = false;

  @override
  int get highWaterMs => clock.highWaterMs;

  @override
  Future<void> raiseTo(int ms) async {
    calls.add('raise $ms');
    clock.raiseHighWaterTo(ms);
    calls.add('save');
    calls.add('sweep');
    if (fail) throw StateError('disk');
  }

  @override
  Future<void> lowerTo(int ms) async {
    calls.add('lower $ms');
    clock.lowerHighWaterTo(ms);
    calls.add('save');
    calls.add('scheduleNext');
  }
}

void main() {
  test('high_water_raised_from_server_time', () {
    // (서버, 기기, 최고 시각, 왕복) → 결과
    final table = <(int, int, int, int, HighWaterDecision)>[
      // 최고 시각 + 5분보다 늦으면 올림(앱이 멈춘 동안 흐른 시간).
      (
        t + 5 * min + 1,
        t - 3 * 3600000,
        t,
        100,
        const RaiseHighWater(t + 5 * min + 1),
      ),
      (
        t + 2 * 3600000,
        t - 9 * 3600000,
        t,
        100,
        const RaiseHighWater(t + 2 * 3600000),
      ),
      // 경계: 정확히 5분은 그대로.
      (t + 5 * min, t, t, 100, const KeepHighWater()),
      // 왕복 2초 경계.
      (t + 10 * min, t, t, 2000, const RaiseHighWater(t + 10 * min)),
      (t + 10 * min, t, t, 2001, const KeepHighWater()),
      (t + 10 * min, t, t, -1, const KeepHighWater()),
    ];
    for (final (srv, dev, hw, rtt, want) in table) {
      expect(
        decideHighWater(tSrv: srv, tDev: dev, hw: hw, rttMs: rtt),
        want,
        reason: '($srv, $dev, $hw, $rtt)',
      );
    }
  });

  test('high_water_lowered_only_with_server_time', () {
    final table = <(int, int, int, int, HighWaterDecision)>[
      // 기기 시계가 서버와 맞고 최고 시각이 10분 넘게 미래 → max(기기, 서버)로 낮춤.
      (t, t + 2 * min, t + 3 * 3600000, 100, const LowerHighWater(t + 2 * min)),
      (t, t - 2 * min, t + 3 * 3600000, 100, const LowerHighWater(t)),
      // 경계: 최고 시각이 정확히 10분 미래면 그대로, 1ms 넘으면 낮춤.
      (t, t, t + 10 * min, 100, const KeepHighWater()),
      (t, t, t + 10 * min + 1, 100, const LowerHighWater(t)),
      // 기기 시계가 서버와 5분 넘게 다르면 낮추지 않음(경계 5분은 낮춤).
      (t, t + 5 * min + 1, t + 3 * 3600000, 100, const KeepHighWater()),
      (t, t - 5 * min - 1, t + 3 * 3600000, 100, const KeepHighWater()),
      (t, t + 5 * min, t + 3 * 3600000, 100, const LowerHighWater(t + 5 * min)),
      // 왕복 2초 넘으면 아무것도 안 함.
      (t, t, t + 3 * 3600000, 2001, const KeepHighWater()),
      // 서버 시각이 늘 기준: 기기만 미래로 가 있으면(서버와 안 맞음) 그대로.
      (t, t + 3 * 3600000, t + 3 * 3600000, 100, const KeepHighWater()),
    ];
    for (final (srv, dev, hw, rtt, want) in table) {
      expect(
        decideHighWater(tSrv: srv, tDev: dev, hw: hw, rttMs: rtt),
        want,
        reason: '($srv, $dev, $hw, $rtt)',
      );
    }
  });

  test('ServerTime.observe: 올리기 → 저장 → sweep, offset 은 고친 뒤 시계로', () async {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t);
    final c = _Control(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    // 앱이 3시간 멈춰 있었고 기기 시계는 되감김 → 서버가 3시간 뒤를 알려 줌.
    await st.observe(serverNow: t + 3 * 3600000, rttMs: 300);
    expect(c.calls, ['raise ${t + 3 * 3600000}', 'save', 'sweep']);
    expect(clock.nowMs(), t + 3 * 3600000);
    expect(st.offsetMs, 0);
    // 왕복 2초 넘음 → 아무것도.
    c.calls.clear();
    await st.observe(serverNow: t + 9 * 3600000, rttMs: 2500);
    expect(c.calls, isEmpty);
    // 저장이 실패해도 offset 은 잰다(요청은 실패시키지 않음).
    c.fail = true;
    await st.observe(serverNow: t + 4 * 3600000, rttMs: 10);
    expect(st.offsetMs, 0);
    expect(st.measured, isTrue);
  });

  test('ServerTime.observe: 낮추기 → 저장 → 타이머', () async {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    // 기기 시계가 하루 앞으로 갔다 돌아와 최고 시각이 미래에 묶임.
    final clock = MonotonicClock(device, highWaterMs: t + 86400000);
    final c = _Control(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    await st.observe(serverNow: t + 1000, rttMs: 50);
    expect(c.calls, ['lower ${t + 1000}', 'save', 'scheduleNext']);
    expect(clock.highWaterMs, t + 1000);
    expect(st.offsetMs, 0);
    expect(st.serverNowMs(), t + 1000);
  });

  test('X-Contact-Now 읽기: 10진수만', () {
    expect(parseServerNow('1766307600000'), 1766307600000);
    expect(parseServerNow('0'), 0);
    for (final bad in [
      null,
      '',
      '-1',
      '+1',
      '01',
      '1.5',
      ' 1',
      '1e3',
      '99999999999999999',
    ]) {
      expect(parseServerNow(bad), isNull, reason: bad);
    }
  });

  test('clock_skew 본문 now 로 offset', () {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final st = ServerTime(clock: device, deviceClock: device);
    expect(st.measured, isFalse);
    st.adoptSkewNow(t - 3600000);
    expect(st.offsetMs, -3600000);
    expect(st.serverNowMs(), t - 3600000);
  });
}
