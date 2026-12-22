// 알림 네이티브 파일(S10b)이 정한 대로 연결돼 있는지 글자로 확인한다.
// (Android·iOS 코드는 이 환경에서 컴파일할 수 없어 CI 빌드 + 실기기 점검표로 확인한다.
//  여기서는 이름이 어긋나거나 줄이 빠지는 실수를 막는다 — docs/stages/S10.md "네이티브 코드 검토 체크리스트".)
// 테스트는 app/ 폴더에서 돈다.
import 'dart:io';

import 'package:contact/src/platform/push.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// 주석(// …)을 뺀 코드 줄.
String _code(String source) => source
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
    .join('\n');

const _kt = 'android/app/src/main/kotlin/app/mie/connect';

void main() {
  test('channel_and_method_names_match_dart', () {
    final channel = _code(_read('$_kt/PushChannel.kt'));
    final swift = _code(_read('ios/Runner/Push.swift'));
    expect(
      channel,
      contains('CHANNEL_NAME = "${MethodChannelPush.channelName}"'),
    );
    expect(swift, contains('channelName = "${MethodChannelPush.channelName}"'));
    for (final m in [
      'permissionStatus',
      'requestPermission',
      'token',
      'clearAll',
    ]) {
      expect(channel, contains('"$m" ->'), reason: m);
      expect(swift, contains('case "$m":'), reason: m);
    }
    for (final answer in ['granted', 'denied', 'unavailable']) {
      expect(channel, contains('"$answer"'));
      expect(swift, contains('"$answer"'));
    }
    expect(channel, contains('"kind" to "fcm"'));
    expect(swift, contains('"apns_sandbox"'));
  });

  test('android_manifest_push_entries', () {
    final m = _read('android/app/src/main/AndroidManifest.xml');
    expect(m, contains('android.permission.POST_NOTIFICATIONS'));
    expect(
      m,
      matches(
        RegExp(
          r'<service\s+android:name="\.PushService"\s+android:exported="false">\s*'
          r'<intent-filter>\s*<action android:name="com\.google\.firebase\.MESSAGING_EVENT"/>',
        ),
      ),
    );
    for (final meta in [
      'android:name="firebase_messaging_auto_init_enabled" android:value="false"',
      'android:name="firebase_analytics_collection_deactivated" android:value="true"',
      'android:name="delivery_metrics_exported_to_big_query_enabled" android:value="false"',
    ]) {
      expect(m, contains(meta));
    }
    // S5 의 ML Kit 통계 통로(cct) 빼기는 그대로.
    expect(
      m,
      matches(
        RegExp(
          r'android:name="backend:com\.google\.android\.datatransport\.cct\.CctBackendFactory"\s+tools:node="remove"',
        ),
      ),
    );
  });

  test('android_gradle_firebase_without_plugin', () {
    final g = _read('android/app/build.gradle.kts');
    final settings = _read('android/settings.gradle.kts');
    expect(g, isNot(contains('com.google.gms')));
    expect(settings, isNot(contains('com.google.gms')));
    expect(File('android/app/google-services.json').existsSync(), isFalse);
    expect(g, contains('platform("com.google.firebase:firebase-bom:'));
    expect(
      g,
      contains('implementation("com.google.firebase:firebase-messaging")'),
    );
    // Firebase 의존성은 BoM·messaging·installations(모두 지우기에서 설치 ID 지우기, S12) 셋뿐.
    expect(
      RegExp(
        r'"com\.google\.firebase:([a-z-]+)',
      ).allMatches(g).map((m) => m.group(1)).toSet(),
      {'firebase-bom', 'firebase-messaging', 'firebase-installations'},
    );
    expect(g, matches(RegExp(r'buildFeatures\s*\{\s*resValues = true\s*\}')));
    // 네 자원 이름은 Firebase 가 정한 이름 그대로, keep.xml 과 같다.
    final keep = _read('android/app/src/main/res/raw/keep.xml');
    for (final name in [
      'google_app_id',
      'google_api_key',
      'project_id',
      'gcm_defaultSenderId',
    ]) {
      expect(g, contains('to "$name"'), reason: name);
      expect(keep, contains('@string/$name'), reason: name);
    }
    expect(g, contains('throw GradleException("Firebase 속성이 일부만'));
  });

  test('android_delete_token_also_deletes_firebase_installation', () {
    // S12 넓은 검정 10번: 모두 지우기는 FCM 토큰을 지운 뒤 Firebase 설치 ID 도 지우고, 그 뒤에야 답한다.
    final kt = _read(
      'android/app/src/main/kotlin/app/mie/connect/PushChannel.kt',
    );
    final del = kt.indexOf('messaging.deleteToken()');
    final inst = kt.indexOf('deleteInstallation {', del);
    expect(del, greaterThan(0));
    expect(inst, greaterThan(del));
    expect(kt, contains('FirebaseInstallations.getInstance().delete()'));
  });

  test('ci_manifest_checks_fail_when_no_manifest', () {
    // CI 의 합쳐진 매니페스트 검사는 파일을 하나도 못 찾으면 조용히 통과하지 말고 실패해야 한다(넓은 검정 4번).
    final lines = _read('../.github/workflows/ci.yaml').split('\n');
    var found = 0;
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].contains("-path '*merged_manifest*'")) continue;
      found++;
      expect(
        lines[i + 1].trim(),
        'if [ -z "\$files" ]; then echo "합쳐진 매니페스트를 찾지 못함"; exit 1; fi',
        reason: 'ci.yaml ${i + 2}번째 줄',
      );
    }
    expect(found, greaterThanOrEqualTo(3));
  });

  test('android_push_service_rules', () {
    final s = _code(_read('$_kt/PushService.kt'));
    expect(s, contains('data.size != 1 || data["k"] != "n"'));
    expect(s, contains('isAppInForeground()'));
    // 남은 시간은 받은 때부터 ttl 을 넘지 않는다(기기 시계가 늦어도 만료 뒤 남지 않게, 넓은 검정 5번).
    expect(s, contains('val ttlMs = message.ttl * 1000L'));
    expect(
      s,
      contains(
        'minOf(ttlMs, message.sentTime + ttlMs - System.currentTimeMillis())',
      ),
    );
    expect(s, contains('if (leftMs <= 0L) return'));
    expect(s, contains('MAX_LEFT_MS = 7L * 24 * 60 * 60 * 1000'));
    expect(s, contains('PendingIntent.FLAG_IMMUTABLE'));
    expect(s, contains('VISIBILITY_PUBLIC'));
    expect(s, isNot(contains('setContentTitle')));
    expect(s, contains('setTimeoutAfter(leftMs)'));
    // 로그·저장 없음.
    for (final bad in ['Log.', 'SharedPreferences', 'openFileOutput']) {
      expect(s, isNot(contains(bad)), reason: bad);
    }
    final ch = _code(_read('$_kt/PushChannel.kt'));
    expect(ch, isNot(contains('Log.')));
    expect(ch, contains('FirebaseApp.getApps(context).isEmpty()'));
    expect(ch, contains('TOKEN_TIMEOUT_MS = 10_000L'));
  });

  test('android_main_activity_keeps_flag_secure_and_forwards_permissions', () {
    final kt = _code(_read('$_kt/MainActivity.kt'));
    expect(kt, contains('FLAG_SECURE'));
    expect(kt, contains('PushChannel(this)'));
    expect(
      kt,
      contains('push?.onRequestPermissionsResult(requestCode, grantResults)'),
    );
    expect(kt, contains('super.onRequestPermissionsResult('));
  });

  test('os_strings_for_notifications', () {
    final en = _read('android/app/src/main/res/values/strings.xml');
    final ko = _read('android/app/src/main/res/values-ko/strings.xml');
    expect(en, contains('<string name="new_message">New message</string>'));
    expect(ko, contains('<string name="new_message">새 메시지</string>'));
    expect(en, contains('<string name="channel_messages">'));
    expect(ko, contains('<string name="channel_messages">'));
    final icon = _read('android/app/src/main/res/drawable/ic_stat_message.xml');
    expect(icon, contains('android:fillColor="#FFFFFFFF"'));
    // iOS: 키는 서버 APNs 본문의 loc-key 와 정확히 같다.
    final server = _read('../server/internal/push/apns.go');
    expect(server, contains('"loc-key":"NEW_MESSAGE"'));
    expect(
      _read('ios/Runner/en.lproj/Localizable.strings'),
      contains('"NEW_MESSAGE" = "New message";'),
    );
    expect(
      _read('ios/Runner/ko.lproj/Localizable.strings'),
      contains('"NEW_MESSAGE" = "새 메시지";'),
    );
  });

  test('ios_entitlements_and_project', () {
    final ent = _read('ios/Runner/Runner.entitlements');
    expect(ent, contains('<key>com.apple.developer.associated-domains</key>'));
    expect(
      ent,
      matches(
        RegExp(r'<key>aps-environment</key>\s*<string>development</string>'),
      ),
    );
    final pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
    expect(pbx, contains('/* Push.swift in Sources */ = {isa = PBXBuildFile;'));
    expect(
      pbx,
      contains('/* Localizable.strings in Resources */ = {isa = PBXBuildFile;'),
    );
    expect(pbx, contains('path = en.lproj/Localizable.strings;'));
    expect(pbx, contains('path = ko.lproj/Localizable.strings;'));
    String section(String header) {
      final s = pbx.substring(pbx.indexOf(header));
      return s.substring(0, s.indexOf('};'));
    }

    expect(
      section('97C146EA1CF9000F007C117D /* Sources */ = {'),
      contains('/* Push.swift in Sources */'),
    );
    expect(
      section('97C146EC1CF9000F007C117D /* Resources */ = {'),
      contains('/* Localizable.strings in Resources */'),
    );
    // 24자리 16진 ID 가 겹치지 않는다.
    final ids = RegExp(
      r'^\t\t([0-9A-F]{24}) /\*',
      multiLine: true,
    ).allMatches(pbx).map((m) => m.group(1)).toList();
    expect(ids.toSet().length, ids.length);
  });

  test('ios_app_delegate_wires_push', () {
    final d = _code(_read('ios/Runner/AppDelegate.swift'));
    final delegate = d.indexOf(
      'UNUserNotificationCenter.current().delegate = Push.shared',
    );
    final superCall = d.indexOf(
      'return super.application(application, didFinishLaunchingWithOptions',
    );
    expect(delegate, isNot(-1));
    expect(delegate, lessThan(superCall));
    expect(d, contains('Push.shared.didRegister(deviceToken: deviceToken)'));
    expect(d, contains('Push.shared.didFailToRegister()'));
    expect(d, contains('registrar(forPlugin: "ContactPush")'));
    expect(d, contains('BackupExclusion.register'));
    expect(d, contains('ScreenGuard.shared.register'));
    final p = _code(_read('ios/Runner/Push.swift'));
    expect(p, contains('completionHandler([])'));
    expect(p, contains('String(format: "%02x", \$0)'));
    expect(p, contains('tokenTimeout: TimeInterval = 10'));
    expect(p, isNot(contains('print(')));
    expect(p, isNot(contains('NSLog')));
  });
}
