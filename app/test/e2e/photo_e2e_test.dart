// e2e(S7): 실제 Go 서버로 사진 왕복. 보낸 쪽이 blob 을 올리고 photo 봉투를 보내면, 받는 쪽이 가져오기 뒤 blob 을
// 받아 확인·저장하고 서버에서 지운다(받는 쪽 GET 이 404). 사진 폴더에는 평문 JPEG 가 없다.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다.

import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/photo/photo_meta.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';
import '../photo/photo_test_helpers.dart';

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

class _Device {
  _Device(this.env, this.boot, this.keys, this.api, this.backend);

  final TestEnv env;
  final BootResult boot;
  final IdentityKeys keys;
  final HttpApiClient api;
  final StoragePairingBackend backend;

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
    final auth = await DeviceAuth.fromToken(keys, token);
    await api.register(auth);
    final backend = StoragePairingBackend(
      storage: s,
      profile: RepoProfileStore(s.identity),
      api: api,
      time: time,
      webBase: '$_server/contact',
      startPolling: false,
      expiryChanges: boot.engine.changes,
    );
    token.destroy();
    return _Device(env, boot, keys, api, backend);
  }

  Future<DeviceAuth> auth() async =>
      DeviceAuth(keys: keys, deliveryHash: List<int>.filled(32, 0));

  List<File> media() => [
    for (final e in Directory(boot.storage.mediaDir).listSync())
      if (e is File) e,
  ];

  Future<void> dispose() async {
    await backend.close();
    try {
      await api.deleteMe(await auth());
    } catch (_) {}
    api.close();
    await env.dispose();
  }
}

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  group('실제 서버 사진', skip: skip, () {
    final devices = <_Device>[];
    tearDown(() async {
      for (final d in devices) {
        await d.dispose();
      }
      devices.clear();
    });

    test('photo_roundtrip_real_server', () async {
      final a = await _Device.create('Alex');
      final b = await _Device.create('민지');
      devices.addAll([a, b]);
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      final roomB = await b.backend.connect((c as CardFresh).card);
      await b.backend.sender.flush();
      await a.backend.fetchOnce();
      final roomA = (await a.backend.rooms()).single.id;

      final prepared = preparePhotoSync(testJpeg(1200, 900, gps: true));
      final jpeg = Uint8List.fromList(prepared.jpeg);
      expect(
        await b.backend.photos.sendPhoto(roomB, prepared),
        SendResult.queued,
      );
      await b.backend.sender.flush();
      final mine = (await b.backend.chat.messages(roomB)).single;
      expect(mine.status, MessageStatus.sent);
      expect(mine.photo!.ready, isTrue);

      // 가져오기 전에는 받는 쪽에 아무것도 없다.
      expect(await a.boot.storage.db.query('messages'), isEmpty);

      a.env.advance(1000);
      await a.backend.fetchOnce();
      // 사진 내려받기는 가져오기와 따로 돈다(기다리지 않음) — 끝날 때까지.
      await a.backend.photos.downloadsIdle();
      final got = (await a.backend.chat.messages(roomA)).single;
      expect(got.kind, 'photo');
      expect(got.photo!.ready, isTrue);
      expect((got.photo!.width, got.photo!.height), (1200, 900));
      expect(await a.backend.photos.open(got.id), jpeg);

      // 서버 blob 은 지워졌다: 받는 사람의 GET 도 404.
      final stored = await a.boot.storage.messages.get(got.id);
      final meta = PhotoMeta.decode(stored!.body)!;
      await expectLater(
        a.api.getBlob(await a.auth(), meta.blob, maxBytes: meta.size),
        throwsA(
          isA<ApiException>().having(
            (e) => e.kind,
            'kind',
            ApiErrorKind.notFound,
          ),
        ),
      );
      // 사진 폴더에 평문 JPEG 없음.
      for (final d in [a, b]) {
        for (final f in d.media()) {
          final bytes = f.readAsBytesSync();
          expect(bytes[0] == 0xFF && bytes[1] == 0xD8, isFalse);
        }
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
