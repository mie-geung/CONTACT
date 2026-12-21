// 캡처 막기 네이티브 파일(S9a)이 정한 대로 연결돼 있는지 글자로 확인한다.
// (Android·iOS 코드는 이 시험에서 돌릴 수 없어 CI 빌드 + 실기기 점검표로 확인한다.
//  여기서는 "빠지거나 순서가 바뀌는" 실수를 막는다.) 테스트는 app/ 폴더에서 돈다.
import 'dart:io';

import 'package:contact/src/platform/screen_guard.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// 주석(// …)을 뺀 코드 줄.
String _code(String source) => source
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
    .join('\n');

void main() {
  test('android_flag_secure_before_super_onCreate', () {
    final kt = _code(
      _read('android/app/src/main/kotlin/app/mie/contact/MainActivity.kt'),
    );
    final flag = kt.indexOf('window.setFlags(');
    final superCall = kt.indexOf('super.onCreate(');
    expect(flag, isNot(-1));
    expect(superCall, isNot(-1));
    expect(flag, lessThan(superCall));
    expect(
      RegExp(r'FLAG_SECURE').allMatches(kt.substring(flag, superCall)).length,
      2,
    );
    // 끄는 경로가 없다.
    expect(kt, isNot(contains('clearFlags')));
    expect(kt, isNot(contains('MethodChannel')));
  });

  test('ios_info_plist_secure_layer_switch_on', () {
    final plist = _read('ios/Runner/Info.plist');
    expect(plist, matches(RegExp(r'<key>ContactSecureLayer</key>\s*<true/>')));
  });

  test('ios_storyboard_uses_contact_view_controller', () {
    final sb = _read('ios/Runner/Base.lproj/Main.storyboard');
    expect(sb, contains('customClass="ContactFlutterViewController"'));
    expect(sb, contains('customModule="Runner"'));
  });

  test('ios_new_swift_files_in_runner_sources', () {
    final pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
    for (final name in [
      'ScreenGuard.swift',
      'ContactFlutterViewController.swift',
    ]) {
      expect(File('ios/Runner/$name').existsSync(), isTrue, reason: name);
      expect(pbx, contains('/* $name in Sources */ = {isa = PBXBuildFile;'));
      expect(pbx, contains('/* $name */ = {isa = PBXFileReference;'));
      // Runner 타깃의 Sources 단계에 들어 있다.
      final sources = pbx.substring(
        pbx.indexOf('97C146EA1CF9000F007C117D /* Sources */ = {'),
      );
      final end = sources.indexOf('};');
      expect(
        sources.substring(0, end),
        contains('/* $name in Sources */'),
        reason: name,
      );
    }
  });

  test('ios_channel_names_match_dart', () {
    final swift = _read('ios/Runner/ScreenGuard.swift');
    expect(swift, contains('"${MethodChannelScreenGuard.methodChannelName}"'));
    expect(swift, contains('"${MethodChannelScreenGuard.eventChannelName}"'));
    final delegate = _read('ios/Runner/AppDelegate.swift');
    expect(delegate, contains('ScreenGuard.shared.register(with:'));
  });

  test('ios_screen_guard_rules', () {
    final swift = _read('ios/Runner/ScreenGuard.swift');
    final code = _code(swift);
    // 비공식임을 밝힌다.
    expect(swift, contains('Apple 이 지원하지 않는 비공식 방법'));
    // 로그 없음.
    for (final log in ['print(', 'NSLog', 'os_log', 'Logger(', 'debugPrint']) {
      expect(code, isNot(contains(log)), reason: log);
    }
    // window.layer 를 옮기지 않는다(addSublayer/insertSublayer 의 인자가 window.layer 가 아님).
    expect(code, isNot(matches(RegExp(r'Sublayer\(\s*window\.layer'))));
    // 내부 캔버스는 이름으로만 찾는다(하위 레이어 짐작 금지).
    expect(code, isNot(contains('sublayers?.first')));
    expect(code, isNot(contains('sublayers?.last')));
    expect(code, isNot(contains('sublayers!.')));
    expect(code, contains('"_UITextLayoutCanvasView"'));
    expect(code, contains('"_UITextFieldCanvasView"'));
    // 이벤트는 정해진 두 모양만.
    expect(code, contains('send(["type": "screenshot"])'));
    expect(code, contains('send(["type": "captured", "on": now])'));
  });

  test('ios_scene_delegate_untouched', () {
    // FlutterSceneDelegate 의 숨은 생명주기 구현을 가리지 않도록 아무 메서드도 넣지 않는다.
    final scene = _code(_read('ios/Runner/SceneDelegate.swift'));
    expect(scene, isNot(contains('func ')));
  });
}
