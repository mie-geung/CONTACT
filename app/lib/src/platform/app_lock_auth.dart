// 앱 잠금의 기기 인증 창구(S11b, docs/stages/S11.md): Face ID·지문·기기 암호.
//
// 플러그인(local_auth)은 이 인터페이스 뒤에 둔다. 화면·잠금 시험은 가짜([FakeAppLockAuth])를 넣는다.
// - 생체만이 아니라 기기 암호도 허락한다(biometricOnly = false): 얼굴·지문이 안 될 때 앱이 잠겨 버리지 않게.
// - 플러그인 오류(인증 없음·취소·잠김·화면 없음 등)는 모두 false 로 바꾼다(앱이 멈추지 않게). 오류 내용은
//   로그에 찍지 않는다.
// - Android 는 MainActivity 가 FlutterFragmentActivity 여야 한다(아니면 늘 false).
// - iOS Face ID 는 Info.plist 의 NSFaceIDUsageDescription 이 있어야 한다(없으면 앱이 죽음).

import 'dart:async';

import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

/// 인증 창에 넘기는 글(arb 에서 가져옴).
class AppLockTexts {
  const AppLockTexts({
    required this.reason,
    required this.androidTitle,
    required this.androidHint,
    required this.androidCancel,
  });

  /// 왜 인증하는지(iOS·Android 창 안 설명).
  final String reason;

  /// Android 인증 창 제목.
  final String androidTitle;

  /// Android 인증 창 부제(제목 아래 한 줄). 넘기지 않으면 플러그인이 번역 안 된 영어 "Verify identity" 를 넣는다.
  final String androidHint;

  /// Android 인증 창 취소 버튼(생체만 쓸 때만 보임).
  final String androidCancel;
}

/// 기기 인증.
abstract interface class AppLockAuth {
  /// 이 기기에서 인증할 수 있는지(생체 또는 기기 암호가 있음). 실패하면 false.
  Future<bool> canAuthenticate();

  /// 인증 창을 띄운다. 성공하면 true, 실패·취소·오류면 false.
  Future<bool> authenticate(AppLockTexts texts);
}

/// 실제 구현: local_auth.
class LocalAuthAppLock implements AppLockAuth {
  LocalAuthAppLock({LocalAuthentication? auth})
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> canAuthenticate() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate(AppLockTexts texts) async {
    try {
      return await _auth.authenticate(
        localizedReason: texts.reason,
        authMessages: <AuthMessages>[
          AndroidAuthMessages(
            signInTitle: texts.androidTitle,
            signInHint: texts.androidHint,
            cancelButton: texts.androidCancel,
          ),
        ],
        // 앱이 뒤로 가면 인증을 끝낸다(돌아오면 잠금 화면이 다시 묻는다).
        persistAcrossBackgrounding: false,
      );
    } catch (_) {
      return false;
    }
  }
}

/// 시험용 가짜.
class FakeAppLockAuth implements AppLockAuth {
  FakeAppLockAuth({this.available = true});

  /// [canAuthenticate] 가 돌려줄 값.
  bool available;

  /// [authenticate] 가 차례로 돌려줄 값. 비면 [defaultAnswer].
  final List<bool> answers = [];

  /// [answers] 가 비었을 때 돌려줄 값.
  bool defaultAnswer = true;

  /// 있으면 [authenticate] 가 이것이 끝날 때까지 기다린다(인증 창이 떠 있는 동안 시험).
  Completer<void>? gate;

  int calls = 0;
  AppLockTexts? lastTexts;

  @override
  Future<bool> canAuthenticate() async => available;

  @override
  Future<bool> authenticate(AppLockTexts texts) async {
    calls++;
    lastTexts = texts;
    final g = gate;
    if (g != null) await g.future;
    return answers.isEmpty ? defaultAnswer : answers.removeAt(0);
  }
}
