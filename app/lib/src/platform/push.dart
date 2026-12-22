// 알림(푸시)의 앱(Dart) 쪽 창구(PLAN 2.8, docs/stages/S10.md S10b).
//
// Flutter 알림 플러그인을 쓰지 않고 네이티브 코드와 메서드 채널 "app.mie.connect/push" 로 이야기한다.
// - Android: android/app/src/main/kotlin/app/mie/connect/PushChannel.kt (Firebase Cloud Messaging 토큰)
// - iOS: ios/Runner/Push.swift (Apple APNs 토큰, Firebase 없음)
//
// 메서드 여섯 개(이름은 네이티브와 같아야 함):
// - permissionStatus → bool: 지금 알림이 허락돼 있는지(묻지 않음).
// - requestPermission → "granted" | "denied" | "unavailable": OS 권한 창을 띄운다.
//   "unavailable" 은 창을 띄우지 못했다는 뜻(화면이 없음·이미 묻는 중·오류) — 다음에 다시 묻는다.
// - token → {"kind": "apns"|"apns_sandbox"|"fcm", "token": 문자열} 또는 null(알림을 쓸 수 없음).
// - clearAll → 화면에 떠 있는 이 앱의 알림을 모두 지운다.
// - deleteToken → 이 기기의 알림 토큰을 버린다("모두 지우기", S11a). Android 는 FCM 토큰과
//   Firebase 설치 ID 를 지워(S12) 다음에 새 토큰을 받고, iOS 는 APNs 등록을 푼다(Apple 은 다시 등록할 때 같은 토큰을 줄 수도 있음 — 한계).
// - openSettings → bool: 휴대폰 설정의 이 앱 알림 화면을 연다(S11b, 알림 안내 화면의 "설정 열기"). 열었으면 true.
//   Android 8+ 는 앱 알림 설정, 7.x 는 앱 정보 화면. iOS 16+ 는 앱 알림 설정, 그 아래는 앱 설정 화면.
//
// 채널 오류(PlatformException·MissingPluginException — 시험·지원 안 되는 기기)는 모두
// false/unavailable/null/아무것도 안 함으로 바꾼다(앱이 멈추지 않게).
// 토큰은 로그·예외 메시지에 넣지 않는다.

import 'dart:async';

import 'package:flutter/services.dart';

/// 서버가 받는 알림 종류(PROTOCOL 3.2).
const Set<String> pushKinds = {'apns', 'apns_sandbox', 'fcm'};

/// 서버가 받는 토큰 최대 길이(바이트, PROTOCOL 3.2).
const int maxPushTokenBytes = 4096;

/// 서버 규칙에 맞는 토큰인지: 1~4,096바이트, 출력 가능한 ASCII(0x20~0x7E)만.
bool isValidPushToken(String token) {
  // 0x20~0x7E 만 허락하므로 글자 수 = 바이트 수.
  if (token.isEmpty || token.length > maxPushTokenBytes) return false;
  for (final c in token.codeUnits) {
    if (c < 0x20 || c > 0x7e) return false;
  }
  return true;
}

/// 알림 토큰 하나(종류 + 토큰).
class PushToken {
  /// 규칙에 맞지 않으면 [ArgumentError](값은 메시지에 넣지 않음).
  PushToken({required this.kind, required this.token}) {
    if (!pushKinds.contains(kind)) throw ArgumentError('알림 종류');
    if (!isValidPushToken(token)) throw ArgumentError('알림 토큰 모양');
  }

  /// `apns`·`apns_sandbox`·`fcm`.
  final String kind;

  /// 네이티브가 준 토큰(APNs 는 소문자 16진).
  final String token;

  /// 네이티브가 준 값을 읽는다. 정해진 모양이 아니면 null.
  static PushToken? fromNative(Object? raw) {
    if (raw is! Map || raw.length != 2) return null;
    final kind = raw['kind'];
    final token = raw['token'];
    if (kind is! String || token is! String) return null;
    if (!pushKinds.contains(kind) || !isValidPushToken(token)) return null;
    return PushToken(kind: kind, token: token);
  }

  @override
  bool operator ==(Object other) =>
      other is PushToken && other.kind == kind && other.token == token;

  @override
  int get hashCode => Object.hash(kind, token);

  // 토큰이 로그에 찍히지 않게.
  @override
  String toString() => 'PushToken($kind, …)';
}

/// 권한 요청 결과.
enum PushPermission {
  /// 허락됨.
  granted,

  /// 거절됨(사용자가 거절했거나 OS 가 이미 거절 상태라 창 없이 거절).
  denied,

  /// 창을 띄우지 못함(화면이 없음·이미 묻는 중·채널 오류). 물은 것으로 치지 않는다.
  unavailable,
}

/// 알림 기능.
abstract interface class Push {
  /// 지금 알림이 허락돼 있는지(묻지 않음). 실패하면 false.
  Future<bool> permissionStatus();

  /// OS 권한 창을 띄우고 결과를 돌려준다.
  Future<PushPermission> requestPermission();

  /// 서버에 넣을 토큰. 쓸 수 없으면(Firebase 값 없음·권한 없음·실패·10초 넘음) null.
  Future<PushToken?> token();

  /// 화면에 떠 있는 이 앱의 알림을 모두 지운다. 실패는 조용히 넘긴다.
  Future<void> clearAll();

  /// 이 기기의 알림 토큰을 버린다(모두 지우기 뒤 새 신분이 옛 토큰을 다시 쓰지 않게). 실패는 조용히 넘긴다.
  Future<void> deleteToken();

  /// 휴대폰 설정의 이 앱 알림 화면을 연다(S11b). 열었으면 true, 못 열었거나 오류면 false.
  Future<bool> openSettings();
}

/// 실제 구현: 네이티브 메서드 채널.
class MethodChannelPush implements Push {
  MethodChannelPush({BinaryMessenger? messenger})
    : _messengerOverride = messenger;

  /// 채널 이름(PushChannel.kt·Push.swift 와 같아야 함).
  static const String channelName = 'app.mie.connect/push';

  final BinaryMessenger? _messengerOverride;

  MethodChannel get _channel => MethodChannel(
    channelName,
    const StandardMethodCodec(),
    _messengerOverride ?? ServicesBinding.instance.defaultBinaryMessenger,
  );

  // 채널을 부르고, 어떤 채널 오류든 null 로 바꾼다.
  Future<Object?> _call(String method) async {
    try {
      return await _channel.invokeMethod<Object?>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> permissionStatus() async =>
      await _call('permissionStatus') == true;

  @override
  Future<PushPermission> requestPermission() async =>
      switch (await _call('requestPermission')) {
        'granted' => PushPermission.granted,
        'denied' => PushPermission.denied,
        _ => PushPermission.unavailable,
      };

  @override
  Future<PushToken?> token() async =>
      PushToken.fromNative(await _call('token'));

  @override
  Future<void> clearAll() async {
    await _call('clearAll');
  }

  @override
  Future<void> deleteToken() async {
    await _call('deleteToken');
  }

  @override
  Future<bool> openSettings() async => await _call('openSettings') == true;
}

/// 테스트용 가짜.
class FakePush implements Push {
  FakePush({this.granted = false, this.nextToken});

  /// 지금 허락 상태.
  bool granted;

  /// [requestPermission] 이 돌려줄 값(차례로). 비면 [PushPermission.denied].
  final List<PushPermission> permissionAnswers = [];

  /// [token] 이 돌려줄 값.
  PushToken? nextToken;

  /// [token] 이 끝나기 전에 기다릴 것(동시 실행 시험).
  Completer<void>? tokenGate;

  int permissionStatusCalls = 0;
  int requestCalls = 0;
  int tokenCalls = 0;
  int clears = 0;
  int tokenDeletes = 0;
  int settingsOpens = 0;

  /// [openSettings] 가 돌려줄 값.
  bool settingsOpenResult = true;

  @override
  Future<bool> permissionStatus() async {
    permissionStatusCalls++;
    return granted;
  }

  @override
  Future<PushPermission> requestPermission() async {
    requestCalls++;
    final a = permissionAnswers.isEmpty
        ? PushPermission.denied
        : permissionAnswers.removeAt(0);
    if (a == PushPermission.granted) granted = true;
    return a;
  }

  @override
  Future<PushToken?> token() async {
    tokenCalls++;
    final gate = tokenGate;
    if (gate != null) await gate.future;
    return granted ? nextToken : null;
  }

  @override
  Future<void> clearAll() async => clears++;

  @override
  Future<void> deleteToken() async => tokenDeletes++;

  @override
  Future<bool> openSettings() async {
    settingsOpens++;
    return settingsOpenResult;
  }
}
