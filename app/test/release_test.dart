// 출시 준비(S12): 릴리스 빌드에 디버그용 기본 서버가 들어가지 않는지, 릴리스 빌드 값 검사(빌드 단계)가
// 빠진 값을 잡는지, 판 번호가 1.0.0 인지 확인한다. 테스트는 app/ 폴더에서 돈다.
import 'dart:convert';
import 'dart:io';

import 'package:contact/src/config.dart';
import 'package:flutter_test/flutter_test.dart';

/// Flutter 가 빌드 도구에 넘기는 꼴(이름=값 을 Base64 로, 쉼표로 이음).
String _defines(Map<String, String> values) => values.entries
    .map((e) => base64.encode(utf8.encode('${e.key}=${e.value}')))
    .join(',');

/// iOS 빌드 단계가 부르는 검사 스크립트를 돌린다.
ProcessResult _runCheck({required String configuration, String? defines}) =>
    Process.runSync(
      '/bin/sh',
      ['tool/check_release_defines.sh'],
      environment: {'CONFIGURATION': configuration, 'DART_DEFINES': ?defines},
    );

void main() {
  test('release_has_no_debug_server_default', () {
    // 릴리스에서 값이 비면 디버그 기본 주소(127.0.0.1)로 가지 않고 설정 오류.
    final empty = parseAppConfig(server: '', webBase: '', release: true);
    expect(empty.isOk, isFalse);
    expect(empty.error, 'server_missing');
    // 디버그 기본 주소를 그대로 넣어도 릴리스는 받지 않는다(http).
    final debugDefault = parseAppConfig(
      server: debugDefaultServer,
      webBase: '',
      release: true,
    );
    expect(debugDefault.error, 'server_not_https');
    // 디버그 기본 주소는 http 라서 릴리스 설정으로 나올 수 없다.
    expect(debugDefaultServer.startsWith('http://'), isTrue);
  });

  test('release_check_script_requires_server_and_support_email', () {
    final ok = _runCheck(
      configuration: 'Release',
      defines: _defines({
        'CONTACT_SERVER': 'https://contact.example',
        'CONTACT_SUPPORT_EMAIL': 'help@contact.example',
      }),
    );
    expect(ok.exitCode, 0, reason: '${ok.stdout}${ok.stderr}');

    for (final bad in <Map<String, String>?>[
      null,
      {},
      {'CONTACT_SERVER': 'https://contact.example'},
      {'CONTACT_SUPPORT_EMAIL': 'help@contact.example'},
      {
        'CONTACT_SERVER': 'http://contact.example',
        'CONTACT_SUPPORT_EMAIL': 'help@contact.example',
      },
      {
        'CONTACT_SERVER': 'https://contact.example',
        'CONTACT_SUPPORT_EMAIL': 'not-an-email',
      },
    ]) {
      final r = _runCheck(
        configuration: 'Release',
        defines: bad == null ? null : _defines(bad),
      );
      expect(r.exitCode, isNot(0), reason: '$bad');
      final out = '${r.stdout}';
      expect(out, startsWith('error:'), reason: 'Xcode 가 오류로 보이게');
      // 오류에는 이름만, 값은 적지 않는다.
      expect(out, isNot(contains('contact.example')));
    }
  });

  test('release_check_email_rule_is_same_as_app', () {
    // S12 넓은 검정 6번: 빌드 검사(Android·iOS)의 메일 규칙이 앱과 글자 그대로 같아야, 앱이 거절할 주소
    // (신고 기능이 소리 없이 숨음)가 빌드를 통과하지 못한다.
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final script = File('tool/check_release_defines.sh').readAsStringSync();
    expect(gradle, contains('Regex("""$supportEmailPattern""")'));
    expect(gradle, contains('email.length > $supportEmailMaxLength'));
    expect(script, contains("email_pattern='$supportEmailPattern'"));
    expect(script, contains('"\${#email}" -le $supportEmailMaxLength'));

    // 같은 주소를 iOS 스크립트와 앱에 넣어 결과가 같은지 본다(넓은 검정 R2 의 다섯 주소 포함).
    final long = '${'a' * 245}@example.com'; // 257자
    for (final email in [
      'help@contact.example',
      'first.last+tag@mail.example.co',
      '  help@contact.example  ',
      '\thelp@contact.example\n',
      'support@example.com.',
      '"support@example.com"',
      'support@exa_mple.com',
      'support@example.c',
      "o'brien@example.com",
      'help@contact.example\nx@y.zz',
      'help @contact.example',
      'not-an-email',
      long,
      '',
    ]) {
      final r = _runCheck(
        configuration: 'Release',
        defines: _defines({
          'CONTACT_SERVER': 'https://contact.example',
          'CONTACT_SUPPORT_EMAIL': email,
        }),
      );
      final appOk = parseSupportEmail(email) != null;
      expect(
        r.exitCode == 0,
        appOk,
        reason: '${jsonEncode(email)}: 스크립트 ${r.exitCode}, 앱 $appOk',
      );
    }
  });

  test('android_release_with_debug_key_warns', () {
    // S12 넓은 검정 7번: key.properties 가 없으면 디버그 키 서명 + 경고.
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('val signingWithDebugKey = uploadKey == null'));
    expect(gradle, contains('logger.warn('));
    expect(gradle, contains('디버그 키로 서명합니다'));
  });

  test('release_check_script_skips_debug_and_profile', () {
    for (final cfg in ['Debug', 'Profile', '']) {
      expect(_runCheck(configuration: cfg).exitCode, 0, reason: cfg);
    }
  });

  test('android_release_build_checks_defines_and_never_ships_todo_signing', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('checkContactReleaseDefines'));
    expect(gradle, contains('"preReleaseBuild"'));
    expect(gradle, contains('CONTACT_SUPPORT_EMAIL'));
    expect(gradle, isNot(contains('TODO')));
  });

  test('ios_release_build_runs_check_first', () {
    final pbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    final phases = RegExp(
      r'buildPhases = \(\s*([^)]*)\)',
    ).allMatches(pbx).map((m) => m.group(1)!).toList();
    final runner = phases.firstWhere((p) => p.contains('Thin Binary'));
    // Runner 의 첫 빌드 단계가 검사(Dart 를 컴파일하기 전에 실패).
    expect(runner.trim(), matches(RegExp(r'^\w+ /\* Check release values')));
    expect(pbx, contains(r'tool/check_release_defines.sh'));
  });

  test('version_is_1_0_0', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(pubspec)![1],
      '1.0.0+1',
    );
  });

  test('ci_ok_passes_only_success_or_skipped', () {
    // 러너를 못 잡은 작업(abandoned)도 실패로 봐야 한다(S12 — iOS 빌드가 돌지 않았는데 ci-ok 가 초록이 된 일).
    final ci = File('../.github/workflows/ci.yaml').readAsStringSync();
    expect(
      ci,
      contains(r'if [ "$r" != "success" ] && [ "$r" != "skipped" ]; then'),
    );
  });

  test('ci_actions_are_pinned_to_commit_sha', () {
    // S12 넓은 검정 14번: 남이 만든 동작은 바뀔 수 있는 태그가 아니라 커밋 SHA(40자)로 고정한다.
    final ci = File('../.github/workflows/ci.yaml').readAsStringSync();
    final uses = RegExp(
      r'^\s*-?\s*uses:\s*(\S+)',
      multiLine: true,
    ).allMatches(ci).map((m) => m.group(1)!).toList();
    expect(uses, isNotEmpty);
    for (final u in uses) {
      expect(u, matches(RegExp(r'^[\w.-]+/[\w./-]+@[0-9a-f]{40}$')), reason: u);
    }
  });

  test('ci_checks_release_failure_paths', () {
    // S12 넓은 검정 18번: http 서버 주소·앱이 거절할 메일도 Gradle 에서 실패하는지 CI 가 본다.
    final ci = File('../.github/workflows/ci.yaml').readAsStringSync();
    expect(
      ci,
      contains('--dart-define=CONTACT_SERVER=http://Links.CI.example'),
    );
    expect(ci, contains('CONTACT_SUPPORT_EMAIL=support@ci.example. >'));
    expect(ci, contains("grep -q '디버그 키로 서명합니다'"));
  });
}
