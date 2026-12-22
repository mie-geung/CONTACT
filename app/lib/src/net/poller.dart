// 앞에 있을 때만 도는 주기 작업(S5: 가져오기 폴링). S6a 부터는 실시간 연결이 없을 때만 도는 예비다.
//
// - 앱이 앞에 있고(foreground) 준비가 끝났고(ready) 켜져 있을 때(enabled — 실시간 연결이 없음)만 돈다.
//   하나라도 아니면 멈춘다.
// - 켜지는 순간 한 번 바로 하고, 그 뒤 [interval] 마다.
// - 한 번에 하나만 돈다. 도는 동안 들어온 요청(타이머·[runNow])은 **버리지 않고** 끝난 뒤 한 번 더 돈다
//   (여러 번 들어와도 한 번으로 묶음). 실시간 `new` 를 잃지 않게(S6a "가져오기 묶기").
// - 작업 오류는 삼킨다(다음 차례에 다시). 내용은 남기지 않는다.

import 'dart:async';

class ForegroundPoller {
  ForegroundPoller({
    required this.task,
    this.interval = const Duration(seconds: 10),
  });

  /// 한 번 할 일.
  final Future<void> Function() task;
  final Duration interval;

  Timer? _timer;
  bool _foreground = true;
  bool _ready = false;
  bool _enabled = true;
  bool _disposed = false;
  Future<void>? _running;
  bool _again = false;

  /// 지금 주기 타이머가 걸려 있는지.
  bool get active => _timer != null;

  /// 지금 작업이 돌고 있는지.
  bool get running => _running != null;

  /// 앱이 앞/뒤로 갔을 때.
  void setForeground(bool v) {
    _foreground = v;
    _update();
  }

  /// 준비 끝(등록 완료) 여부.
  void setReady(bool v) {
    _ready = v;
    _update();
  }

  /// 주기 실행을 켜고 끈다(실시간 연결이 열려 있으면 끔). [runNow] 는 이것과 상관없이 돈다.
  void setEnabled(bool v) {
    _enabled = v;
    _update();
  }

  /// 지금 한 번(앞에 있고 준비됐을 때만). 이미 도는 중이면 끝난 뒤 한 번 더 돈다.
  /// 돌려주는 Future 는 그 "한 번 더"까지 끝나면 끝난다.
  Future<void> runNow() {
    if (_disposed || !_foreground || !_ready) return Future<void>.value();
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final f = _loop();
    _running = f;
    return f;
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        try {
          await task();
        } catch (_) {
          // 다음 차례에 다시.
        }
      } while (_again && !_disposed && _foreground && _ready);
    } finally {
      _again = false;
      _running = null;
    }
  }

  void _update() {
    if (_disposed) return;
    final want = _foreground && _ready && _enabled;
    if (want && _timer == null) {
      _timer = Timer.periodic(interval, (_) => unawaited(runNow()));
      unawaited(runNow());
    } else if (!want && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  /// 지금 도는 차례가 끝날 때까지(돌고 있지 않으면 바로). 오류는 내지 않는다.
  Future<void> idle() => _running ?? Future<void>.value();

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
