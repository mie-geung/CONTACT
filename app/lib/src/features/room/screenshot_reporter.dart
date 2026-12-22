// 캡처 알림 보내기(S9b, PLAN 2.7).
//
// iOS 가 "화면을 캡처했음"([ScreenshotTaken])을 알려 주면, 그 순간 맨 위 화면이 방 화면이나 그 방의 사진 보기일
// 때만 그 방 상대에게 `screenshot` 을 보낸다([VisibleRoom]). 지키는 것:
// - 앱이 앞에 있을 때(resumed)만. 대화 목록·설정·친구 연결·사진 보내기 화면에서 찍은 것은 보내지 않는다.
// - 같은 방에 [screenshotThrottle](10초) 안 여러 번은 한 번만(방마다 따로). 간격은 기기 시계가 아니라
//   [Elapsed](앱이 켜진 뒤 흐른 시간)로 잰다 — 기기 시계를 앞으로 옮겼다 되돌려도 알림을 막을 수 없게
//   (S9b 넓은 검정 2번. 앱 시계 [MonotonicClock] 은 그때 최고 시각에서 멈춰 그동안 계속 묶였다).
// - 앱 잠금 덮개(S11b)가 가리는 동안은 보내지 않는다([covered]). 덮개는 Navigator 길이 아니라서 그 아래 방이
//   여전히 "보이는 방"이지만, 그때 찍히는 것은 흰 덮개다.
// - 사진 고르기 창(시스템 창)이 떠 있는 동안은 보이는 방이 잠시 빠져 보내지 않는다([VisibleRoom.suspend]).
// - 보내기 자체(암호화·outbox·다시 보내기)는 대화 엔진(ChatService.sendScreenshot)이 한다. 실패해도 여기서
//   다시 하지 않는다.
// - Android 는 FLAG_SECURE 로 캡처가 막혀 이 이벤트가 오지 않는다.
// 아무것도 로그에 찍지 않는다.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/clock.dart';
import '../../platform/screen_guard.dart';
import 'chat_service.dart';
import 'visible_room.dart';

/// 같은 방에 캡처 알림을 한 번만 보내는 묶음 시간(제안).
const Duration screenshotThrottle = Duration(seconds: 10);

class ScreenshotReporter {
  ScreenshotReporter({
    required ScreenGuard guard,
    required VisibleRoom visible,
    required ChatService? Function() chat,
    AppLifecycleState? Function()? lifecycle,
    Elapsed? elapsed,
    bool Function()? covered,
  }) : _guard = guard,
       _covered = covered ?? _never,
       _visible = visible,
       _chat = chat,
       _elapsed = elapsed ?? StopwatchElapsed(),
       _lifecycle = lifecycle ?? (() => WidgetsBinding.instance.lifecycleState);

  final ScreenGuard _guard;
  final VisibleRoom _visible;

  // 준비가 끝나기 전에는 null(그때 찍은 것은 보낼 곳이 없음).
  final ChatService? Function() _chat;
  final AppLifecycleState? Function() _lifecycle;
  final Elapsed _elapsed;

  // 앱 잠금 덮개가 앱을 가리는지(S11b). 가리는 동안은 보내지 않는다.
  final bool Function() _covered;
  static bool _never() => false;

  // 방 ID → 마지막으로 보낸 때(경과 시간 ms). 메모리에만.
  final Map<String, int> _last = {};
  StreamSubscription<ScreenGuardEvent>? _sub;

  /// 시험용: 보내는 중인 일.
  final Set<Future<void>> _pending = {};

  void start() {
    _sub ??= _guard.events.listen((e) {
      if (e is ScreenshotTaken) {
        final f = _report();
        _pending.add(f);
        unawaited(f.whenComplete(() => _pending.remove(f)));
      }
    });
  }

  /// 시험용: 보내는 중인 캡처 알림이 모두 끝날 때까지 기다린다.
  Future<void> idle() async {
    while (_pending.isNotEmpty) {
      await Future.wait(List.of(_pending));
    }
  }

  Future<void> _report() async {
    if (_lifecycle() != AppLifecycleState.resumed) return;
    if (_covered()) return;
    final roomId = _visible.current;
    final chat = _chat();
    if (roomId == null || chat == null) return;
    // 경과 시간은 뒤로 가지 않는다.
    final now = _elapsed.elapsed.inMilliseconds;
    final last = _last[roomId];
    if (last != null && now - last < screenshotThrottle.inMilliseconds) {
      return;
    }
    _last[roomId] = now;
    try {
      await chat.sendScreenshot(roomId);
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    _last.clear();
  }
}
