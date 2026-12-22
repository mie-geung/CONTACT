// 릴리스 앱의 "잡히지 않은 오류" 처리(S12 넓은 검정 13번).
//
// Flutter 는 잡히지 않은 오류를 기본으로 기기 로그(Android logcat, iPhone 시스템 로그)에 글로 찍는다.
// 지금 코드는 메시지·사진을 해석하는 곳을 모두 try 로 감싸 내용이 찍히는 길은 없지만, 앞으로 새 코드에서
// `FormatException` 처럼 원문 조각을 메시지에 담는 오류가 새면 그 조각이 로그에 남을 수 있다.
// 그래서 릴리스에서는 두 입구(위젯 오류 `FlutterError.onError`, 그 밖의 비동기 오류
// `PlatformDispatcher.onError`)를 "아무것도 찍지 않음"으로 바꾼다. 디버그·시험에서는 원래대로 둔다
// (개발자가 오류를 봐야 하므로).
import 'package:flutter/foundation.dart';

/// [release] 가 참이면 잡히지 않은 오류를 아무 데도 찍지 않게 한다. 거짓이면 아무것도 바꾸지 않는다.
/// 앱 시작 때 `installReleaseErrorGuard(release: kReleaseMode)` 로 부른다.
void installReleaseErrorGuard({required bool release}) {
  if (!release) return;
  FlutterError.onError = _ignoreFlutterError;
  PlatformDispatcher.instance.onError = _ignoreAsyncError;
}

// 위젯 오류: 로그에 찍지 않는다(화면은 Flutter 가 회색 오류 칸으로 대신 그림 — 릴리스 기본).
void _ignoreFlutterError(FlutterErrorDetails details) {}

// 비동기 오류: "처리했음"(true)을 돌려줘 엔진이 기본 출력을 하지 않게 한다.
bool _ignoreAsyncError(Object error, StackTrace stack) => true;
