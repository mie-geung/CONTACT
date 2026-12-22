// 앱 시작점.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/core/clock.dart';
import 'src/core/release_errors.dart';
import 'src/features/pairing/plugins.dart';
import 'src/platform/screen_guard.dart';
import 'src/wiring.dart';
import 'src/ui/orientation.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // 릴리스에서는 잡히지 않은 오류를 기기 로그에 찍지 않는다(내용 조각이 새지 않게, S12 넓은 검정 13번).
  installReleaseErrorGuard(release: kReleaseMode);

  // 암호 연산의 기기 네이티브 가속은 `cryptography_flutter` 플러그인이 앱 시작 때 스스로 켠다
  // (2.3 부터 `FlutterCryptography.enable()` 은 필요 없어 deprecated). PROTOCOL 6.5 대로
  // iOS 는 일부 가속(X25519·Ed25519 에 CryptoKit), Android 는 대부분 순수 Dart 로 돈다.
  // 테스트(flutter test)에서는 플러그인이 등록되지 않아 순수 Dart 로 돈다(S2: 시험 벡터가 순수
  // Dart 구현을 확인).

  // 글꼴 Inter 의 라이선스(SIL OFL)를 앱의 라이선스 목록에 올린다.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Inter'], text);
  });

  // (제안) 디자인이 세로 화면뿐이라 세로로만 쓴다(S0 검정 9번). iPhone 은 Info.plist 에서도
  // 세로만 허용한다. 1.0 은 iPhone 전용이라 iPad 에서는 iPhone 호환 모드로 세로로 돈다.
  SystemChrome.setPreferredOrientations(appOrientations);

  // 사진 고르기(S7)가 지난번에 남긴 임시 파일을 지운다(최선 노력, 기다리지 않음).
  final plugins = PairingPlugins.platform();
  unawaited(plugins.photos?.cleanTemp());

  const deviceClock = SystemClock();
  final controller = productionController(deviceClock);

  // 캡처 막기(S9a): Android 는 MainActivity 의 FLAG_SECURE, iOS 는 ScreenGuard.swift.
  runApp(
    ContactApp(
      controller: controller,
      clock: deviceClock,
      plugins: plugins,
      screenGuard: MethodChannelScreenGuard(),
    ),
  );
}
