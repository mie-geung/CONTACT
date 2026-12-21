// 생명주기 연결(S3 넓은 검정 12번): 실제 Bootstrap(sqflite_common_ffi)으로 부팅한 앱에서
// 앞으로 오기(resumed) → sweep·VACUUM, 뒤로 가기(paused) → 최고 시각 저장이 실제로 이어졌는지.
// 실제 DB 를 쓰므로 모든 저장소 일은 `tester.runAsync` 안에서 한다.

import 'package:contact/src/app.dart';
import 'package:contact/src/app_state.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';
import 'fakes.dart';

/// 조건이 맞을 때까지(최대 10초) 실제 시간으로 기다린다.
Future<void> _until(WidgetTester tester, Future<bool> Function() ok) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 1000; i++) {
      if (await ok()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('기다린 조건이 오지 않음');
  });
  await tester.pump();
}

Future<void> _goBackground(WidgetTester tester) async {
  // 저장소 일이 실제 시간에서 돌도록 runAsync 안에서 알린다.
  await tester.runAsync(() async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  });
}

Future<void> _comeBack(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  });
}

class _Booted {
  _Booted(this.env, this.controller);
  final TestEnv env;
  final AppController controller;
  BootResult? result;
}

Future<_Booted> _bootApp(WidgetTester tester) async {
  final env = (await tester.runAsync(TestEnv.create))!;
  late _Booted b;
  final controller = AppController(
    config: okConfig,
    boot: () async {
      final r = await env.bootstrap().run();
      b.result = r;
      return StorageSession(r, deviceClock: env.device);
    },
    api: (_, _) => FakeApiClient(),
    wipe: () async {},
  );
  b = _Booted(env, controller);
  // 부팅(실제 DB)은 실제 시간 안에서 끝까지 돌린다. 위젯의 start() 는 두 번째라 아무것도 하지 않는다.
  await tester.runAsync(controller.start);
  await tester.pumpWidget(
    ContactApp(controller: controller, clock: env.device),
  );
  expect(controller.phase, isA<NeedsName>());
  return b;
}

Future<void> _finish(WidgetTester tester, _Booted b) async {
  // 위젯이 사라지면 저장 멈춤·관찰 해제·엔진 끄기·DB 닫기.
  await tester.pumpWidget(Container());
  await tester.runAsync(() async {
    await b.controller.shutdown();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  if (b.env.dir.existsSync()) b.env.dir.deleteSync(recursive: true);
}

void main() {
  testWidgets('lifecycle_resume_runs_sweep_and_vacuum', (tester) async {
    final b = await _bootApp(tester);
    final r = b.result!;
    late int now;
    await tester.runAsync(() async {
      now = r.storage.nowMs();
      final f = await addFriend(r);
      await r.storage.messages.insert(draft(f.roomId, expiresAt: now + 60000));
      // 마지막 VACUUM 이 이틀 전.
      await r.storage.settings.setInt(SettingKeys.lastVacuum, now - 2 * dayMsT);
    });
    // 2분 뒤 앱이 다시 앞으로.
    b.env.advance(120000);
    await _goBackground(tester);
    await _comeBack(tester);
    await _until(tester, () async {
      final rows = await r.storage.db.query('messages');
      final vac = await r.storage.settings.getInt(SettingKeys.lastVacuum);
      return rows.isEmpty && vac != null && vac >= now + 120000;
    });
    await _finish(tester, b);
  });

  testWidgets('high_water_saved_on_pause_wired', (tester) async {
    final b = await _bootApp(tester);
    final r = b.result!;
    b.env.advance(10 * 60000);
    final expected = b.env.device.now().millisecondsSinceEpoch;
    await _goBackground(tester);
    await _until(tester, () async {
      final v = await r.storage.settings.getInt(SettingKeys.clockHighWater);
      return v == expected;
    });
    await _comeBack(tester);
    await _finish(tester, b);
    // 위젯이 사라지면 저장소를 놓는다.
    expect(b.controller.session, isNull);
  });
}
