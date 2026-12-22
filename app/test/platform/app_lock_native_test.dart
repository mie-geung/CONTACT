// S11b 네이티브·채널 확인: 앱 잠금(local_auth)이 요구하는 설정과 알림 채널의 `openSettings`.
// Android·iOS 코드는 이 환경에서 컴파일할 수 없어(CI 빌드·실기기 확인 — USER_TODO 8절) 글자로 빠짐·어긋남을 막는다.
// 테스트는 app/ 폴더에서 돈다.
import 'dart:io';

import 'package:contact/src/platform/push.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// 주석(// …)을 뺀 코드 줄.
String _code(String source) => source
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
    .join('\n');

const _kt = 'android/app/src/main/kotlin/app/mie/connect';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('push_open_settings_channel', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel(MethodChannelPush.channelName);
    final calls = <String>[];
    Object? answer = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      final a = answer;
      if (a is Exception) throw a;
      return answer;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final p = MethodChannelPush();
    expect(await p.openSettings(), isTrue);
    answer = false;
    expect(await p.openSettings(), isFalse);
    answer = null;
    expect(await p.openSettings(), isFalse);
    answer = PlatformException(code: 'boom');
    expect(await p.openSettings(), isFalse);
    expect(calls, everyElement('openSettings'));
    // 네이티브 없음(MissingPluginException)도 false.
    messenger.setMockMethodCallHandler(channel, null);
    expect(await MethodChannelPush().openSettings(), isFalse);
  });

  test('native_open_settings_method', () {
    final ch = _code(_read('$_kt/PushChannel.kt'));
    expect(ch, contains('"openSettings" -> result.success(openSettings())'));
    expect(ch, contains('Settings.ACTION_APP_NOTIFICATION_SETTINGS'));
    expect(ch, contains('Settings.EXTRA_APP_PACKAGE'));
    expect(ch, contains('Settings.ACTION_APPLICATION_DETAILS_SETTINGS'));
    expect(ch, contains('ActivityNotFoundException'));
    final swift = _code(_read('ios/Runner/Push.swift'));
    expect(swift, contains('case "openSettings":'));
    expect(swift, contains('UIApplication.openNotificationSettingsURLString'));
    expect(swift, contains('UIApplication.openSettingsURLString'));
    expect(swift, contains('#available(iOS 16.0, *)'));
  });

  test('android_fragment_activity_keeps_flag_secure_and_push', () {
    final kt = _code(_read('$_kt/MainActivity.kt'));
    expect(kt, contains('class MainActivity : FlutterFragmentActivity()'));
    expect(
      kt,
      contains('import io.flutter.embedding.android.FlutterFragmentActivity'),
    );
    expect(kt, isNot(contains('FlutterActivity()')));
    // FLAG_SECURE 는 super.onCreate 보다 먼저(S9a).
    final flag = kt.indexOf('window.setFlags(');
    final sup = kt.indexOf('super.onCreate(savedInstanceState)');
    expect(flag, greaterThan(0));
    expect(sup, greaterThan(flag));
    expect(kt, contains('override fun configureFlutterEngine('));
    expect(kt, contains('override fun cleanUpFlutterEngine('));
    expect(kt, contains('override fun onRequestPermissionsResult('));
  });

  test('android_appcompat_theme_for_local_auth', () {
    for (final f in [
      'android/app/src/main/res/values/styles.xml',
      'android/app/src/main/res/values-night/styles.xml',
    ]) {
      final xml = _read(f);
      expect(
        RegExp(
          r'<style name="LaunchTheme" parent="Theme\.AppCompat\.Light\.NoActionBar">',
        ).hasMatch(xml),
        isTrue,
        reason: f,
      );
      expect(
        RegExp(
          r'<style name="NormalTheme" parent="Theme\.AppCompat\.Light\.NoActionBar">',
        ).hasMatch(xml),
        isTrue,
        reason: f,
      );
      expect(xml, contains('@android:color/white'), reason: f);
    }
    final gradle = _read('android/app/build.gradle.kts');
    expect(gradle, contains('implementation("androidx.appcompat:appcompat:'));
  });

  test('ios_face_id_usage_strings', () {
    final plist = _read('ios/Runner/Info.plist');
    expect(plist, contains('<key>NSFaceIDUsageDescription</key>'));
    for (final lang in ['en', 'ko']) {
      expect(
        _read('ios/Runner/$lang.lproj/InfoPlist.strings'),
        contains('"NSFaceIDUsageDescription" = "'),
        reason: lang,
      );
    }
  });
}
