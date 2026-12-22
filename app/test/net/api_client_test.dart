// 서버 클라이언트(S4): 오류 코드, 리디렉트, 응답 크기, 서버 시각, clock_skew·unknown_device 다시
// 보내기, 가져오기 페이지 넘기기.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/net/signer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const int t0 = 1766307600000; // 2025-12-21 09:00 UTC

/// 가짜 왕복 시간 재기(마이크로초).
class FakeTicker {
  int micros = 0;
  int call() => micros;
  void addMs(int ms) => micros += ms * 1000;
}

class Env {
  Env({int serverAheadMs = 0, http.Client? client}) {
    device = FakeClock(DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true));
    serverClock = _OffsetClock(device, serverAheadMs);
    server = FakeContactServer(clock: serverClock);
    time = ServerTime(clock: device, deviceClock: device);
    api = HttpApiClient(
      origin: 'https://contact.example',
      time: time,
      client: client ?? server,
      ticker: ticker.call,
    );
  }

  late final FakeClock device;
  late final Clock serverClock;
  late final FakeContactServer server;
  late final ServerTime time;
  late final HttpApiClient api;
  final FakeTicker ticker = FakeTicker();
}

class _OffsetClock implements Clock {
  _OffsetClock(this.base, this.aheadMs);
  final Clock base;
  final int aheadMs;
  @override
  DateTime now() => base.now().add(Duration(milliseconds: aheadMs));
}

Future<DeviceAuth> newAuth() async => DeviceAuth(
  keys: await IdentityKeys.generate(),
  deliveryHash: List.generate(32, (i) => i),
);

http.Response _json(int status, Object body, {Map<String, String>? headers}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?headers},
    );

Matcher throwsApi(ApiErrorKind kind) =>
    throwsA(isA<ApiException>().having((e) => e.kind, 'kind', kind));

void main() {
  test('api_client_maps_error_codes', () async {
    const table = {
      'bad_request': ApiErrorKind.badRequest,
      'bad_signature': ApiErrorKind.badSignature,
      'replay': ApiErrorKind.replay,
      'rate_limited': ApiErrorKind.rateLimited,
      'mailbox_full': ApiErrorKind.mailboxFull,
      'server_full': ApiErrorKind.serverFull,
      'not_found': ApiErrorKind.notFound,
      'unknown_recipient': ApiErrorKind.unknownRecipient,
      'internal': ApiErrorKind.internal,
      'invite_unavailable': ApiErrorKind.inviteUnavailable,
      'conflict': ApiErrorKind.conflict,
      'too_many_invites': ApiErrorKind.tooManyInvites,
      'some_future_code': ApiErrorKind.other,
    };
    final auth = await newAuth();
    for (final e in table.entries) {
      final env = Env(
        client: MockClient(
          (_) async => _json(
            e.key == 'rate_limited' ? 429 : 400,
            {'error': e.key},
            headers: {'retry-after': '7', 'x-contact-now': '$t0'},
          ),
        ),
      );
      try {
        await env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']);
        fail('오류가 나야 함');
      } on ApiException catch (err) {
        expect(err.kind, e.value, reason: e.key);
        if (e.key == 'rate_limited') {
          expect(err.retryAfter, const Duration(seconds: 7));
        }
        // 내용·ID 는 담지 않는다.
        expect(err.toString(), 'ApiException(${e.value.name})');
      }
    }
    // 본문이 JSON 이 아니면 상태로: 5xx → internal, 429 → rate_limited, 그 밖 → badResponse.
    for (final (status, kind) in [
      (502, ApiErrorKind.internal),
      (429, ApiErrorKind.rateLimited),
      (418, ApiErrorKind.badResponse),
    ]) {
      final env = Env(
        client: MockClient((_) async => http.Response('<html>', status)),
      );
      await expectLater(
        env.api.fetchPage(auth),
        throwsApi(kind),
        reason: '$status',
      );
    }
    // 네트워크 오류.
    final env = Env(
      client: MockClient((_) async => throw const SocketException('x')),
    );
    await expectLater(env.api.fetchPage(auth), throwsApi(ApiErrorKind.network));
    final env2 = Env(
      client: MockClient((_) async => throw http.ClientException('x')),
    );
    await expectLater(env2.api.register(auth), throwsApi(ApiErrorKind.network));
  });

  test('성공 응답 모양이 틀리면 badResponse', () async {
    final auth = await newAuth();
    for (final body in [
      {'device_id': 'AAAAAAAAAAAAAAAAAAAAAA'}, // 다른 기기 ID
      {'nope': 1},
    ]) {
      final env = Env(client: MockClient((_) async => _json(201, body)));
      await expectLater(
        env.api.register(auth),
        throwsApi(ApiErrorKind.badResponse),
      );
    }
    for (final body in [
      {'envelopes': [], 'more': 'yes'},
      {
        'envelopes': [
          {
            'seq': 1,
            'id': 'short',
            'server_ts': 1,
            'expires_at': 2,
            'body': 'AA',
          },
        ],
        'more': false,
      },
      {
        'envelopes': [
          {
            'seq': 1,
            'id': 'AAAAAAAAAAAAAAAAAAAAAA',
            'server_ts': 1,
            'expires_at': 2,
            'body': '',
          },
        ],
        'more': false,
      },
    ]) {
      final env = Env(client: MockClient((_) async => _json(200, body)));
      await expectLater(
        env.api.fetchPage(auth),
        throwsApi(ApiErrorKind.badResponse),
      );
    }
  });

  test('api_client_no_redirect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var followed = 0;
    server.listen((req) async {
      if (req.uri.path == '/elsewhere') followed++;
      req.response.statusCode = 302;
      req.response.headers.set('location', '/elsewhere');
      req.response.headers.set('X-Contact-Now', '$t0');
      await req.response.close();
    });
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
    );
    final api = HttpApiClient(
      origin: 'http://127.0.0.1:${server.port}',
      time: ServerTime(clock: device, deviceClock: device),
    );
    try {
      await expectLater(
        api.fetchPage(await newAuth()),
        throwsA(
          isA<ApiException>()
              .having((e) => e.kind, 'kind', ApiErrorKind.badResponse)
              .having((e) => e.status, 'status', 302),
        ),
      );
    } finally {
      api.close();
      await server.close(force: true);
    }
    expect(followed, 0);
  });

  test('api_client_response_size_capped', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 200;
      req.response.headers.set('X-Contact-Now', '$t0');
      final declared = req.uri.query.contains('limit=1&');
      final chunk = List.filled(64 * 1024, 0x20);
      if (declared) req.response.contentLength = 3 * 1024 * 1024;
      try {
        for (var i = 0; i < 48; i++) {
          req.response.add(chunk);
          await req.response.flush();
        }
        await req.response.close();
      } catch (_) {
        // 앱이 끊음.
      }
    });
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
    );
    final api = HttpApiClient(
      origin: 'http://127.0.0.1:${server.port}',
      time: ServerTime(clock: device, deviceClock: device),
    );
    final auth = await newAuth();
    try {
      // Content-Length 없이(chunked) 3MiB.
      await expectLater(
        api.fetchPage(auth, limit: 2),
        throwsApi(ApiErrorKind.badResponse),
      );
      // Content-Length 로 3MiB 를 알림 → 읽기 전에 끊음.
      await expectLater(
        api.fetchPage(auth, limit: 1, after: 1),
        throwsApi(ApiErrorKind.badResponse),
      );
    } finally {
      api.close();
      await server.close(force: true);
    }
    expect(api.maxResponseBytes, 2 * 1024 * 1024);
  });

  test('응답 크기 한도 바로 아래는 받는다', () async {
    final env = Env(
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode('{"now":1,"envelopes":[],"more":false}') +
              List.filled(1024, 0x20),
          200,
        ),
      ),
    );
    final page = await env.api.fetchPage(await newAuth());
    expect(page.more, isFalse);
  });

  test('시간 초과(15초)는 network', () async {
    final auth = await newAuth();
    final env = Env(
      client: MockClient((_) => Completer<http.Response>().future),
    );
    final api = HttpApiClient(
      origin: 'https://contact.example',
      time: env.time,
      client: MockClient((_) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 50),
    );
    await expectLater(api.fetchPage(auth), throwsApi(ApiErrorKind.network));
    expect(env.api.timeout, const Duration(seconds: 15));
  });

  test('api_client_updates_offset', () async {
    final env = Env(serverAheadMs: 90000); // 서버가 1분 30초 앞섬(5분 안이라 skew 아님)
    final auth = await newAuth();
    env.server.beforeResponse = () async => env.ticker.addMs(300);
    await env.api.register(auth);
    expect(env.time.measured, isTrue);
    expect(env.time.offsetMs, 90000);
    expect(env.time.serverNowMs(), t0 + 90000);
    // 오류 응답의 X-Contact-Now 도 쓴다.
    final env2 = Env(serverAheadMs: -40000);
    await expectLater(
      env2.api.deleteMe(auth),
      throwsApi(ApiErrorKind.unknownDevice),
    );
    expect(env2.time.offsetMs, -40000);
    // 왕복이 2초를 넘으면 쓰지 않는다.
    final env3 = Env(serverAheadMs: 120000);
    env3.server.beforeResponse = () async => env3.ticker.addMs(2001);
    await env3.api.register(auth);
    expect(env3.time.measured, isFalse);
    expect(env3.time.offsetMs, 0);
    // 2초 정확히는 쓴다.
    final env4 = Env(serverAheadMs: 120000);
    env4.server.beforeResponse = () async => env4.ticker.addMs(2000);
    await env4.api.register(auth);
    expect(env4.time.offsetMs, 120000);
    // 헤더가 숫자가 아니면 무시.
    final env5 = Env(
      client: MockClient(
        (_) async =>
            _json(200, {'deleted': 0}, headers: {'x-contact-now': '+123'}),
      ),
    );
    await env5.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']);
    expect(env5.time.measured, isFalse);
  });

  test('clock_skew_retry_once', () async {
    // 서버가 1시간 앞섬: 첫 요청은 clock_skew, 본문 now 로 고쳐 한 번 더 → 성공.
    final env = Env(serverAheadMs: 3600000);
    // 첫 응답은 왕복이 길어(3초) X-Contact-Now 로는 고치지 못하는 상황.
    var n = 0;
    env.server.beforeResponse = () async {
      if (n++ == 0) env.ticker.addMs(3000);
    };
    final auth = await newAuth();
    final r = await env.api.register(auth);
    expect(r.created, isTrue);
    expect(env.server.requests, hasLength(2));
    final a = env.server.requests[0].headers;
    final b = env.server.requests[1].headers;
    expect(a[SigHeaders.nonce], isNot(b[SigHeaders.nonce]));
    expect(int.parse(b[SigHeaders.ts]!), t0 + 3600000);
    // 계속 clock_skew 면 한 번만 다시 보내고 오류.
    var calls = 0;
    final env2 = Env(
      client: MockClient((_) async {
        calls++;
        return _json(401, {'error': 'clock_skew', 'now': t0 + 999999999});
      }),
    );
    await expectLater(
      env2.api.fetchPage(auth),
      throwsApi(ApiErrorKind.clockSkew),
    );
    expect(calls, 2);
  });

  test('closed_client_never_reregisters (S11a 넓은 검정 1·2번)', () async {
    final auth = await newAuth();
    final log = <String>[];
    final gate = Completer<void>();
    final env = Env(
      client: MockClient((req) async {
        log.add('${req.method} ${req.url.path}');
        if (req.url.path == '/v1/devices') {
          return _json(201, {'device_id': auth.deviceId});
        }
        // 서버가 이미 기기를 지운 뒤 늦게 온 응답.
        await gate.future;
        return _json(401, {'error': 'unknown_device'});
      }),
    );
    // 가져오기 중(응답 기다림)에 클라이언트를 닫는다(모두 지우기).
    final f = env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']);
    await pumpEventQueue();
    env.api.close();
    gate.complete();
    await expectLater(f, throwsApi(ApiErrorKind.network));
    expect(log, ['POST /v1/envelopes/ack'], reason: '재등록(POST /v1/devices) 없음');
    // 닫힌 뒤의 요청은 보내지도 않는다.
    await expectLater(env.api.fetchPage(auth), throwsApi(ApiErrorKind.network));
    await expectLater(
      env.api.setPush(auth, 'fcm', 'tok'),
      throwsApi(ApiErrorKind.network),
    );
    expect(log, hasLength(1));
  });

  test('unknown_device_reregisters_once', () async {
    final env = Env();
    final auth = await newAuth();
    await env.api.register(auth);
    final hash = env.server.deliveryHashOf(auth.deviceId);
    expect(env.server.registrations, 1);
    // 서버가 기기를 지움(90일 미사용 등) → 동시에 세 요청.
    env.server.forget(auth.deviceId);
    final pages = await Future.wait([
      env.api.fetchPage(auth),
      env.api.fetchPage(auth, after: 5),
      env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']),
    ]);
    expect(pages, hasLength(3));
    expect(env.server.registrations, 2); // 재등록은 한 번
    expect(env.server.isRegistered(auth.deviceId), isTrue);
    expect(env.server.deliveryHashOf(auth.deviceId), hash); // 같은 delivery_hash
    final regs = env.server.requests
        .where((r) => r.requestUri == '/v1/devices')
        .toList();
    expect(regs, hasLength(2));
    expect(regs[0].body, regs[1].body);

    // 다시 보낸 요청도 unknown_device 면 오류로 끝(반복 없음).
    final log = <String>[];
    final env2 = Env(
      client: MockClient((req) async {
        log.add('${req.method} ${req.url.path}');
        if (req.url.path == '/v1/devices') {
          return _json(200, {'device_id': auth.deviceId});
        }
        return _json(401, {'error': 'unknown_device'});
      }),
    );
    await expectLater(
      env2.api.fetchPage(auth),
      throwsApi(ApiErrorKind.unknownDevice),
    );
    expect(log, ['GET /v1/envelopes', 'POST /v1/devices', 'GET /v1/envelopes']);
    // 등록 요청 자체와 기기 지우기에는 재등록하지 않는다.
    log.clear();
    await expectLater(
      env2.api.deleteMe(auth),
      throwsApi(ApiErrorKind.unknownDevice),
    );
    expect(log, ['DELETE /v1/devices/me']);
    final env3 = Env(
      client: MockClient((_) async => _json(401, {'error': 'unknown_device'})),
    );
    await expectLater(
      env3.api.register(auth),
      throwsApi(ApiErrorKind.unknownDevice),
    );
  });

  test('fetch_pages_by_more_not_count', () async {
    final env = Env();
    final auth = await newAuth();
    await env.api.register(auth);
    // 60KiB 봉투 20개: 1MiB 상한 때문에 첫 페이지는 17개(limit 100 보다 적은데 more = true).
    for (var i = 0; i < 20; i++) {
      env.server.deliver(auth.deviceId, List.filled(60 * 1024, i));
    }
    final pages = <int>[];
    final n = await fetchAllEnvelopes(env.api, auth, (page) async {
      pages.add(page.length);
    });
    expect(n, 20);
    expect(pages, [17, 3]);
    final gets = env.server.requests.where((r) => r.method == 'GET').toList();
    expect(gets.first.requestUri, '/v1/envelopes?after=0&limit=100');
    expect(gets, hasLength(2));
    // 두 번째 페이지는 첫 페이지 마지막 seq 다음부터.
    expect(gets[1].requestUri, startsWith('/v1/envelopes?after='));
    expect(gets[1].requestUri, isNot(contains('after=0&')));
    // 다음 가져오기는 다시 after=0(저장하지 않음).
    env.server.requests.clear();
    await fetchAllEnvelopes(env.api, auth, (_) async {});
    expect(
      env.server.requests.first.requestUri,
      '/v1/envelopes?after=0&limit=100',
    );
  });

  test('fetch_stops_if_seq_not_increasing', () async {
    final auth = await newAuth();
    var calls = 0;
    final page = {
      'now': t0,
      'envelopes': [
        {
          'seq': 5,
          'id': b64uEncode(List.filled(16, 1)),
          'server_ts': t0,
          'expires_at': t0 + 3600000,
          'body': 'AQ',
        },
      ],
      'more': true,
    };
    final env = Env(
      client: MockClient((_) async {
        calls++;
        return _json(200, page);
      }),
    );
    await expectLater(
      fetchAllEnvelopes(env.api, auth, (_) async {}),
      throwsApi(ApiErrorKind.badResponse),
    );
    expect(calls, 2);
    // more 인데 빈 페이지도 멈춘다.
    final env2 = Env(
      client: MockClient(
        (_) async => _json(200, {'now': t0, 'envelopes': [], 'more': true}),
      ),
    );
    await expectLater(
      fetchAllEnvelopes(env2.api, auth, (_) async {}),
      throwsApi(ApiErrorKind.badResponse),
    );
  });

  test('ack 와 기기 지우기', () async {
    final env = Env();
    final auth = await newAuth();
    await env.api.register(auth);
    env.server.deliver(auth.deviceId, [1, 2, 3]);
    final page = await env.api.fetchPage(auth);
    expect(await env.api.ack(auth, [page.envelopes.single.id]), 1);
    expect((await env.api.fetchPage(auth)).envelopes, isEmpty);
    await env.api.deleteMe(auth);
    expect(env.server.isRegistered(auth.deviceId), isFalse);
    expect(() => env.api.ack(auth, []), throwsArgumentError);
    expect(() => env.api.ack(auth, ['bad']), throwsArgumentError);
  });

  test('reregister_backs_off_after_failure', () async {
    final auth = await newAuth();
    final log = <String>[];
    var registerStatus = 429;
    var knownAfterRegister = false;
    final ticker = FakeTicker();
    final time = ServerTime(
      clock: FakeClock(DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true)),
      deviceClock: FakeClock(
        DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
      ),
    );
    final api = HttpApiClient(
      origin: 'https://contact.example',
      time: time,
      ticker: ticker.call,
      client: MockClient((req) async {
        log.add('${req.method} ${req.url.path}');
        if (req.url.path == '/v1/devices') {
          if (registerStatus == 429) {
            return _json(429, {'error': 'rate_limited'});
          }
          knownAfterRegister = true;
          return _json(200, {'device_id': auth.deviceId});
        }
        if (knownAfterRegister) {
          return _json(200, {'envelopes': [], 'more': false});
        }
        return _json(401, {'error': 'unknown_device'});
      }),
    );
    int regs() => log.where((e) => e == 'POST /v1/devices').length;

    // 첫 재등록이 429 로 실패 → 1분 쉼: 그동안 10번 가져와도 등록은 더 하지 않음.
    await expectLater(api.fetchPage(auth), throwsApi(ApiErrorKind.rateLimited));
    expect(regs(), 1);
    for (var i = 0; i < 10; i++) {
      await expectLater(
        api.fetchPage(auth),
        throwsApi(ApiErrorKind.unknownDevice),
      );
    }
    expect(regs(), 1);
    // 1분 지나면 다시 한 번 시도 → 또 실패 → 이번엔 2분 쉼.
    ticker.addMs(60 * 1000);
    await expectLater(api.fetchPage(auth), throwsApi(ApiErrorKind.rateLimited));
    expect(regs(), 2);
    ticker.addMs(60 * 1000);
    await expectLater(
      api.fetchPage(auth),
      throwsApi(ApiErrorKind.unknownDevice),
    );
    expect(regs(), 2);
    // 2분 다 지나면 재등록 성공 → 쉬기 풀림.
    ticker.addMs(60 * 1000);
    registerStatus = 200;
    final page = await api.fetchPage(auth);
    expect(page.envelopes, isEmpty);
    expect(regs(), 3);
  });

  test('재등록 직후에도 unknown_device 면 쉰다', () async {
    final auth = await newAuth();
    final log = <String>[];
    final env = Env(
      client: MockClient((req) async {
        log.add('${req.method} ${req.url.path}');
        if (req.url.path == '/v1/devices') {
          return _json(200, {'device_id': auth.deviceId});
        }
        return _json(401, {'error': 'unknown_device'});
      }),
    );
    for (var i = 0; i < 10; i++) {
      await expectLater(
        env.api.fetchPage(auth),
        throwsApi(ApiErrorKind.unknownDevice),
      );
    }
    // 처음 한 번만 등록(요청 = 가져오기 1 + 등록 1 + 다시 1 + 쉬는 동안 9).
    expect(log.where((e) => e == 'POST /v1/devices'), hasLength(1));
    expect(log, hasLength(12));
  });

  test('느린 최고 시각 고치기(sweep)가 요청을 시간 초과로 만들지 않는다', () async {
    final device = FakeClock(
      DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
    );
    final clock = MonotonicClock(device, highWaterMs: t0);
    final control = _SlowControl(clock, const Duration(milliseconds: 300));
    final time = ServerTime(
      clock: clock,
      deviceClock: device,
      control: control,
    );
    final auth = await newAuth();
    // 실제 HTTP(끊기 타이머가 실제로 연결을 끊는지까지 확인).
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      req.response.headers.set('X-Contact-Now', '${t0 + 3600000}');
      req.response.headers.contentType = ContentType.json;
      req.response.write('{"deleted":1}');
      await req.response.close();
    });
    final api = HttpApiClient(
      origin: 'http://127.0.0.1:${server.port}',
      time: time,
      timeout: const Duration(milliseconds: 100),
    );
    try {
      // 서버 시각이 1시간 앞 → 올리기(300ms 걸림). 한도 100ms 여도 요청은 성공.
      expect(await api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']), 1);
    } finally {
      api.close();
      await server.close(force: true);
    }
    expect(control.raised, t0 + 3600000);
  });

  test('범위 밖 X-Contact-Now·clock_skew now 는 무시하고 다음 요청 정상', () async {
    final auth = await newAuth();
    var n = 0;
    final env = Env(
      client: MockClient((req) async {
        n++;
        if (n == 1) {
          return _json(
            200,
            {'deleted': 0},
            headers: {'x-contact-now': '9999999999999999'},
          );
        }
        if (n == 2) {
          return _json(401, {'error': 'clock_skew', 'now': 8640000000000000});
        }
        return _json(200, {'deleted': 0}, headers: {'x-contact-now': '$t0'});
      }),
    );
    expect(await env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']), 0);
    expect(env.time.measured, isFalse);
    // 범위 밖 now 로는 다시 보내지 않고 오류.
    await expectLater(
      env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']),
      throwsApi(ApiErrorKind.clockSkew),
    );
    expect(env.time.serverNowMs(), t0);
    expect(await env.api.ack(auth, ['AAAAAAAAAAAAAAAAAAAAAA']), 0);
    expect(env.time.measured, isTrue);
  });

  test('s5_invite_claim_send_requests', () async {
    final seen = <http.Request>[];
    final env = Env(
      client: MockClient((req) async {
        seen.add(req);
        final now = {'x-contact-now': '$t0'};
        switch (req.url.path) {
          case '/v1/invites':
            return _json(201, {'expires_at': t0 + 86400000}, headers: now);
          case '/v1/invites/claim':
            return _json(200, <String, Object>{}, headers: now);
          case '/v1/envelopes':
            return _json(201, {
              'id': 'AAAAAAAAAAAAAAAAAAAAAA',
              'server_ts': t0,
              'expires_at': t0 + 3600000,
            }, headers: now);
        }
        return _json(404, {'error': 'not_found'});
      }),
    );
    final auth = await newAuth();
    expect(
      await env.api.createInvite(auth, 'BBBBBBBBBBBBBBBBBBBBBA'),
      t0 + 86400000,
    );
    expect(
      seen.last.headers.keys.map((k) => k.toLowerCase()),
      contains('x-contact-sig'),
    );
    await env.api.claimInvite('BBBBBBBBBBBBBBBBBBBBBA');
    // claim 은 인증 없음(서명 헤더를 붙이지 않음).
    expect(
      seen.last.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('x-contact-sig')),
    );
    expect(jsonDecode(seen.last.body), {'id': 'BBBBBBBBBBBBBBBBBBBBBA'});
    final token = List<int>.filled(32, 7);
    final r = await env.api.sendEnvelope(
      token: token,
      to: 'CCCCCCCCCCCCCCCCCCCCCA',
      ttl: 3600,
      body: [1, 2, 3],
    );
    expect(r.expiresAt, t0 + 3600000);
    final req = seen.last;
    expect(req.headers['X-Contact-Delivery'], b64uEncode(token));
    expect(
      req.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('x-contact-sig')),
    );
    expect(jsonDecode(req.body), {
      'to': 'CCCCCCCCCCCCCCCCCCCCCA',
      'ttl': 3600,
      'body': b64uEncode([1, 2, 3]),
    });
  });

  test('s5_claim_404_maps_invite_unavailable', () async {
    final env = Env(
      client: MockClient(
        (_) async => _json(404, {'error': 'invite_unavailable'}),
      ),
    );
    await expectLater(
      env.api.claimInvite('BBBBBBBBBBBBBBBBBBBBBA'),
      throwsApi(ApiErrorKind.inviteUnavailable),
    );
    final env2 = Env(
      client: MockClient((_) async => _json(409, {'error': 'conflict'})),
    );
    await expectLater(
      env2.api.createInvite(await newAuth(), 'BBBBBBBBBBBBBBBBBBBBBA'),
      throwsApi(ApiErrorKind.conflict),
    );
  });
}

class _SlowControl implements HighWaterControl {
  _SlowControl(this.clock, this.delay);
  final MonotonicClock clock;
  final Duration delay;
  int? raised;

  @override
  int get highWaterMs => clock.highWaterMs;

  @override
  Future<void> raiseTo(int ms) async {
    await Future<void>.delayed(delay);
    clock.raiseHighWaterTo(ms);
    raised = ms;
  }

  @override
  Future<void> lowerTo(int ms) async {}

  @override
  Future<int> maxServerSeen() async => 0;

  @override
  Future<void> recordServerSeen(int ms) async {}
}
