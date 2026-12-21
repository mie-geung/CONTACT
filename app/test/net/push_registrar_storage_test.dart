// 알림 등록기가 실제 기기 DB(settings 표)에 토큰 원문을 남기지 않는지(S10b, push_registrar_stores_hash_not_token).
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/push_registrar.dart';
import 'package:contact/src/platform/push.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

void main() {
  test('push_registrar_real_settings_have_hash_only', () async {
    final env = await TestEnv.create();
    final r = await env.boot();
    addTearDown(() => env.shutdown(r));
    const raw = 'fcm-real-db-token:SECRETVALUE';
    final push = FakePush(
      granted: true,
      nextToken: PushToken(kind: 'fcm', token: raw),
    );
    final auth = DeviceAuth(
      keys: await IdentityKeys.generate(),
      deliveryHash: randomBytes(32),
    );
    final api = FakeApiClient();
    final reg = PushRegistrar(
      push: push,
      api: api,
      store: SettingsPushStateStore(r.storage.settings),
      clock: env.device,
      withAuth: (use) => use(auth),
    );
    await reg.sync();
    await reg.askIfNeeded(() async => true);
    expect(api.pushCalls, [('put', 'fcm', raw)]);
    final rows = await r.storage.db.query('settings');
    for (final row in rows) {
      expect('${row['value']}', isNot(contains('SECRETVALUE')));
      expect('${row['key']}', isNot(contains('SECRETVALUE')));
    }
    final s = r.storage.settings;
    expect(
      await s.getString(SettingKeys.pushLastHash),
      await pushTokenHash(push.nextToken!),
    );
    expect(
      await s.getInt(SettingKeys.pushLastOkMs),
      env.device.now().millisecondsSinceEpoch,
    );
    expect(await s.getString(SettingKeys.pushAsked), '1');
  });
}
