// 가져오기·보내기·실시간 연결·폴링 예비를 묶는 쪽(S6a, PROTOCOL 3.4·11장).
//
// - 가져오기는 한 번에 하나. 도는 동안 들어온 요청(실시간 `new`·앞으로 옴·수동)은 버리지 않고 끝난 뒤 한 번 더
//   돈다(ForegroundPoller.runNow 의 묶기).
// - 실시간 연결이 열려 있으면(`ready` 받음) 폴링은 돌지 않는다. 연결이 없을 때만 앞에 있는 동안 10초마다(제안).
// - 앱이 앞으로 오면: 가져오기 + 실시간 연결 + outbox 보내기. 뒤로 가면: 실시간 연결 닫기·폴링 멈춤·다시
//   보내기 예약 멈춤(지금 하는 일은 끝까지).
// - 실시간 연결이 `ready` 를 받으면 가져오기와 outbox 보내기를 바로 한다(기다리던 것을 바로).

import 'dart:async';

import 'poller.dart';
import 'realtime.dart';

/// 실시간 연결이 없을 때 가져오는 간격(제안 — S5 의 5초 대신, 실시간이 주 경로).
const Duration fallbackPollInterval = Duration(seconds: 10);

/// outbox 보내기 담당이 할 일(실제: EnvelopeSender, 시험: 가짜).
abstract interface class OutboxFlusher {
  /// 앞에 있음: 지금 보내고 다시 보내기를 예약.
  void start();

  /// 뒤로 감: 예약을 멈춤.
  void stop();

  /// 지금 한 번 보냄.
  Future<void> flush();
}

class SyncService {
  SyncService({
    required Future<void> Function() fetch,
    required OutboxFlusher sender,
    RealtimeClient Function(SyncService sync)? realtime,
    Duration pollInterval = fallbackPollInterval,
  }) : _sender = sender {
    _poller = ForegroundPoller(task: fetch, interval: pollInterval);
    _realtime = realtime?.call(this);
  }

  final OutboxFlusher _sender;
  late final ForegroundPoller _poller;
  RealtimeClient? _realtime;

  bool _foreground = true;
  bool _ready = false;
  bool _disposed = false;

  /// 실시간 연결(없으면 null — 폴링만).
  RealtimeClient? get realtime => _realtime;

  /// 폴링 타이머가 돌고 있는지(시험용).
  bool get polling => _poller.active;

  /// 가져오기를 부탁한다. 돌고 있으면 끝난 뒤 한 번 더. 앞에 있고 준비됐을 때만.
  Future<void> requestFetch() => _poller.runNow();

  /// 실시간 `ready`: 가져오기는 [requestFetch] 로 이미 부탁됨 — 여기서는 outbox 를 바로 보낸다.
  void onRealtimeReady() {
    if (_disposed) return;
    unawaited(_flush());
  }

  /// 실시간 연결이 열림/끊김: 열려 있으면 폴링을 끈다.
  void onRealtimeConnected(bool connected) {
    if (_disposed) return;
    _poller.setEnabled(!connected);
  }

  /// 준비 끝(등록 완료).
  void setReady(bool ready) {
    _ready = ready;
    _apply();
  }

  /// 앱이 앞/뒤로.
  void setForeground(bool foreground) {
    _foreground = foreground;
    _apply();
  }

  // 앞으로 오면 폴링 예비가 켜지는 순간 한 번 가져온다(실시간은 뒤에서 닫혀 있었으므로 늘 켜짐).
  void _apply() {
    if (_disposed) return;
    final on = _foreground && _ready;
    // 실시간이 열려 있지 않으면 폴링 예비를 켠다(켜지는 순간 한 번 가져옴).
    _poller.setEnabled(!(_realtime?.connected ?? false));
    _poller.setReady(_ready);
    _poller.setForeground(_foreground);
    _realtime?.setActive(on);
    if (on) {
      _sender.start();
    } else {
      _sender.stop();
    }
  }

  Future<void> _flush() async {
    try {
      await _sender.flush();
    } catch (_) {}
  }

  /// 멈춘다. 도는 가져오기가 있으면 끝나기를 기다린다(DB 를 닫기 전에 쓰기가 끝나게, S11a 넓은 검정 1번).
  /// 서버 클라이언트를 먼저 닫으면 도는 가져오기는 다음 요청에서 바로 실패하므로 오래 걸리지 않는다.
  Future<void> dispose() async {
    _disposed = true;
    _poller.dispose();
    _sender.stop();
    await _realtime?.dispose();
    await _poller.idle();
  }
}
