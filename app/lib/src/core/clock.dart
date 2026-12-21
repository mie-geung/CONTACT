// 앱 전체가 쓰는 "지금 시각" 공급자.
//
// 시간이 지나면 사라지는 앱이라 시간을 다루는 코드가 많다. 코드 곳곳에서
// DateTime.now() 를 바로 부르면 테스트에서 "24시간 뒤"를 흉내 낼 수 없다.
// 그래서 모든 코드는 Clock 을 받아서 쓰고, 테스트는 FakeClock 을 넣는다.
// (시계를 뒤로 돌리는 것을 막는 일은 S3에서 한다.)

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
