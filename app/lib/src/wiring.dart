// 실제 앱의 부품 묶기: 기기 시계, 기기 열쇠 보관함, 앱 저장 폴더, HTTPS 클라이언트, 친구 연결(S5),
// 실시간 연결·대화 주고받기(S6a), 알림 토큰 등록·알림 지우기(S10b).
// main.dart 와 기기에서 도는 통합 테스트(integration_test/)가 함께 쓴다.

import 'app_state.dart';
import 'config.dart';
import 'core/clock.dart';
import 'data/bootstrap.dart';
import 'data/secret_store.dart';
import 'data/start_over.dart';
import 'data/wipe_marker.dart';
import 'features/pairing/pairing_service.dart';
import 'net/api_client.dart';
import 'net/push_registrar.dart';
import 'net/realtime.dart';
import 'platform/push.dart';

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
    // S11a: "모두 지우기" 도중 꺼져도 다음 부팅이 이어서 지우도록 앱 저장 폴더에 표시 파일.
    wipeMarker: FileWipeMarker(Bootstrap.defaultAppSupportDir),
    api: (config, time) =>
        HttpApiClient(origin: config.serverOrigin, time: time),
    backend: (session, api, time, config) => StoragePairingBackend(
      storage: (session as StorageSession).storage,
      profile: session.profile,
      api: api,
      time: time,
      webBase: config.webBase,
      // S6a: 실시간 연결(서명한 WebSocket)과 만료 sweep 알림(대화 화면 다시 그리기).
      realtime: const IoRealtimeConnector(),
      serverOrigin: config.serverOrigin,
      expiryChanges: session.expiryChanges,
    ),
    // S10b: 네이티브 알림 채널(Android FCM·iOS APNs). 등록기의 마지막 성공 값은 기기 DB settings 에.
    push: MethodChannelPush(),
    pushStore: (session) =>
        SettingsPushStateStore((session as StorageSession).storage.settings),
  );
}
