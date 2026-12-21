// 실제 저장소(Bootstrap + StorageSession)와 ServerTime 을 묶어(S4 넓은 검정 1·3번):
// - 상식 범위 밖 서버 시각은 최고 시각·저장·앱 시계를 건드리지 않는다.
// - "본 적 있는 최대 서버 시각"은 settings 에 저장되어 다시 켜도 남고, 최고 시각을 그 아래로
//   낮추지 않는다.

import 'package:contact/src/app_state.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

void main() {
  test('server_now_out_of_range_ignored (실제 저장소)', () async {
    final env = await TestEnv.create();
    addTearDown(() => env.dir.deleteSync(recursive: true));
    final r = await env.boot();
    final session = StorageSession(r, deviceClock: env.device);
    final st = ServerTime(
      clock: r.clock,
      deviceClock: env.device,
      control: session,
    );
    final hw = r.clock.highWaterMs;
    for (final v in [9999999999999999, 8640000000000000, 0]) {
      await st.observe(serverNow: v, rttMs: 10);
      // ServerTime 을 거치지 않고 바로 불러도 무시한다.
      await session.raiseTo(v);
      await session.lowerTo(v);
      await session.recordServerSeen(v);
    }
    expect(r.clock.highWaterMs, hw);
    expect(await session.maxServerSeen(), 0);
    // 앱 시계와 서명 시각이 멀쩡하다.
    expect(r.clock.now().millisecondsSinceEpoch, base);
    expect(st.serverNowMs(), base);
    final saved = await r.storage.settings.getInt(SettingKeys.clockHighWater);
    expect(saved == null || saved < maxServerNowMs, isTrue);
    await env.shutdown(r);
  });

  test('max_server_seen_persisted_and_bounds_lowering', () async {
    final env = await TestEnv.create();
    addTearDown(() => env.dir.deleteSync(recursive: true));
    var r = await env.boot();
    var session = StorageSession(r, deviceClock: env.device);
    var st = ServerTime(
      clock: r.clock,
      deviceClock: env.device,
      control: session,
    );
    // 정상 응답(기기 시계와 맞음) → 기록·저장.
    await st.observe(serverNow: base, rttMs: 10);
    expect(await r.storage.settings.getInt(SettingKeys.maxServerSeen), base);
    // 30분 지나 최고 시각을 저장하고 끈다.
    env.advance(30 * 60000);
    await r.highWater.save();
    await env.shutdown(r);

    // 기기 시계를 30일 되감고 다시 켬 → 위조한 과거 서버 시각.
    final rewound = base + 30 * 60000 - 30 * dayMsT;
    env.device.set(DateTime.fromMillisecondsSinceEpoch(rewound, isUtc: true));
    r = await env.boot();
    session = StorageSession(r, deviceClock: env.device);
    st = ServerTime(clock: r.clock, deviceClock: env.device, control: session);
    expect(await session.maxServerSeen(), base);
    await st.observe(serverNow: rewound, rttMs: 10);
    // 본 적 있는 최대(base) 아래로 내려가지 않는다.
    expect(r.clock.highWaterMs, greaterThanOrEqualTo(base));
    expect(await r.storage.settings.getInt(SettingKeys.maxServerSeen), base);
    await env.shutdown(r);
  });
}
