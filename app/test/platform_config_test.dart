// 플랫폼 설정 파일(iOS Info.plist, Android 스타일)이 정한 대로인지 확인한다.
// 테스트는 app/ 폴더에서 돈다.
import 'dart:io';

import 'package:contact/src/ui/orientation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// plist 에서 key 바로 뒤 `<array>` 안의 문자열들을 꺼낸다.
List<String> _plistArray(String plist, String key) {
  final start = plist.indexOf('<key>$key</key>');
  expect(start, isNot(-1), reason: '$key 없음');
  final open = plist.indexOf('<array>', start);
  final close = plist.indexOf('</array>', open);
  return RegExp(
    r'<string>([^<]*)</string>',
  ).allMatches(plist.substring(open, close)).map((m) => m.group(1)!).toList();
}

void main() {
  test('(제안) 앱은 세로 위쪽 방향만 쓴다', () {
    expect(appOrientations, [DeviceOrientation.portraitUp]);
  });

  test('iPhone 은 Info.plist 에서 세로만 허용한다', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(_plistArray(plist, 'UISupportedInterfaceOrientations'), [
      'UIInterfaceOrientationPortrait',
    ]);
  });

  test('1.0 은 iPhone 전용(iPad 칸 없음) — 사용자가 맡겨 정함 2026-12-22', () {
    final proj = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    // Runner 의 Debug·Release·Profile 세 설정 모두 iPhone(1)만.
    expect('TARGETED_DEVICE_FAMILY = 1;'.allMatches(proj).length, 3);
    expect(proj, isNot(contains('TARGETED_DEVICE_FAMILY = "1,2"')));
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, isNot(contains('UISupportedInterfaceOrientations~ipad')));
  });

  test('수출 규정 답: 서류가 필요 없는 경우(false) — 프랑스 배포 전까지', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      contains('<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>'),
    );
  });

  test('Android 어두운 모드에서도 창 바탕은 밝은 테마·흰색', () {
    final xml = File(
      'android/app/src/main/res/values-night/styles.xml',
    ).readAsStringSync();
    expect(xml, isNot(contains('Theme.Black')));
    expect(xml, contains('@android:color/white'));
  });

  test('manifest_has_internet_permission (릴리스 앱도 서버와 통신)', () {
    final main = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(
      main,
      contains('<uses-permission android:name="android.permission.INTERNET"/>'),
    );
    // 평문 http 는 main(릴리스)에서 허용하지 않는다. 디버그 매니페스트에서만.
    expect(main, isNot(contains('usesCleartextTraffic')));
    final debug = File(
      'android/app/src/debug/AndroidManifest.xml',
    ).readAsStringSync();
    expect(debug, contains('android:usesCleartextTraffic="true"'));
    final profile = File(
      'android/app/src/profile/AndroidManifest.xml',
    ).readAsStringSync();
    expect(profile, isNot(contains('usesCleartextTraffic')));
  });

  test('manifest_app_links_camera_and_deeplinking_off (S5)', () {
    final m = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(m, contains('android.permission.CAMERA'));
    expect(
      m,
      contains(
        '<uses-feature android:name="android.hardware.camera" '
        'android:required="false"/>',
      ),
    );
    expect(m, contains('android:autoVerify="true"'));
    expect(m, contains(r'android:host="${contactLinkHost}"'));
    // 경로는 정확히 /contact/i/ (비슷한 주소로 앱이 열리지 않게, 넓은 검정 5번).
    expect(m, contains('android:path="/contact/i/"'));
    expect(m, isNot(contains('android:pathPrefix=')));
    expect(m, contains('<data android:scheme="miecontact" android:host="i"/>'));
    expect(
      m,
      contains(
        '<meta-data android:name="flutter_deeplinking_enabled" '
        'android:value="false"/>',
      ),
    );
    // (제안) ML Kit 사용 통계 전송 통로를 뺀다.
    expect(
      RegExp(
        r'backend:com\.google\.android\.datatransport\.cct\.CctBackendFactory"'
        r'\s*tools:node="remove"',
      ).hasMatch(m),
      isTrue,
    );
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('manifestPlaceholders["contactLinkHost"]'));
    // 호스트는 소문자로(앱이 만드는 링크와 같게, 넓은 검정 4번).
    expect(
      RegExp(r'fun hostOf[^\n]*\n[^\n]*\.lowercase\(\)').hasMatch(gradle),
      isTrue,
    );
  });

  test('ios_entitlements_url_scheme_camera_text (S5)', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(_plistArray(plist, 'CFBundleURLSchemes'), ['miecontact']);
    expect(plist, contains('<key>FlutterDeepLinkingEnabled</key>\n\t<false/>'));
    expect(plist, contains('<key>NSCameraUsageDescription</key>'));
    // S7: 사진 고르기(PHPicker 라 실제 요청은 없지만 심사 대비).
    expect(plist, contains('<key>NSPhotoLibraryUsageDescription</key>'));
    final ent = File('ios/Runner/Runner.entitlements').readAsStringSync();
    expect(_plistArray(ent, 'com.apple.developer.associated-domains'), [
      r'applinks:$(CONTACT_LINK_HOST)',
    ]);
    final links = File('ios/Flutter/ContactLinks.xcconfig').readAsStringSync();
    expect(links, contains('CONTACT_LINK_HOST = '));
    for (final c in ['Debug', 'Release']) {
      expect(
        File('ios/Flutter/$c.xcconfig').readAsStringSync(),
        contains('#include "ContactLinks.xcconfig"'),
      );
    }
    final proj = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(
      'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'
          .allMatches(proj)
          .length,
      3,
    );
    for (final lang in ['en', 'ko']) {
      final f = File('ios/Runner/$lang.lproj/InfoPlist.strings');
      expect(f.readAsStringSync(), contains('"NSCameraUsageDescription" = "'));
      expect(
        f.readAsStringSync(),
        contains('"NSPhotoLibraryUsageDescription" = "'),
      );
      expect(proj, contains('path = $lang.lproj/InfoPlist.strings;'));
    }
  });
}
