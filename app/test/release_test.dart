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
}
