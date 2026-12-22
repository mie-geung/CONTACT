// 앱 전체가 쓰는 "지금 시각" 공급자.
//
// 시간이 지나면 사라지는 앱이라 시간을 다루는 코드가 많다. 코드 곳곳에서
// DateTime.now() 를 바로 부르면 테스트에서 "24시간 뒤"를 흉내 낼 수 없다.
// 그래서 모든 코드는 Clock 을 받아서 쓰고, 테스트는 FakeClock 을 넣는다.
// 시계를 뒤로 돌려 메시지를 되살리는 것은 [MonotonicClock] 이 막는다(PLAN 2.5, PROTOCOL 9장).

/// 지금 시각을 알려 주는 시계.
abstract interface class Clock {
  /// 지금 시각(UTC).
  DateTime now();
}

/// 기기의 실제 시계.
class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();
}

/// 테스트용 가짜 시계. 사람이 정한 시각을 돌려주고, 원하는 만큼 앞으로 보낼 수 있다.
class FakeClock implements Clock {
  /// [start] 시각에서 시작한다. 들어온 값은 UTC로 바꿔 둔다.
  FakeClock(DateTime start) : _now = start.toUtc();

  DateTime _now;

  @override
  DateTime now() => _now;

  /// 시계를 [by] 만큼 앞으로 보낸다. 음수는 받지 않는다(실수로 되감기 방지).
  void advance(Duration by) {
    if (by.isNegative) {
      throw ArgumentError.value(by, 'by', '음수는 안 됩니다');
    }
    _now = _now.add(by);
  }

  /// 시계를 [to] 로 맞춘다(되감기 상황을 일부러 만들 때도 쓴다).
  void set(DateTime to) {
    _now = to.toUtc();
  }
}

/// 시계 되감기를 막는 시계(PROTOCOL 9장).
///
/// `now() = max(기기 시계, 최고 시각)`. 돌려준 값으로 메모리의 최고 시각을 **매번** 올린다.
/// 그래서 앱이 켜져 있는 동안 사용자가 기기 시계를 뒤로 돌려도 바로 막힌다(저장 전에도).
/// 최고 시각은 앱이 꺼져도 이어지도록 [HighWaterKeeper](S3 저장)가 DB settings 에 저장하고,
/// 다음 실행 때 Bootstrap 이 읽어 [highWaterMs] 로 넣어 준다.
class MonotonicClock implements Clock {
  /// [device] 는 기기 시계(테스트는 FakeClock), [highWaterMs] 는 저장해 둔 최고 시각(ms).
  MonotonicClock(this._device, {int highWaterMs = 0})
    : _highWaterMs = highWaterMs;

  final Clock _device;
  int _highWaterMs;

  /// 지금까지 돌려준 가장 늦은 시각(ms, UTC 기준 epoch).
  int get highWaterMs => _highWaterMs;

  @override
  DateTime now() {
    final device = _device.now().millisecondsSinceEpoch;
    if (device > _highWaterMs) {
      _highWaterMs = device;
    }
    return DateTime.fromMillisecondsSinceEpoch(_highWaterMs, isUtc: true);
  }

  /// 지금 시각(ms).
  int nowMs() => now().millisecondsSinceEpoch;

  /// 최고 시각을 [ms] 로 **올린다**(더 높을 때만).
  ///
  /// (제안) 앱이 멈춰 있는 동안(뒤로 간 뒤 OS 가 멈춤·강제 종료) 흐른 시간은 앱이 보지 못해 최고
  /// 시각에 들어가지 않는다. 그 사이 기기 시계를 되감으면 저장된 최고 시각 이후에 만료된 것이
  /// 다시 보일 수 있다(PROTOCOL 9장 한계). 서버 응답 시각(왕복 2초 이하, `X-Contact-Now`)이
  /// 최고 시각보다 늦으면 S4 가 이것으로 올린다. S3 안에서는 부르지 않는다.
  void raiseHighWaterTo(int ms) {
    if (ms > _highWaterMs) {
      _highWaterMs = ms;
    }
  }

  /// 최고 시각을 [ms] 로 **낮춘다**(더 낮을 때만).
  ///
  /// (제안) 기기 시계가 한 번 크게 앞으로 잘못 갔다 돌아오면 최고 시각이 미래에 묶여 모든
  /// 메시지가 바로 사라진다. 그럴 때 **서버 시각으로 확인된 경우에만** 부른다(S4 가 부름).
  /// S3 안에서는 부르지 않는다.
  void lowerHighWaterTo(int ms) {
    if (ms < _highWaterMs) {
      _highWaterMs = ms;
    }
  }
}

/// 앱이 켜진 뒤 흐른 시간(멈추거나 뒤로 가지 않는 시계).
///
/// "10초 안 여러 번은 한 번" 같은 짧은 간격은 벽시계(기기 시계·[MonotonicClock])로 재면 안 된다. 사용자가
/// 기기 시계를 앞으로 옮겼다 되돌리면 [MonotonicClock] 은 최고 시각에서 **멈춰** 그동안 간격이 끝나지 않는다
/// (S9b 넓은 검정 2번). 그래서 기기 시계 설정과 상관없이 흐르는 경과 시간으로 잰다. 테스트는 [FakeElapsed].
abstract interface class Elapsed {
  /// 이 시계를 만든 뒤 흐른 시간.
  Duration get elapsed;
}

/// 실제 경과 시간: Dart [Stopwatch](OS 의 단조 시계 — 기기 시계를 바꿔도 영향 없음).
class StopwatchElapsed implements Elapsed {
  StopwatchElapsed() : _sw = Stopwatch()..start();

  final Stopwatch _sw;

  @override
  Duration get elapsed => _sw.elapsed;
}

/// 테스트용 경과 시간: 사람이 앞으로만 보낸다.
class FakeElapsed implements Elapsed {
  Duration _elapsed = Duration.zero;

  @override
  Duration get elapsed => _elapsed;

  /// [by] 만큼 앞으로 보낸다. 음수는 받지 않는다.
  void advance(Duration by) {
    if (by.isNegative) {
      throw ArgumentError.value(by, 'by', '음수는 안 됩니다');
    }
    _elapsed += by;
  }
}
