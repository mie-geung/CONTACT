// 서버 시각으로 최고 시각 올리기·낮추기(PROTOCOL 9장). 경계값을 표로 확인한다.
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

const int t = 1766307600000; // 2025-12-21 09:00 UTC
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

  int maxSeen = 0;

  @override
  Future<int> maxServerSeen() async => maxSeen;

  @override
  Future<void> recordServerSeen(int ms) async {
    if (ms > maxSeen) maxSeen = ms;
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
    for (final bad in [
      null,
      '',
      '0',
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

  test('server_now_out_of_range_ignored', () async {
    // 16자리·Dart DateTime 한계·0·범위 바로 밖 → 읽기에서 버림.
    for (final bad in [
      '9999999999999999',
      '8640000000000000',
      '0',
      '${minServerNowMs - 1}',
      '${maxServerNowMs + 1}',
    ]) {
      expect(parseServerNow(bad), isNull, reason: bad);
    }
    expect(parseServerNow('$minServerNowMs'), minServerNowMs);
    expect(parseServerNow('$maxServerNowMs'), maxServerNowMs);
    // 판단 함수도 범위 밖이면 그대로.
    expect(
      decideHighWater(tSrv: 8640000000000000, tDev: t, hw: t, rttMs: 10),
      const KeepHighWater(),
    );
    // observe 에 바로 넣어도 최고 시각·offset 이 그대로이고, 다음 정상 값은 쓴다.
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t);
    final c = _Control(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    for (final v in [9999999999999999, 8640000000000000, 0]) {
      await st.observe(serverNow: v, rttMs: 10);
      st.adoptSkewNow(v);
    }
    expect(c.calls, isEmpty);
    expect(clock.highWaterMs, t);
    expect(st.measured, isFalse);
    expect(st.serverNowMs(), t);
    await st.observe(serverNow: t + 1000, rttMs: 10);
    expect(st.serverNowMs(), t + 1000);
  });

  test('lower_never_below_max_seen_server_time', () async {
    // 표: 낮출 곳은 max(기기, 서버, 본 적 있는 최대 서버 시각).
    final table = <(int, int, int, int, HighWaterDecision)>[
      // 본 적 있는 값이 더 크면 거기까지만.
      (t, t, t + 3 * 3600000, t + 3600000, const LowerHighWater(t + 3600000)),
      // 본 적 있는 값이 최고 시각 이상이면 낮추지 않음.
      (t, t, t + 3 * 3600000, t + 3 * 3600000, const KeepHighWater()),
      (t, t, t + 3 * 3600000, t + 4 * 3600000, const KeepHighWater()),
      // 본 적 있는 값이 작으면 예전과 같음.
      (t, t, t + 3 * 3600000, t - 3600000, const LowerHighWater(t)),
    ];
    for (final (srv, dev, hw, seen, want) in table) {
      expect(
        decideHighWater(tSrv: srv, tDev: dev, hw: hw, rttMs: 10, maxSeen: seen),
        want,
        reason: '($srv, $dev, $hw, $seen)',
      );
    }

    // 장면(검정 H3): 정상 응답으로 t 를 본 뒤, 30분 지나 기기 시계를 30일 되감고 서버 응답을
    // 되감은 시각으로 위조 → 최고 시각은 본 적 있는 t 아래로 내려가지 않는다.
    const day = 86400000;
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t);
    final c = _Control(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    await st.observe(serverNow: t, rttMs: 10);
    expect(c.maxSeen, t);
    device.advance(const Duration(minutes: 30));
    clock.now();
    device.set(device.now().subtract(const Duration(days: 30)));
    await st.observe(serverNow: t + 30 * min - 30 * day, rttMs: 10);
    expect(clock.highWaterMs, greaterThanOrEqualTo(t));
    // 본 적 있는 값은 줄지 않는다.
    expect(c.maxSeen, t);
  });

  test('미래로 위조한 서버 시각은 "본 적 있는 최대"로 기록하지 않음', () async {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t);
    final c = _Control(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    // 기기 시계와 맞지 않는 미래 값: 올리기는 하지만(받아들인 한계) 기록은 안 함.
    await st.observe(serverNow: t + 365 * 86400000, rttMs: 10);
    expect(c.maxSeen, 0);
    // 그래서 다음 정상 응답에서 낮추기로 돌아온다.
    await st.observe(serverNow: t + 1000, rttMs: 10);
    expect(clock.highWaterMs, t + 1000);
    expect(c.maxSeen, t + 1000);
    // 왕복 2초 넘으면 기록 안 함.
    await st.observe(serverNow: t + 2000, rttMs: 2001);
    expect(c.maxSeen, t + 1000);
  });

  test('동시에 온 observe 는 하나씩 차례로', () async {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t);
    final c = _SlowControl(clock);
    final st = ServerTime(clock: clock, deviceClock: device, control: c);
    final a = st.observe(serverNow: t + 3600000, rttMs: 10);
    final b = st.observe(serverNow: t + 7200000, rttMs: 10);
    await Future.wait([a, b]);
    expect(c.events, [
      'start ${t + 3600000}',
      'end ${t + 3600000}',
      'start ${t + 7200000}',
      'end ${t + 7200000}',
    ]);
  });
}

class _SlowControl implements HighWaterControl {
  _SlowControl(this.clock);
  final MonotonicClock clock;
  final List<String> events = [];

  @override
  int get highWaterMs => clock.highWaterMs;

  @override
  Future<void> raiseTo(int ms) async {
    events.add('start $ms');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    clock.raiseHighWaterTo(ms);
    events.add('end $ms');
  }

  @override
  Future<void> lowerTo(int ms) async {}

  @override
  Future<int> maxServerSeen() async => 0;

  @override
  Future<void> recordServerSeen(int ms) async {}
}
