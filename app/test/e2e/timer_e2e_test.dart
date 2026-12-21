// e2e(S8): 실제 Go 서버로 두 기기가 방 시간을 바꾼다(화면 없이 서비스로).
// - timer_change_two_devices: 요청 → 수락 → 두 기기 방 시간·판이 같고, 그 뒤 글의 봉투 ttl 도 새 시간.
// - timer_simultaneous_two_devices: 두 기기가 동시에 요청 → device_id 가 작은 쪽 요청만 남고(진 쪽은 취소 신호),
//   수락하면 두 기기가 같은 결과.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다. 기기 시계는 지금 시각에서 시작하는 FakeClock(서버 시각과 거의 같음).

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/bytes.dart';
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

  group('실제 서버 방 시간', skip: skip, () {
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

    test('timer_change_two_devices', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      expect((await a.room(roomA)).ttl, 86400);

      expect(await a.chat.requestTimer(roomA, 3600), TimerResult.queued);
      await a.flush();
      await b.sync();
      final got = (await b.chat.chat(roomB))!;
      expect(got.pendingTo, 3600);
      expect(got.pendingFromMe, isFalse);

      expect(await b.chat.acceptTimer(roomB), TimerResult.queued);
      await b.flush();
      expect((await b.room(roomB)).ttl, 3600);

      // 수락 뒤 b 가 보낸 글은 새 시간.
      await b.chat.sendText(roomB, '1시간 방');
      await b.flush();
      await a.sync();
      final ra = await a.room(roomA);
      final rb = await b.room(roomB);
      expect(ra.ttl, 3600);
      expect(ra.ep, rb.ep);
      expect(ra.pending, isNull);
      final received = (await a.chat.messages(roomA)).last;
      expect(received.body, '1시간 방');
      expect(received.ttl, 3600);
      expect(
        received.expiresAt - a.boot.storage.nowMs() <= 3600 * 1000,
        isTrue,
      );
      expect((await a.chat.chat(roomA))!.roomTtl, 3600, reason: '방 머리 글');
    });

    test('timer_simultaneous_two_devices', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      final aSmaller = compareBytes(a.keys.deviceId, b.keys.deviceId) < 0;
      expect(await a.chat.requestTimer(roomA, 3600), TimerResult.queued);
      expect(await b.chat.requestTimer(roomB, 604800), TimerResult.queued);
      await a.flush();
      await b.flush();
      for (var i = 0; i < 2; i++) {
        await a.sync();
        await b.sync();
      }
      final pa = (await a.room(roomA)).pending!;
      final pb = (await b.room(roomB)).pending!;
      expect(pa.req, pb.req, reason: '두 기기에 같은 요청');
      expect(pa.to, aSmaller ? 3600 : 604800);
      expect(pa.fromMe, aSmaller);
      expect(pb.fromMe, !aSmaller);

      final loser = aSmaller ? b : a;
      final loserRoom = aSmaller ? roomB : roomA;
      expect(await loser.chat.acceptTimer(loserRoom), TimerResult.queued);
      await loser.flush();
      await a.sync();
      await b.sync();
      final ra = await a.room(roomA);
      final rb = await b.room(roomB);
      expect(ra.ttl, aSmaller ? 3600 : 604800);
      expect(rb.ttl, ra.ttl);
      expect(rb.ep, ra.ep);
      expect(ra.pending, isNull);
      expect(rb.pending, isNull);
    });
  });
}
