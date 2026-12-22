// e2e(S11a): 실제 Go 서버로 두 기기가 이름 바꾸기·모두 지우기를 겪는다(화면 없이 서비스로).
// - profile_change_two_devices: A 가 이름을 바꾸면 B 의 친구 이름이 바뀌고 방에 이름 바뀜 줄 하나((제안)).
// - delete_account_then_sender_gets_404_line: A 가 "모두 지우기"(AppController.deleteEverything — 실제 서버
//   DELETE /v1/devices/me + 기기 안 전부 지우기)를 하면, B 가 보낸 글은 404 로 "더 보낼 수 없음"이 된다.
// - delete_everything_vs_inflight_fetch / _vs_inflight_push_sync(S11a 넓은 검정 1·2번): 모두 지우기 직전에 시작된
//   가져오기·알림 토큰 등록이, 기기 지우기 응답이 늦게 오는 동안 지운 기기를 서버에 다시 만들지 않는다.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다.

import 'dart:async';
import 'dart:io';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/config.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/start_over.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/push_registrar.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/platform/push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../data/storage_helpers.dart';

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

/// 요청을 기록하고, `DELETE /v1/devices/me` 의 응답만 [deleteGate] 가 열릴 때까지 붙잡는 클라이언트
/// (서버는 이미 지웠는데 휴대폰망에서 응답이 늦게 오는 상황). 서버 클라이언트마다 하나씩 만들고 기록은 함께 쓴다.
class _SlowDeleteClient extends http.BaseClient {
  _SlowDeleteClient(this.log, this.deleteGate);
  final List<String> log;
  final Future<void> deleteGate;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    log.add('-> ${request.method} ${request.url.path}');
    final r = await _inner.send(request);
    log.add('<- ${request.method} ${request.url.path} ${r.statusCode}');
    if (request.method == 'DELETE' && request.url.path == '/v1/devices/me') {
      final bytes = await r.stream.toBytes();
      await deleteGate;
      return http.StreamedResponse(
        Stream.value(bytes),
        r.statusCode,
        headers: r.headers,
        request: request,
      );
    }
    return r;
  }

  @override
  void close() => _inner.close();
}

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
      final line = (await a.chat.messages(roomA)).single;
      expect(
        (line.renamedFrom, line.renamedTo),
        ('민지', '민지윤'),
        reason: '이름 바뀜 줄',
      );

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

    test('delete_everything_vs_inflight_fetch', () async {
      final env = await TestEnv.create(
        startMs: DateTime.now().millisecondsSinceEpoch,
      );
      final log = <String>[];
      final gate = Completer<void>();
      StoragePairingBackend? backendA;
      final controller = AppController(
        config: const ConfigResult.ok(AppConfig(serverOrigin: _server)),
        boot: () async {
          final r = await env.bootstrap().run();
          return StorageSession(r, deviceClock: env.device);
        },
        api: (cfg, time) => HttpApiClient(
          origin: cfg.serverOrigin,
          time: time,
          client: _SlowDeleteClient(log, gate.future),
        ),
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
        final a = backendA!;
        final b = await device('민지');
        final qr = await a.createQr();
        final c = await b.backend.check(qr.text);
        final roomB = await b.backend.connect((c as CardFresh).card);
        await b.flush();
        await a.fetchOnce();
        for (var i = 0; i < 30; i++) {
          await b.chat.sendText(roomB, 'm$i');
        }
        await b.flush();
        log.clear();
        // 실시간 'new' 로 가져오기가 막 시작된 순간 모두 지우기.
        final fetching = a.fetchOnce().then((_) {}, onError: (_) {});
        final deleting = controller.deleteEverything();
        // 서버가 기기를 지운 뒤 응답이 1초 늦게 온다.
        await Future<void>.delayed(const Duration(seconds: 1));
        gate.complete();
        await deleting;
        await fetching;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(controller.phase, isA<NeedsName>());
        expect(log, contains('<- DELETE /v1/devices/me 204'));
        expect(
          log.where((l) => l == '-> POST /v1/devices'),
          isEmpty,
          reason: '지운 기기를 다시 등록하지 않음:\n${log.join('\n')}',
        );
        // 서버에 A 가 없으므로 B 가 보내면 404 → 더 보낼 수 없음.
        await b.chat.sendText(roomB, '거기 있어?');
        await b.flush();
        expect((await b.chat.chat(roomB))!.peerGone, isTrue);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await controller.shutdown();
        await env.dispose();
      }
    });

    test('delete_everything_vs_inflight_push_sync', () async {
      final env = await TestEnv.create(
        startMs: DateTime.now().millisecondsSinceEpoch,
      );
      final log = <String>[];
      final gate = Completer<void>();
      final push = FakePush(
        granted: true,
        nextToken: PushToken(kind: 'fcm', token: 'a' * 140),
      )..tokenGate = Completer<void>();
      final store = MemoryPushStateStore()..values[SettingKeys.pushAsked] = '1';
      final controller = AppController(
        config: const ConfigResult.ok(AppConfig(serverOrigin: _server)),
        boot: () async {
          final r = await env.bootstrap().run();
          return StorageSession(r, deviceClock: env.device);
        },
        api: (cfg, time) => HttpApiClient(
          origin: cfg.serverOrigin,
          time: time,
          client: _SlowDeleteClient(log, gate.future),
        ),
        wipe: () =>
            wipeAllAppData(secrets: env.secrets, appSupportDir: env.dir.path),
        push: push,
        pushStore: (_) => store,
      );
      try {
        await controller.start();
        await controller.register('Alex');
        expect(controller.phase, isA<Ready>());
        // 준비 직후 등록기가 token() 에서 기다리는 중에 모두 지우기.
        final deleting = controller.deleteEverything();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        // 서버는 이미 기기를 지웠고 응답이 오는 중에 토큰이 도착.
        push.tokenGate!.complete();
        await Future<void>.delayed(const Duration(milliseconds: 700));
        gate.complete();
        await deleting;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(controller.phase, isA<NeedsName>());
        expect(
          log.where((l) => l == '-> POST /v1/devices'),
          hasLength(1),
          reason: '첫 등록 한 번뿐(지운 뒤 재등록 없음):\n${log.join('\n')}',
        );
        expect(
          log.where((l) => l.contains('/v1/devices/me/push')),
          isEmpty,
          reason: '지운 기기에 알림 토큰을 넣지 않음',
        );
        expect(push.tokenDeletes, 1, reason: '기기의 알림 토큰도 버림');
      } finally {
        if (!gate.isCompleted) gate.complete();
        await controller.shutdown();
        await env.dispose();
      }
    });
  });
}
