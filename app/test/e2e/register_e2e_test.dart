// e2e(S4): 실제 Go 서버와 등록·서명 요청·재등록을 확인한다.
//
// 실행: 서버를 켜 둔 뒤
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다(그냥 `flutter test` 도 통과). CI `e2e` 작업이 서버를 켜고 돌린다.
//
// testWidgets 가 아니라 test() 를 쓴다. 이 파일에서 TestWidgetsFlutterBinding 을 만들면 실제
// HTTP 가 막힌다. 저장소 없이 HttpApiClient + 메모리 열쇠로만 돈다.
// 등록은 모두 127.0.0.1 에서 오므로 서버 설정(server-config.json)에서 등록 한도를 넉넉히 둔다.

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  group('실제 서버', skip: skip, () {
    test('register_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        final r = await c.api.register(auth);
        expect(r.created, isTrue);
        expect(r.deviceId, auth.deviceId);
        // X-Contact-Now 로 시계 차이를 쟀다(같은 기계라 거의 0).
        expect(c.time.measured, isTrue);
        expect(c.time.offsetMs.abs(), lessThan(5000));
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('register_idempotent_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        final first = await c.api.register(auth);
        final second = await c.api.register(auth);
        expect(first.created, isTrue);
        expect(second.created, isFalse); // 200
        expect(second.deviceId, first.deviceId);
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('signed_fetch_empty_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        await c.api.register(auth);
        final page = await c.api.fetchPage(auth);
        expect(page.envelopes, isEmpty);
        expect(page.more, isFalse);
        expect(await fetchAllEnvelopes(c.api, auth, (_) async {}), 0);
        // ack 도 서명 요청으로 통과(내 것이 아닌 ID 는 조용히 무시).
        expect(await c.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']), 0);
      } finally {
        await c.api.deleteMe(auth);
        c.api.close();
      }
    });

    test('reregister_after_unknown_device_real_server', () async {
      final c = _client();
      final auth = await _newDevice();
      try {
        await c.api.register(auth);
        await c.api.deleteMe(auth);
        // 서버에 기기가 없다 → unknown_device → 같은 열쇠·해시로 자동 재등록 → 다시 보내 성공.
        final page = await c.api.fetchPage(auth);
        expect(page.more, isFalse);
        // 정말 다시 등록됐다: 같은 열쇠로 등록하면 이제 200.
        expect((await c.api.register(auth)).created, isFalse);
        // 지운 기기에 대한 지우기 요청은 재등록하지 않고 오류.
        await c.api.deleteMe(auth);
        await expectLater(
          c.api.deleteMe(auth),
          throwsA(
            isA<ApiException>().having(
              (e) => e.kind,
              'kind',
              ApiErrorKind.unknownDevice,
            ),
          ),
        );
      } finally {
        c.api.close();
      }
    });
  });
}
