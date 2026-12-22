// e2e(S9b): 실제 Go 서버로 캡처 알림을 주고받는다(화면 없이 서비스로).
// - screenshot_two_devices_line_shown: a 가 캡처 알림을 보냄 → b 방에 내용 없는 한 줄(캡처), a 방에는 줄 없음
//   → 방 시간이 지나면 b 화면·DB 어디에도 남지 않음(sweep).
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다. 기기 시계는 지금 시각에서 시작하는 FakeClock(서버 시각과 거의 같음).

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/repos/room_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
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

  Future<Room> room(String id) async => (await boot.storage.rooms.get(id))!;

  // 가져오기 → (진 쪽 취소가 있으면) 저장 → 보내기까지. 시계를 조금 흘린다(실제처럼).
  Future<void> sync() async {
    env.advance(200);
    await backend.fetchOnce();
    await pumpEventQueue();
    await chat.timerIdle();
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

  group('실제 서버 캡처 알림', skip: skip, () {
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

    // b 가 a 의 QR 로 연결하고 a 가 hello 를 받는다. 그 뒤 a 가 글을 한 통 보내 b 도 보통 봉투로 보내게 한다.
    Future<(String, String)> connect(_Device a, _Device b) async {
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      final roomB = await b.backend.connect((c as CardFresh).card);
      await b.flush();
      await a.sync();
      final roomA = (await a.backend.rooms()).single.id;
      await a.chat.sendText(roomA, '안녕');
      await a.flush();
      await b.sync();
      return (roomA, roomB);
    }

    test('screenshot_two_devices_line_shown', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      // 1시간 방으로 바꿔 둔다(만료를 빨리 보려고).
      expect(await a.chat.requestTimer(roomA, 3600), TimerResult.queued);
      await a.flush();
      await b.sync();
      expect(await b.chat.acceptTimer(roomB), TimerResult.queued);
      await b.flush();
      await a.sync();
      expect((await a.room(roomA)).ttl, 3600);

      expect(await a.chat.sendScreenshot(roomA), SendResult.queued);
      await a.flush();
      expect(
        await a.boot.storage.db.query('outbox'),
        isEmpty,
        reason: '서버가 받음',
      );
      await b.sync();

      final got = (await b.chat.messages(roomB)).last;
      expect(got.kind, 'screenshot');
      expect(got.fromMe, isFalse);
      expect(got.body, isNull);
      expect(got.ttl, 3600);
      expect((await b.chat.chat(roomB))!.lastKind, 'screenshot');
      // 보낸 쪽 방에는 줄이 없다.
      final mine = await a.chat.messages(roomA);
      expect(mine.where((m) => m.kind == 'screenshot'), isEmpty);

      // 방 시간이 지나면 화면·DB 어디에도 없다.
      b.env.advance(3600 * 1000 + 1000);
      expect(
        (await b.chat.messages(roomB)).where((m) => m.kind == 'screenshot'),
        isEmpty,
      );
      await b.boot.engine.sweep();
      expect(
        await b.boot.storage.db.query('messages', where: "kind = 'screenshot'"),
        isEmpty,
      );
    });
  });
}
