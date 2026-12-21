// 앞에 있을 때만 도는 주기 작업(S5: 5초마다 가져오기). 실시간 연결은 S6.
//
// - 앱이 앞에 있고(foreground) 준비가 끝났을 때(ready)만 돈다. 둘 중 하나라도 아니면 멈춘다.
// - 켜지는 순간 한 번 바로 하고, 그 뒤 [interval] 마다. 한 번이 끝나기 전에 다음 차례가 오면 건너뛴다
//   (겹쳐 돌지 않음).
// - 작업 오류는 삼킨다(다음 차례에 다시). 내용은 남기지 않는다.

import 'dart:async';

class ForegroundPoller {
  ForegroundPoller({
    required this.task,
    this.interval = const Duration(seconds: 5),
  });

  /// 한 번 할 일.
  final Future<void> Function() task;
  final Duration interval;

  Timer? _timer;
  bool _foreground = true;
  bool _ready = false;
  bool _running = false;
  bool _disposed = false;

  /// 지금 돌고 있는지(타이머가 걸려 있는지).
  bool get active => _timer != null;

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

  /// 지금 한 번(앞에 있고 준비됐을 때만). 이미 도는 중이면 건너뜀.
  Future<void> runNow() async {
    if (_disposed || !_foreground || !_ready || _running) return;
    _running = true;
    try {
      await task();
    } catch (_) {
      // 다음 차례에 다시.
    } finally {
      _running = false;
    }
  }

  void _update() {
    if (_disposed) return;
    final want = _foreground && _ready;
    if (want && _timer == null) {
      _timer = Timer.periodic(interval, (_) => unawaited(runNow()));
      unawaited(runNow());
    } else if (!want && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
