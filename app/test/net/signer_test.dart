// 요청 서명(PROTOCOL 4장): 서버(Go)와 같은 벡터 파일로 확인하고, 실제로 보낸 바이트가 서명한
// 바이트와 같은지 본다.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/net/signer.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

void main() {
  test('signer_matches_protocol_bytes', () async {
    // 테스트 작업 폴더는 app/ 이다. 서버 테스트(TestSignatureVectorFromApp)도 이 파일을 읽는다.
    final v =
        jsonDecode(
              File(
                '../server/internal/auth/testdata/app_signature_vector.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final keys = await IdentityKeys.restore(
      signSeed: _hex(v['seed_hex'] as String),
      dhPrivate: List.filled(32, 7),
    );
    expect(b64uEncode(keys.public.signPub), v['sign_pub_b64u']);
    final signer = RequestSigner(keys);
    expect(signer.deviceId, v['device_id']);
    final cases = v['cases'] as List;
    expect(cases.length, greaterThanOrEqualTo(3));
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final body = b64uDecode(c['body_b64u'] as String);
      final bytes = await signingBytes(
        method: c['method'] as String,
        requestUri: c['request_uri'] as String,
        ts: c['ts'] as String,
        nonce: c['nonce'] as String,
        body: body,
      );
      expect(bytes, _hex(c['signing_bytes_hex'] as String), reason: c['name']);
      final headers = await signer.sign(
        method: c['method'] as String,
        requestUri: c['request_uri'] as String,
        tsMs: int.parse(c['ts'] as String),
        body: body,
        nonce: b64uDecode(c['nonce'] as String),
      );
      expect(headers[SigHeaders.sig], c['sig_b64u'], reason: c['name']);
      expect(headers[SigHeaders.ts], c['ts']);
      expect(headers[SigHeaders.nonce], c['nonce']);
      expect(headers[SigHeaders.device], v['device_id']);
    }
  });

  test('nonce 는 요청마다 새 값(16바이트)', () async {
    final keys = await IdentityKeys.generate();
    final s = RequestSigner(keys);
    final a = await s.sign(method: 'GET', requestUri: '/x', tsMs: 1, body: []);
    final b = await s.sign(method: 'GET', requestUri: '/x', tsMs: 1, body: []);
    expect(a[SigHeaders.nonce], isNot(b[SigHeaders.nonce]));
    expect(b64uDecode(a[SigHeaders.nonce]!), hasLength(16));
    expect(b64uDecode(a[SigHeaders.sig]!), hasLength(64));
  });

  test('signer_sends_exact_signed_bytes (가짜 서버)', () async {
    final clock = FakeClock(DateTime.utc(2026, 12, 21, 9));
    final server = FakeContactServer(clock: clock);
    final api = HttpApiClient(
      origin: 'https://contact.example',
      time: ServerTime(clock: clock, deviceClock: clock),
      client: server,
    );
    final keys = await IdentityKeys.generate();
    final auth = DeviceAuth(keys: keys, deliveryHash: List.filled(32, 1));
    await api.register(auth);
    await api.fetchPage(auth, after: 12, limit: 100);
    await api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']);
    for (final r in server.requests) {
      final ok = await ed25519Verify(
        keys.public.signPub,
        await signingBytes(
          method: r.method,
          requestUri: r.requestUri,
          ts: r.headers[SigHeaders.ts]!,
          nonce: r.headers[SigHeaders.nonce]!,
          body: r.body,
        ),
        b64uDecode(r.headers[SigHeaders.sig]!),
      );
      expect(ok, isTrue, reason: r.requestUri);
    }
    expect(server.requests[1].requestUri, '/v1/envelopes?after=12&limit=100');
    expect(server.requests[1].body, isEmpty);
    expect(server.requests[1].headers.containsKey('Content-Type'), isFalse);
    final ack = server.requests[2];
    expect(ack.headers['Content-Type'], 'application/json');
    expect(utf8.decode(ack.body), '{"ids":["AAAAAAAAAAAAAAAAAAAAAA"]}');
  });

  test('signer_sends_exact_signed_bytes (실제 HTTP: 요청 줄·본문 그대로)', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <(String, String, List<int>, String?)>[];
    server.listen((req) async {
      final body = await req.fold<List<int>>([], (a, b) => a..addAll(b));
      seen.add((
        req.method,
        req.uri.toString(),
        body,
        req.headers.value('content-type'),
      ));
      req.response.statusCode = 200;
      req.response.headers.set('X-Contact-Now', '1766300000000');
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        req.method == 'GET'
            ? '{"now":1,"envelopes":[],"more":false}'
            : '{"deleted":0}',
      );
      await req.response.close();
    });
    final clock = FakeClock(DateTime.utc(2026, 12, 21, 9));
    final api = HttpApiClient(
      origin: 'http://127.0.0.1:${server.port}',
      time: ServerTime(clock: clock, deviceClock: clock),
    );
    final keys = await IdentityKeys.generate();
    final auth = DeviceAuth(keys: keys, deliveryHash: List.filled(32, 1));
    try {
      await api.fetchPage(auth, after: 1099511627775, limit: 7);
      await api.ack(auth, ['_-_-_-_-_-_-_-_-_-_-_w', 'AAAAAAAAAAAAAAAAAAAAAA']);
    } finally {
      api.close();
      await server.close(force: true);
    }
    expect(seen[0].$1, 'GET');
    expect(seen[0].$2, '/v1/envelopes?after=1099511627775&limit=7');
    expect(seen[0].$3, isEmpty);
    expect(seen[1].$2, '/v1/envelopes/ack');
    expect(
      utf8.decode(seen[1].$3),
      '{"ids":["_-_-_-_-_-_-_-_-_-_-_w","AAAAAAAAAAAAAAAAAAAAAA"]}',
    );
    // http 패키지가 charset 을 붙이지 않는다(서버는 application/json 그대로 받음).
    expect(seen[1].$4, 'application/json');
  });
}
