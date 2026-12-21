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
}
