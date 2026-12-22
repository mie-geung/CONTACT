// e2e(S11a): 실제 Go 서버로 두 기기가 이름 바꾸기·모두 지우기를 겪는다(화면 없이 서비스로).
// - profile_change_two_devices: A 가 이름을 바꾸면 B 의 친구 이름이 바뀐다(방에 표시 줄 없음).
// - delete_account_then_sender_gets_404_line: A 가 "모두 지우기"(AppController.deleteEverything — 실제 서버
//   DELETE /v1/devices/me + 기기 안 전부 지우기)를 하면, B 가 보낸 글은 404 로 "더 보낼 수 없음"이 된다.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다.

import 'dart:io';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/config.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/start_over.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

class _Device {
  _Device(this.env, this.boot, this.keys, this.api, this.backend);

  final TestEnv env;
  final BootResult boot;
  final IdentityKeys keys;
  final HttpApiClient api;
  final StoragePairingBackend backend;

  StorageChatService get chat => backend.chat as StorageChatService;
  SafetyService get safety => backend.safety;

  static Future<_Device> create(String name) async {
    final env = await TestEnv.create(
      startMs: DateTime.now().millisecondsSinceEpoch,
    );
    final boot = await env.boot();
    final s = boot.storage;
    final keys = await IdentityKeys.generate();
    await s.identity.saveKeys(keys);
    final token = newDeliveryToken();
    await s.identity.save(
      MyProfile(name: name, deliveryToken: token.copyBytes(), registered: true),
    );
    final time = ServerTime(clock: s.clock, deviceClock: env.device);
    final api = HttpApiClient(origin: _server, time: time);
    await api.register(await DeviceAuth.fromToken(keys, token));
    token.destroy();
    final backend = StoragePairingBackend(
      storage: s,
      profile: RepoProfileStore(s.identity),
      api: api,
      time: time,
      webBase: '$_server/contact',
      startPolling: false,
      expiryChanges: boot.engine.changes,
    );
    return _Device(env, boot, keys, api, backend);
  }

  Future<void> sync() async {
    env.advance(200);
    await backend.fetchOnce();
    await pumpEventQueue();
    await backend.sender.flush();
  }

  Future<void> flush() => backend.sender.flush();

  Future<void> dispose() async {
    await backend.close();
    try {
      await api.deleteMe(
        DeviceAuth(keys: keys, deliveryHash: List<int>.filled(32, 0)),
      );
    } catch (_) {}
    api.close();
    await env.dispose();
  }
}

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  // AppController 가 생명주기 관찰자를 붙이므로 바인딩이 필요하다. 시험 바인딩은 HTTP 를 가짜로 바꾸므로
  // 실제 서버와 이야기하도록 되돌린다.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('실제 서버 안전·설정', skip: skip, () {
    final devices = <_Device>[];

    tearDown(() async {
      for (final d in devices) {
        await d.dispose();
      }
      devices.clear();
    });

    Future<_Device> device(String name) async {
      final d = await _Device.create(name);
      devices.add(d);
      return d;
    }

    test('profile_change_two_devices', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      final roomB = await b.backend.connect((c as CardFresh).card);
      await b.flush();
      await a.sync();
      final roomA = (await a.backend.rooms()).single.id;
      expect((await a.backend.room(roomA))!.name, '민지');

      expect(await b.safety.changeName('민지윤'), NameChangeResult.saved);
      await b.flush();
      await a.sync();
      expect((await a.backend.room(roomA))!.name, '민지윤');
      expect(await a.chat.messages(roomA), isEmpty, reason: '방에 표시 줄 없음');

      // 반대 방향도(A 는 이제 보통 봉투로 보냄).
      expect(await a.safety.changeName('Alexa'), NameChangeResult.saved);
      await a.flush();
      await b.sync();
      expect((await b.backend.room(roomB))!.name, 'Alexa');
    });

    test('delete_account_then_sender_gets_404_line', () async {
      final env = await TestEnv.create(
        startMs: DateTime.now().millisecondsSinceEpoch,
      );
      StoragePairingBackend? backendA;
      final controller = AppController(
        config: const ConfigResult.ok(AppConfig(serverOrigin: _server)),
        boot: () async {
          final r = await env.bootstrap().run();
          return StorageSession(r, deviceClock: env.device);
        },
        api: (cfg, time) => HttpApiClient(origin: cfg.serverOrigin, time: time),
        backend: (session, api, time, cfg) => backendA = StoragePairingBackend(
          storage: (session as StorageSession).storage,
          profile: session.profile,
          api: api,
          time: time,
          webBase: cfg.webBase,
          startPolling: false,
        ),
        wipe: () =>
            wipeAllAppData(secrets: env.secrets, appSupportDir: env.dir.path),
      );
      try {
        await controller.start();
        await controller.register('Alex');
        expect(controller.phase, isA<Ready>());
        final a = backendA!;
        final b = await device('민지');
        final qr = await a.createQr();
        final c = await b.backend.check(qr.text);
        final roomB = await b.backend.connect((c as CardFresh).card);
        await b.flush();
        await a.fetchOnce();
        expect(await a.rooms(), hasLength(1));

        await controller.deleteEverything();
        expect(controller.phase, isA<NeedsName>(), reason: '첫 실행으로');

        expect(await b.chat.sendText(roomB, '거기 있어?'), SendResult.queued);
        await b.flush();
        final sum = (await b.chat.chat(roomB))!;
        expect(sum.peerGone, isTrue, reason: '서버에 기기가 없음 → 404 → 더 보낼 수 없음');
        expect(
          (await b.chat.messages(roomB)).single.status,
          MessageStatus.gone,
        );
      } finally {
        await controller.shutdown();
        await env.dispose();
      }
    });
  });
}
