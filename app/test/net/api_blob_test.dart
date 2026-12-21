// 앱 서버 클라이언트의 사진 blob 요청(S7, PROTOCOL 3.2): 올리기(배달 토큰·octet-stream·쿼리), 받기(서명·기대 크기
// 한도), 지우기(없어도 성공), 오류 코드.
import 'dart:convert';
import 'dart:typed_data';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/net/signer.dart';
import 'package:flutter_test/flutter_test.dart';

const int t0 = 1766307600000;

Matcher throwsApi(ApiErrorKind kind) =>
    throwsA(isA<ApiException>().having((e) => e.kind, 'kind', kind));

void main() {
  late FakeClock clock;
  late FakeContactServer server;
  late HttpApiClient api;
  late DeviceAuth me;
  late DeviceAuth other;
  late Uint8List token;

  setUp(() async {
    clock = FakeClock(DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true));
    server = FakeContactServer(clock: clock);
    api = HttpApiClient(
      origin: 'https://contact.example',
      time: ServerTime(clock: clock, deviceClock: clock),
      client: server,
    );
    final t = newDeliveryToken();
    token = t.copyBytes();
    me = await DeviceAuth.fromToken(await IdentityKeys.generate(), t);
    other = await DeviceAuth.fromToken(
      await IdentityKeys.generate(),
      newDeliveryToken(),
    );
    await api.register(me);
    await api.register(other);
  });

  test('api_blob_upload_get_delete', () async {
    final blob = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final up = await api.uploadBlob(
      token: token,
      to: me.deviceId,
      ttl: 3600,
      blob: blob,
    );
    expect(isB64u(up.id, 16), isTrue);
    expect(up.expiresAt, t0 + 3600 * 1000);
    final req = server.requests.last;
    expect(req.method, 'POST');
    expect(req.requestUri, '/v1/blobs?to=${me.deviceId}&ttl=3600');
    expect(req.headers['Content-Type'], 'application/octet-stream');
    expect(req.headers['X-Contact-Delivery'], b64uEncode(token));
    // 보내기는 서명하지 않는다(보낸 사람을 서버가 모르게).
    expect(req.headers.containsKey(SigHeaders.device), isFalse);

    // 받는 사람만 받을 수 있다.
    await expectLater(
      api.getBlob(other, up.id, maxBytes: blob.length),
      throwsApi(ApiErrorKind.notFound),
    );
    final got = await api.getBlob(me, up.id, maxBytes: blob.length);
    expect(got, blob);
    expect(server.requests.last.headers[SigHeaders.device], me.deviceId);

    // 서버의 바이트 응답이 기대 크기보다 크면 끊는다(다시 받아도 같은 바이트 — tooLarge).
    await expectLater(
      api.getBlob(me, up.id, maxBytes: blob.length - 1),
      throwsApi(ApiErrorKind.tooLarge),
    );

    // 종속 포털·프록시: 리디렉트, 오류 코드 없는 HTML 오류, 200 HTML 은 모두 badResponse(일시 실패, S7 고침).
    server.blobGetRaw.addAll([
      (302, 'text/html', utf8.encode('<a href="http://login">')),
      (403, 'text/html', utf8.encode('<html>blocked</html>')),
      (200, 'text/html; charset=utf-8', List.filled(blob.length * 4, 0x20)),
    ]);
    for (var i = 0; i < 3; i++) {
      await expectLater(
        api.getBlob(me, up.id, maxBytes: blob.length),
        throwsApi(ApiErrorKind.badResponse),
      );
    }
    expect(await api.getBlob(me, up.id, maxBytes: blob.length), blob);

    // 남의 지우기는 아무 일 없음, 내 지우기는 지움, 다시 지워도 성공.
    await api.deleteBlob(other, up.id);
    expect(server.blobs, contains(up.id));
    await api.deleteBlob(me, up.id);
    expect(server.blobs, isEmpty);
    await api.deleteBlob(me, up.id);
    await expectLater(
      api.getBlob(me, up.id, maxBytes: blob.length),
      throwsApi(ApiErrorKind.notFound),
    );
  });

  test('blob 올리기 오류: 틀린 토큰 404, 서버 오류 코드, 잘못된 인자', () async {
    final blob = Uint8List(10);
    await expectLater(
      api.uploadBlob(
        token: Uint8List(32),
        to: me.deviceId,
        ttl: 3600,
        blob: blob,
      ),
      throwsApi(ApiErrorKind.unknownRecipient),
    );
    server.blobUploadFailures.add((507, 'mailbox_full'));
    await expectLater(
      api.uploadBlob(token: token, to: me.deviceId, ttl: 3600, blob: blob),
      throwsApi(ApiErrorKind.mailboxFull),
    );
    expect(
      () => api.uploadBlob(
        token: token,
        to: me.deviceId,
        ttl: 3600,
        blob: Uint8List(0),
      ),
      throwsArgumentError,
    );
    expect(
      () => api.uploadBlob(
        token: token,
        to: me.deviceId,
        ttl: 3600,
        blob: Uint8List(maxBlobBytes + 1),
      ),
      throwsArgumentError,
    );
    expect(() => api.getBlob(me, '../x', maxBytes: 10), throwsArgumentError);
  });

  test('만료된 blob 은 받을 수 없음', () async {
    final up = await api.uploadBlob(
      token: token,
      to: me.deviceId,
      ttl: 3600,
      blob: Uint8List(4),
    );
    clock.advance(const Duration(hours: 1));
    await expectLater(
      api.getBlob(me, up.id, maxBytes: 4),
      throwsApi(ApiErrorKind.notFound),
    );
  });
}
