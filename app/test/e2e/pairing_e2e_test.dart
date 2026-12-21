// e2e(S5): 실제 Go 서버로 두 기기(각자 실제 저장소 sqflite_common_ffi)가 친구 연결을 한다.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다. testWidgets 가 아니라 test() 를 쓴다(실제 HTTP·FFI DB).
// 기기 시계는 지금 시각에서 시작하는 FakeClock(서버 시각과 거의 같음).

import 'dart:io';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

String get _web => '$_server/contact';

class _Device {
  _Device(this.env, this.boot, this.keys, this.token, this.api, this.backend);

  final TestEnv env;
  final BootResult boot;
  final IdentityKeys keys;
  final List<int> token;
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
    final tokenBytes = token.copyBytes();
    await s.identity.save(
      MyProfile(name: name, deliveryToken: tokenBytes, registered: true),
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
      webBase: _web,
      startPolling: false,
    );
    return _Device(env, boot, keys, tokenBytes, api, backend);
  }

  Future<void> dispose() async {
    try {
      final t = newDeliveryToken();
      // 서명용 인증만 필요(토큰 값은 지우기에 쓰이지 않음).
      await api.deleteMe(await DeviceAuth.fromToken(keys, t));
      t.destroy();
    } catch (_) {}
    await backend.close();
    api.close();
    await env.dispose();
  }
}

Future<ContactCard> _fresh(_Device reader, String text) async {
  final c = await reader.backend.check(text);
  expect(c, isA<CardFresh>());
  return (c as CardFresh).card;
}

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  group('실제 서버 친구 연결', skip: skip, () {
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

    test('pair_by_qr_two_devices', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final qr = await a.backend.createQr();
      expect(qr.text, startsWith('$_web/i/#'));
      final card = await _fresh(b, qr.text);
      expect(card.kind, CardKind.qr);
      final roomB = await b.backend.connect(card);
      expect((await b.backend.room(roomB))!.name, 'Alex');
      // a 가 서버에서 hello 를 가져오면 방이 생긴다.
      expect(await a.backend.fetchOnce(), greaterThanOrEqualTo(1));
      final rooms = await a.backend.rooms();
      expect(rooms.single.name, '민지');
      // 이미 친구: 같은 사람의 새 QR 은 방으로 바로(아무것도 보내지 않음).
      final again = await b.backend.check((await a.backend.createQr()).text);
      expect(again, isA<CardKnownFriend>());
      // 다시 가져와도 새로 생기는 것 없음(ack 됨).
      expect(await a.backend.fetchOnce(), 0);
    });

    test('pair_by_invite_two_devices', () async {
      final a = await device('Alex');
      final b = await device('서연');
      final link = await a.backend.createInviteLink();
      expect(link, startsWith('$_web/i/#'));
      final card = await _fresh(b, link);
      expect(card.kind, CardKind.invite);
      await b.backend.connect(card);
      await a.backend.fetchOnce();
      expect((await a.backend.rooms()).single.name, '서연');
    });

    test('invite_claim_second_person_fails', () async {
      final a = await device('Alex');
      final b = await device('Bo');
      final c = await device('Chris');
      final link = await a.backend.createInviteLink();
      final cardB = await _fresh(b, link);
      final cardC = await _fresh(c, link);
      await b.backend.connect(cardB);
      await expectLater(
        c.backend.connect(cardC),
        throwsA(
          isA<PairingException>().having(
            (e) => e.error,
            'error',
            PairingError.linkUsed,
          ),
        ),
      );
      expect(await c.backend.rooms(), isEmpty);
      await a.backend.fetchOnce();
      expect((await a.backend.rooms()).single.name, 'Bo');
    });

    test('web_dir_serves_invite_page', () async {
      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse('$_web/i/'));
        final res = await req.close();
        final body = await res.transform(const SystemEncoding().decoder).join();
        expect(res.statusCode, 200);
        expect(res.headers.contentType?.mimeType, 'text/html');
        expect(res.headers.value('content-security-policy'), isNotNull);
        expect(body, contains('<html'));
        // 경로 밖으로 나가는 요청은 막힌다.
        final bad = await (await client.getUrl(
          Uri.parse('$_server/contact/..%2f..%2fetc/passwd'),
        )).close();
        await bad.drain<void>();
        expect(bad.statusCode, isNot(200));
      } finally {
        client.close(force: true);
      }
    });
  });
}
