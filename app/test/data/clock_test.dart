// 시계 되감기 막기(PROTOCOL 9장, S3).

import 'dart:io';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'storage_helpers.dart';

DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clock_rollback_uses_high_water', () async {
    // 앞 실행에서 저장한 최고 시각이 있으면, 기기 시계를 뒤로 돌린 채 켜도 그 시각부터.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final first = await env.boot();
    env.advance(5 * hourMs);
    await first.highWater.save();
    final saved = first.clock.highWaterMs;
    await env.shutdown(first);

    env.device.set(_at(base - dayMsT)); // 하루 뒤로 돌림
    final second = await env.boot();
    expect(second.clock.nowMs(), saved);
    expect(second.storage.nowMs(), saved);
  });

  test('clock_rollback_while_running_blocked', () {
    // 저장하지 않아도 메모리의 최고 시각으로 바로 막힌다.
    final device = FakeClock(_at(base));
    final clock = MonotonicClock(device);
    device.advance(const Duration(hours: 3));
    final late = clock.nowMs();
    device.set(_at(base - 10 * dayMsT));
    expect(clock.nowMs(), late);
    expect(clock.highWaterMs, late);
  });

  test('clock_forward_ok', () {
    final device = FakeClock(_at(base));
    final clock = MonotonicClock(device, highWaterMs: base - 1000);
    expect(clock.nowMs(), base);
    device.advance(const Duration(minutes: 7));
    expect(clock.nowMs(), base + 7 * 60000);
    expect(clock.now().isUtc, isTrue);
  });

  test('clock_high_water_saved_on_pause', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    env.advance(2 * hourMs);
    r.clock.now();
    r.highWater.didChangeAppLifecycleState(AppLifecycleState.paused);
    // 저장은 비동기: 끝날 때까지 기다린다.
    for (var i = 0; i < 50; i++) {
      final v = await r.storage.settings.getInt(SettingKeys.clockHighWater);
      if (v == base + 2 * hourMs) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      await r.storage.settings.getInt(SettingKeys.clockHighWater),
      base + 2 * hourMs,
    );
    // detached 도 저장한다.
    env.advance(hourMs);
    r.highWater.didChangeAppLifecycleState(AppLifecycleState.detached);
    for (var i = 0; i < 50; i++) {
      final v = await r.storage.settings.getInt(SettingKeys.clockHighWater);
      if (v == base + 3 * hourMs) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      await r.storage.settings.getInt(SettingKeys.clockHighWater),
      base + 3 * hourMs,
    );
  });

  test('clock_lower_high_water_explicit_only', () {
    final device = FakeClock(_at(base + dayMsT));
    final clock = MonotonicClock(device);
    clock.now();
    device.set(_at(base));
    expect(clock.nowMs(), base + dayMsT); // 그냥은 내려가지 않는다
    clock.lowerHighWaterTo(base + hourMs);
    expect(clock.nowMs(), base + hourMs);
    clock.lowerHighWaterTo(base + 2 * hourMs); // 올리는 데는 쓰지 않는다
    expect(clock.highWaterMs, base + hourMs);
    // 앱 코드에서 lowerHighWaterTo 는 S4 의 최고 시각 조절(app_state.dart `lowerTo`) 한 곳만
    // 부르고, 그 `lowerTo` 는 서버 시각 판단(server_time.dart)만 부른다(서버 시각 확인 뒤에만).
    List<String> callers(String word) => Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.endsWith('clock.dart'))
        .where((f) => f.readAsStringSync().contains(word))
        .map((f) => f.path.replaceAll(r'\\', '/'))
        .toList();
    expect(callers('lowerHighWaterTo'), ['lib/src/app_state.dart']);
    expect(callers('.lowerTo(').toSet(), {'lib/src/net/server_time.dart'});
  });

  test('clock_raise_high_water_from_server_time', () {
    // S3 넓은 검정 4번: 앱이 못 본 시간(멈춤·강제 종료 중)을 서버 시각으로 채울 수 있다.
    final device = FakeClock(_at(base));
    final clock = MonotonicClock(device, highWaterMs: base);
    clock.raiseHighWaterTo(base + 3 * hourMs);
    expect(clock.nowMs(), base + 3 * hourMs);
    clock.raiseHighWaterTo(base + hourMs); // 내리는 데는 쓰지 않는다
    expect(clock.highWaterMs, base + 3 * hourMs);
    device.set(_at(base + 4 * hourMs));
    expect(clock.nowMs(), base + 4 * hourMs); // 기기 시계가 더 늦으면 그대로 따라감
  });

  // 경과 시간(S9b 넓은 검정 2번): 짧은 간격 재기에 쓰는 시계는 뒤로 가거나 멈추지 않는다.
  test('elapsed_stopwatch_moves_forward', () async {
    final e = StopwatchElapsed();
    final a = e.elapsed;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(e.elapsed, greaterThan(a));
  });

  test('fake_elapsed_only_forward', () {
    final e = FakeElapsed();
    e.advance(const Duration(seconds: 3));
    expect(e.elapsed, const Duration(seconds: 3));
    expect(() => e.advance(const Duration(seconds: -1)), throwsArgumentError);
  });
}
