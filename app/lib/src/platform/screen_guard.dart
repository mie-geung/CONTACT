// 캡처 막기의 앱(Dart) 쪽 창구(PLAN 2.7, docs/stages/S9.md S9a).
//
// - Android: MainActivity 의 FLAG_SECURE 가 캡처·녹화 자체를 막는다. 알릴 일이 없어 채널도 없다
//   → 여기서는 빈 이벤트와 "녹화 아님(false)"만 돌려준다.
// - iOS: ios/Runner/ScreenGuard.swift 가 캡처(이미 찍힌 뒤 알림)와 녹화·미러링 켜짐/꺼짐을 알려 준다.
//   네이티브가 보내는 값은 {"type":"screenshot"} 또는 {"type":"captured","on":true|false} 두 모양뿐이다.
//   모양이 다르면 조용히 버린다(스트림을 끊지 않음).
// 플러그인처럼 인터페이스 뒤에 두고 테스트는 [FakeScreenGuard]를 쓴다(CLAUDE.md).
// 이벤트·상태는 로그에 찍지 않는다.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 네이티브가 알려 주는 일.
sealed class ScreenGuardEvent {
  const ScreenGuardEvent();
}

/// 사용자가 화면을 캡처했다(iOS, 이미 찍힌 뒤).
final class ScreenshotTaken extends ScreenGuardEvent {
  const ScreenshotTaken();

  @override
  bool operator ==(Object other) => other is ScreenshotTaken;

  @override
  int get hashCode => (ScreenshotTaken).hashCode;
}

/// 화면 녹화·미러링·AirPlay 가 켜지거나([captured] true) 꺼졌다(false).
final class CaptureChanged extends ScreenGuardEvent {
  const CaptureChanged(this.captured);

  final bool captured;

  @override
  bool operator ==(Object other) =>
      other is CaptureChanged && other.captured == captured;

  @override
  int get hashCode => Object.hash(CaptureChanged, captured);
}

/// 캡처·녹화 감시.
abstract interface class ScreenGuard {
  /// 캡처·녹화 상태 바뀜. 여러 곳에서 동시에 들을 수 있다(broadcast).
  Stream<ScreenGuardEvent> get events;

  /// 지금 녹화·미러링 중인가. 실패하면 false.
  Future<bool> isCaptured();
}

/// 실제 구현: iOS 에서만 채널을 쓴다.
///
/// 이벤트 채널은 Flutter 의 [EventChannel]과 같은 규약(같은 이름의 메서드 채널로 listen·cancel,
/// 표준 코덱 봉투)을 직접 따른다. [EventChannel.receiveBroadcastStream]은 네이티브가 없을 때
/// (MissingPluginException) 오류를 앱 오류 보고로 올리는데, 여기서는 조용히 넘어가야 하기 때문이다.
class MethodChannelScreenGuard implements ScreenGuard {
  MethodChannelScreenGuard({bool? isIOS, BinaryMessenger? messenger})
    : _isIOS = isIOS ?? Platform.isIOS,
      _messengerOverride = messenger;

  /// 메서드 채널 이름(ScreenGuard.swift 와 같아야 함).
  static const String methodChannelName = 'app.mie.contact/screen_guard';

  /// 이벤트 채널 이름(ScreenGuard.swift 와 같아야 함).
  static const String eventChannelName = 'app.mie.contact/screen_guard/events';

  static const MethodCodec _codec = StandardMethodCodec();

  final bool _isIOS;
  final BinaryMessenger? _messengerOverride;

  BinaryMessenger get _messenger =>
      _messengerOverride ?? ServicesBinding.instance.defaultBinaryMessenger;

  late final StreamController<ScreenGuardEvent> _controller =
      StreamController<ScreenGuardEvent>.broadcast(
        onListen: _start,
        onCancel: _stop,
      );

  @override
  Stream<ScreenGuardEvent> get events =>
      _isIOS ? _controller.stream : const Stream<ScreenGuardEvent>.empty();

  @override
  Future<bool> isCaptured() async {
    if (!_isIOS) return false; // Android 는 FLAG_SECURE 로 녹화 자체가 검게 나온다.
    try {
      final value = await MethodChannel(
        methodChannelName,
        _codec,
        _messenger,
      ).invokeMethod<Object?>('isCaptured');
      return value == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 처음 듣는 사람이 생기면: 이벤트를 받을 준비를 하고 네이티브에 "listen".
  void _start() {
    _messenger.setMessageHandler(eventChannelName, _onMessage);
    unawaited(_invoke('listen'));
  }

  /// 마지막 사람이 그만 들으면: 받기를 멈추고 네이티브에 "cancel".
  void _stop() {
    _messenger.setMessageHandler(eventChannelName, null);
    unawaited(_invoke('cancel'));
  }

  Future<void> _invoke(String method) async {
    try {
      await MethodChannel(
        eventChannelName,
        _codec,
        _messenger,
      ).invokeMethod<void>(method);
    } on PlatformException {
      // 조용히 넘어간다(빈 스트림처럼 동작).
    } on MissingPluginException {
      // 네이티브가 없음(테스트·다른 플랫폼).
    }
  }

  Future<ByteData?> _onMessage(ByteData? data) async {
    // null 은 네이티브의 "스트림 끝" 신호다. 우리 네이티브는 보내지 않으므로 무시한다(스트림 유지).
    if (data == null) return null;
    Object? decoded;
    try {
      decoded = _codec.decodeEnvelope(data);
    } catch (_) {
      // 오류 봉투(PlatformException)·깨진 바이트: 버린다. 스트림은 끊지 않는다.
      return null;
    }
    final event = parseEvent(decoded);
    if (event != null && !_controller.isClosed) _controller.add(event);
    return null;
  }

  /// 네이티브 값 하나를 이벤트로 바꾼다. 정해진 두 모양이 아니면 null(버림).
  static ScreenGuardEvent? parseEvent(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    if (type == 'screenshot' && raw.length == 1) return const ScreenshotTaken();
    if (type == 'captured' && raw.length == 2) {
      final on = raw['on'];
      if (on is bool) return CaptureChanged(on);
    }
    return null;
  }
}

/// 테스트용 가짜: 이벤트를 밀어 넣고 녹화 상태를 정한다.
class FakeScreenGuard implements ScreenGuard {
  FakeScreenGuard({this.captured = false});

  final StreamController<ScreenGuardEvent> _controller =
      StreamController<ScreenGuardEvent>.broadcast();

  /// [isCaptured]가 돌려줄 값.
  bool captured;

  /// [isCaptured]가 불린 횟수.
  int isCapturedCalls = 0;

  @override
  Stream<ScreenGuardEvent> get events => _controller.stream;

  @override
  Future<bool> isCaptured() async {
    isCapturedCalls++;
    return captured;
  }

  /// 이벤트 하나를 보낸다.
  void emit(ScreenGuardEvent event) => _controller.add(event);

  /// 녹화 상태를 바꾸고 바뀜 이벤트를 보낸다.
  void setCaptured(bool value) {
    captured = value;
    emit(CaptureChanged(value));
  }

  /// 듣는 사람이 있는지(구독 해제 확인용).
  bool get hasListener => _controller.hasListener;

  Future<void> close() => _controller.close();
}
