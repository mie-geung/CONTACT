// 친구 연결(S5) 단위 시험 도우미: 실제 저장소(sqflite_common_ffi) 두 벌 + 메모리 가짜 서버(FakeContactServer).
//
// 기기마다 TestEnv(임시 폴더·비밀 보관함·기기 시계) → Bootstrap → 신분·내 정보 저장 → HttpApiClient 로 가짜 서버에
// 등록 → StoragePairingBackend(폴링은 끄고 시험이 직접 fetchOnce 를 부름).

import 'dart:typed_data';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/server_time.dart';

import '../data/storage_helpers.dart';

/// 시험용 웹 주소.
const String testWeb = 'https://contact.example/contact';

/// 가짜 서버 하나와 그 시계.
class FakeNet {
  FakeNet()
    : clock = FakeClock(
        DateTime.fromMillisecondsSinceEpoch(base, isUtc: true),
      ) {
    server = FakeContactServer(clock: clock);
  }

  final FakeClock clock;
  late final FakeContactServer server;
  final List<Device> devices = [];

  /// 서버와 모든 기기 시계를 [d] 만큼 앞으로.
  void advance(Duration d) {
    clock.advance(d);
    for (final x in devices) {
      x.env.device.advance(d);
    }
  }

  Future<void> dispose() async {
    for (final d in devices) {
      await d.dispose();
    }
  }
}

/// 기기 하나.
class Device {
  Device._(this.net, this.env, this.boot, this.keys, this.api, this.backend);

  final FakeNet net;
  final TestEnv env;
  final BootResult boot;
  final IdentityKeys keys;
  final HttpApiClient api;
  final StoragePairingBackend backend;

  String get id => b64uEncode(keys.deviceId);

  static Future<Device> create(
    FakeNet net,
    String name, {
    int ttl = defaultNewRoomTtl,
  }) async {
    final env = await TestEnv.create();
    final boot = await env.boot();
    final s = boot.storage;
    final keys = await IdentityKeys.generate();
    await s.identity.saveKeys(keys);
    final token = newDeliveryToken();
    await s.identity.save(
      MyProfile(name: name, deliveryToken: token.copyBytes(), registered: true),
    );
    final time = ServerTime(clock: s.clock, deviceClock: env.device);
    final api = HttpApiClient(
      origin: 'https://contact.example',
      time: time,
      client: net.server,
    );
    await api.register(await DeviceAuth.fromToken(keys, token));
    final backend = StoragePairingBackend(
      storage: s,
      profile: RepoProfileStore(s.identity),
      api: api,
      time: time,
      webBase: testWeb,
      defaultTtl: ttl,
      startPolling: false,
      expiryChanges: boot.engine.changes,
    );
    final d = Device._(net, env, boot, keys, api, backend);
    net.devices.add(d);
    return d;
  }

  /// 받은 편지함 봉투 수(서버).
  int inbox() => net.server.inboxOf(id).length;

  /// 가져오기 + 그 뒤 부탁된 사진 내려받기가 끝날 때까지.
  Future<int> fetch() async {
    final n = await backend.fetchOnce();
    await backend.photos.downloadsIdle();
    return n;
  }

  Future<void> dispose() async {
    await backend.close();
    await env.dispose();
  }
}

/// 카드 글자에서 카드 바이트(시험이 직접 조작할 때).
Uint8List cardOf(String text) =>
    b64uDecode(text.substring(text.indexOf('#') + 1));
