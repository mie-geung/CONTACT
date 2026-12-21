// 실제 앱의 부품 묶기: 기기 시계, 기기 열쇠 보관함, 앱 저장 폴더, HTTPS 클라이언트.
// main.dart 와 기기에서 도는 통합 테스트(integration_test/)가 함께 쓴다.

import 'app_state.dart';
import 'config.dart';
import 'core/clock.dart';
import 'data/bootstrap.dart';
import 'data/secret_store.dart';
import 'data/start_over.dart';
import 'net/api_client.dart';

/// 실제 기기용 [AppController].
AppController productionController(Clock deviceClock) {
  final secrets = SecureSecretStore();
  return AppController(
    config: loadAppConfig(),
    boot: () async {
      final dir = await Bootstrap.defaultAppSupportDir();
      final r = await Bootstrap(
        secrets: secrets,
        appSupportDir: dir,
        deviceClock: deviceClock,
      ).run();
      return StorageSession(r, deviceClock: deviceClock);
    },
    wipe: () async => wipeAllAppData(
      secrets: secrets,
      appSupportDir: await Bootstrap.defaultAppSupportDir(),
    ),
    api: (config, time) =>
        HttpApiClient(origin: config.serverOrigin, time: time),
  );
}
