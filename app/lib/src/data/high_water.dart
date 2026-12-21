// 시계 최고 시각 저장(PROTOCOL 9장): 1분마다, 그리고 앱이 뒤로 갈 때(paused·detached).
//
// [MonotonicClock] 은 메모리에서 최고 시각을 늘 올리므로 앱이 켜져 있는 동안은 저장 없이도
// 되감기가 막힌다. 저장은 앱을 껐다 켠 뒤에도 막기 위한 것이다(다음 실행 때 Bootstrap 이 읽음).
// 앱은 이것을 `WidgetsBinding.instance.addObserver` 로 등록한다(S4 에서 화면과 함께 연결).

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/clock.dart';
import 'repos/settings_repo.dart';

class HighWaterKeeper with WidgetsBindingObserver {
  HighWaterKeeper(
    this._clock,
    this._settings, {
    this.every = const Duration(minutes: 1),
  });

  final MonotonicClock _clock;
  final SettingsRepo _settings;
  final Duration every;
  Timer? _timer;
  int? _saved;

  /// 1분마다 저장을 시작한다.
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(save()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// 지금 최고 시각을 저장한다(바뀌었을 때만).
  Future<void> save() async {
    _clock.now(); // 최고 시각을 지금으로 올린다.
    final hw = _clock.highWaterMs;
    if (_saved == hw) return;
    await _settings.setInt(SettingKeys.clockHighWater, hw);
    _saved = hw;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(save());
    }
  }
}
