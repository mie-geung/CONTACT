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
      _read('android/app/src/main/kotlin/app/mie/connect/MainActivity.kt'),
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

  test('ios_secure_layer_reverts_when_canvas_lost', () {
    // 넓은 검정 S9a 1·3·4번: 캔버스를 약하게 잡으면 사라질 때 되돌릴 수 없다.
    final code = _code(_read('ios/Runner/ScreenGuard.swift'));
    expect(code, contains('private var secureCanvas: UIView?'));
    expect(code, isNot(contains('weak var secureCanvas')));
    // realign: 보안 칸이 켜져 있으면 창·캔버스·앱 화면이 없을 때 되돌린다(조용히 돌아가지 않음).
    final realign = code.substring(code.indexOf('func realign()'));
    final firstGuard = realign.substring(
      0,
      realign.indexOf('field.layoutIfNeeded()'),
    );
    expect(
      firstGuard,
      contains('guard let field = secureField else { return }'),
    );
    expect(
      RegExp(
        r'let canvas = secureCanvas, let flutterView = securedView,[\s\S]*?else \{\s*removeSecureLayer\(\)\s*return',
      ).hasMatch(firstGuard),
      isTrue,
    );
    // 숨김·투명·위치까지 보는 자기 확인을 붙인 뒤와 realign 끝에서 쓴다.
    expect(
      RegExp(r'secureLayerLooksHealthy\(').allMatches(code).length,
      greaterThanOrEqualTo(3), // 정의 + 붙인 뒤 + realign
    );
    for (final check in [
      'isHidden',
      'alpha <= 0.01',
      'layer.opacity <= 0.01',
      'canvas.convert(canvas.bounds, to: window)',
    ]) {
      expect(code, contains(check), reason: check);
    }
    // 앱 화면이 창에서 빠져 있을 때도 레이어를 캔버스에서 뗀다.
    final remove = code.substring(code.indexOf('func removeSecureLayer()'));
    expect(
      remove.substring(0, remove.indexOf('func realign()')),
      contains('flutterView.layer.removeFromSuperlayer()'),
    );
  });

  test('ios_sends_current_capture_state_on_attach_and_listen', () {
    // 넓은 검정 S9a 2번: 녹화를 켠 채 시작하면 첫 물음이 창에 붙기 전에 와 false 일 수 있다.
    // 창에 붙을 때와 Dart 가 듣기 시작할 때 지금 값을 바뀜과 상관없이 한 번 보낸다.
    final code = _code(_read('ios/Runner/ScreenGuard.swift'));
    final start = code.substring(code.indexOf('func startObserving('));
    expect(
      start.substring(0, start.indexOf('func stopObserving(')),
      contains('sendCurrentCaptured()'),
    );
    final listen = code.substring(code.indexOf('func onListen('));
    expect(
      listen.substring(0, listen.indexOf('func onCancel(')),
      contains('self.sendCurrentCaptured()'),
    );
    final def = code.substring(code.indexOf('func sendCurrentCaptured()'));
    expect(
      def.substring(0, def.indexOf('}')),
      contains('send(["type": "captured", "on": now])'),
    );
  });

  test('android_only_main_activity', () {
    // 넓은 검정 S9a 6번: FLAG_SECURE 는 MainActivity 에만 건다. 플러그인 등이 다른 Activity 를
    // 더하면 그 화면은 캡처가 막히지 않으므로, 그때는 이 테스트가 실패한다 — 새 Activity 에도
    // FLAG_SECURE 를 건 뒤 이 테스트를 고칠 것.
    final manifest = _read(
      'android/app/src/main/AndroidManifest.xml',
    ).replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final activities = RegExp(
      r'<activity(?:-alias)?[\s>][\s\S]*?android:name="([^"]+)"',
    ).allMatches(manifest).map((m) => m.group(1)).toList();
    expect(activities, ['.MainActivity']);
    // 상속하는 클래스가 바뀌어도(S11 의 FlutterFragmentActivity 등) onCreate 의 setFlags 는 남아 있어야 한다.
    final kt = _code(
      _read('android/app/src/main/kotlin/app/mie/connect/MainActivity.kt'),
    );
    expect(
      kt,
      matches(
        RegExp(r'class MainActivity\s*:\s*Flutter(Fragment)?Activity\(\)'),
      ),
    );
    expect(kt, contains('override fun onCreate('));
    expect(kt, contains('window.setFlags('));
  });

  test('ios_scene_delegate_untouched', () {
    // FlutterSceneDelegate 의 숨은 생명주기 구현을 가리지 않도록 아무 메서드도 넣지 않는다.
    final scene = _code(_read('ios/Runner/SceneDelegate.swift'));
    expect(scene, isNot(contains('func ')));
  });
}
