// e2e(S10b): 실제 Go 서버에 알림 토큰을 넣고 지운다(PROTOCOL 3.2 `PUT/DELETE /v1/devices/me/push`).
//
// 실행: 서버를 켜 둔 뒤
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다. 서버는 저장한 토큰을 내주는 API 가 없으므로(일부러) 응답으로만 확인한다.
// 저장된 값 자체(소문자로 맞춤·같은 토큰 다른 기기 지우기)는 서버 Go 시험(TestSetPush…)이 맡는다.
//
// testWidgets 가 아니라 test() 를 쓴다(TestWidgetsFlutterBinding 을 만들면 실제 HTTP 가 막힘).

import 'dart:convert';
import 'dart:typed_data';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/push_registrar.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/net/signer.dart';
import 'package:contact/src/platform/push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

({HttpApiClient api, ServerTime time}) _client() {
  const clock = SystemClock();
  final time = ServerTime(clock: clock, deviceClock: clock);
  return (api: HttpApiClient(origin: _server, time: time), time: time);
}

Future<DeviceAuth> _newDevice() async {
  final token = newDeliveryToken();
  try {
    return await DeviceAuth.fromToken(await IdentityKeys.generate(), token);
  } finally {
    token.destroy();
  }
}

/// 앱 클라이언트가 미리 거르는 값을 서버가 직접 거르는지 보려고, 서명한 PUT 을 손으로 보낸다.
Future<int> _rawPut(DeviceAuth auth, ServerTime time, Object body) async {
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(body)));
  final headers = await RequestSigner(auth.keys).sign(
    method: 'PUT',
    requestUri: '/v1/devices/me/push',
    tsMs: time.serverNowMs(),
    body: bytes,
  );
  final r = await http.put(
    Uri.parse('$_server/v1/devices/me/push'),
    headers: {...headers, 'Content-Type': 'application/json'},
    body: bytes,
  );
  return r.statusCode;
}

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  group('실제 서버 알림 토큰', skip: skip, () {
    test('push_put_delete_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        await c.api.register(auth);
        // 세 종류 모두 204(예외 없음).
        await c.api.setPush(auth, 'fcm', 'fcm-e2e-token:${auth.deviceId}');
        await c.api.setPush(auth, 'apns', 'ab' * 32);
        await c.api.setPush(auth, 'apns_sandbox', 'cd' * 32);
        // 대문자 16진 APNs 토큰도 받는다(서버가 소문자로 맞춰 저장).
        await c.api.setPush(auth, 'apns', 'EF' * 32);
        await c.api.clearPush(auth);
        // 지운 뒤 다시 지워도 204.
        await c.api.clearPush(auth);
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('push_server_rejects_bad_values_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        await c.api.register(auth);
        expect(
          await _rawPut(auth, c.time, {'kind': 'fcm', 'token': 'ok'}),
          204,
        );
        expect(await _rawPut(auth, c.time, {'kind': 'gcm', 'token': 'x'}), 400);
        expect(
          await _rawPut(auth, c.time, {'kind': 'fcm', 'token': 'a' * 4097}),
          400,
        );
        expect(
          await _rawPut(auth, c.time, {'kind': 'fcm', 'token': 'a' * 4096}),
          204,
        );
        expect(await _rawPut(auth, c.time, {'kind': 'fcm', 'token': ''}), 400);
        // 앱 클라이언트는 같은 값을 보내기 전에 거른다.
        expect(() => c.api.setPush(auth, 'gcm', 'x'), throwsArgumentError);
        expect(
          () => c.api.setPush(auth, 'fcm', 'a' * 4097),
          throwsArgumentError,
        );
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('push_put_reregisters_after_delete_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        await c.api.register(auth);
        expect(c.api.registrationCount(auth.deviceId), 1);
        // 서버가 기기를 잊었다(90일 미사용 흉내) → PUT 이 unknown_device → 재등록 → 다시 보내 204.
        await c.api.deleteMe(auth);
        await c.api.setPush(auth, 'fcm', 'after-reregister');
        expect(c.api.registrationCount(auth.deviceId), 2);
        expect((await c.api.register(auth)).created, isFalse);
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('push_registrar_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      final push = FakePush(
        granted: true,
        nextToken: PushToken(kind: 'fcm', token: 'registrar-e2e'),
      );
      // 첫 친구 연결 뒤 묻기를 이미 거친 기기(그 전에는 토큰을 받지 않음).
      final store = MemoryPushStateStore()..values['push_asked'] = '1';
      final r = PushRegistrar(
        push: push,
        api: c.api,
        store: store,
        clock: const SystemClock(),
        withAuth: (use) => use(auth),
      );
      try {
        await c.api.register(auth);
        await r.sync();
        expect(
          store.values['push_last_hash'],
          await pushTokenHash(push.nextToken!),
        );
        // 서버가 기기를 잊음 → 다음 가져오기 같은 서명 요청이 재등록 → 등록기가 알아채고 다시 PUT.
        await c.api.deleteMe(auth);
        await c.api.fetchPage(auth);
        final ok1 = store.values['push_last_ok_ms'];
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await r.sync();
        expect(store.values['push_last_ok_ms'], isNot(ok1));
        // 허락된 채 토큰을 잠깐 못 받으면 서버 토큰을 지우지 않는다(요청 없음).
        final ok2 = store.values['push_last_ok_ms'];
        push.nextToken = null;
        await r.sync();
        expect(store.values['push_last_ok_ms'], ok2);
        expect(store.values['push_last_hash'], isNotNull);
        // 알림 권한을 끄면 DELETE(204) 하고 저장 값을 지운다.
        push.granted = false;
        await r.sync();
        expect(store.values['push_last_hash'], isNull);
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });
  });
}
