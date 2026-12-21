// 테스트용 가짜 서버(S4). 실제 앱은 쓰지 않는다.
//
// - [FakeContactServer]: HTTP 수준의 메모리 우체통 서버. [HttpApiClient] 에 http.Client 로 끼워
//   서명·시각·재등록·페이지 넘기기를 실제처럼 확인한다. PROTOCOL 규칙 중 최소한만 구현한다:
//   서명 확인(4.2, 등록은 4.3), 시각 차이 5분(`clock_skew` + `now`), nonce 다시 쓰기(`replay`),
//   등록 201/200, 없는 기기 `unknown_device`, 가져오기의 1MiB 상한과 `more`, ack, 기기 지우기.
//   모든 응답에 `X-Contact-Now`.
// - [FakeApiClient]: [ApiClient] 를 바로 흉내 내는 아주 작은 가짜(화면 테스트용). 실패를 차례로
//   넣어 둘 수 있고, 등록 요청을 기록한다.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/clock.dart';
import '../crypto/b64u.dart';
import '../crypto/identity.dart';
import '../crypto/primitives.dart';
import 'api_client.dart';
import 'signer.dart';

/// 가짜 서버에 남는 요청 기록.
class FakeRequestLog {
  FakeRequestLog(this.method, this.requestUri, this.headers, this.body);

  final String method;

  /// 받은 경로+쿼리(요청 줄 그대로).
  final String requestUri;
  final Map<String, String> headers;
  final Uint8List body;
}

class _Device {
  _Device(this.signPub, this.deliveryHash, this.nextSeq);
  final Uint8List signPub;
  Uint8List deliveryHash;
  int nextSeq;
  final List<FetchedEnvelope> inbox = [];
}

/// HTTP 수준의 메모리 우체통 서버.
class FakeContactServer extends http.BaseClient {
  FakeContactServer({required this.clock});

  /// 서버 시계.
  final Clock clock;

  /// 받은 요청(순서대로).
  final List<FakeRequestLog> requests = [];

  /// 성공한 등록 수(201·200).
  int registrations = 0;

  /// 응답 머리를 보내기 전에 기다릴 일(왕복 시간 흉내). 테스트가 넣는다.
  Future<void> Function()? beforeResponse;

  final Map<String, _Device> _devices = {};
  final Set<String> _nonces = {};
  int _seqStart = 1000;

  /// 등록된 기기인지.
  bool isRegistered(String deviceId) => _devices.containsKey(deviceId);

  /// 저장된 delivery_hash(b64u).
  String? deliveryHashOf(String deviceId) {
    final d = _devices[deviceId];
    return d == null ? null : b64uEncode(d.deliveryHash);
  }

  /// 기기를 지운다(90일 미사용 삭제 흉내).
  void forget(String deviceId) => _devices.remove(deviceId);

  /// [deviceId] 에게 봉투 하나를 넣는다. 만든 seq 를 돌려준다.
  int deliver(String deviceId, List<int> body, {int ttlMs = 3600000}) {
    final d = _devices[deviceId]!;
    final now = _nowMs();
    final seq = d.nextSeq++;
    d.inbox.add(
      FetchedEnvelope(
        seq: seq,
        id: b64uEncode(randomBytes(16)),
        serverTs: now,
        expiresAt: now + ttlMs,
        body: Uint8List.fromList(body),
      ),
    );
    return seq;
  }

  int _nowMs() => clock.now().millisecondsSinceEpoch;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final uri = request.url;
    final requestUri = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    requests.add(
      FakeRequestLog(
        request.method,
        requestUri,
        Map.of(request.headers),
        Uint8List.fromList(body),
      ),
    );
    final hook = beforeResponse;
    if (hook != null) await hook();
    final (status, json) = await _handle(
      request.method,
      requestUri,
      request.headers,
      body,
    );
    final bytes = json == null ? <int>[] : utf8.encode(jsonEncode(json));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: request,
      headers: {
        'x-contact-now': _nowMs().toString(),
        if (json != null) 'content-type': 'application/json',
      },
    );
  }

  (int, Object?) _err(int status, String code, [Map<String, Object>? more]) =>
      (status, {'error': code, ...?more});

  Future<(int, Object?)> _handle(
    String method,
    String requestUri,
    Map<String, String> headers,
    List<int> body,
  ) async {
    String? h(String name) => headers[name] ?? headers[name.toLowerCase()];
    final dev = h(SigHeaders.device);
    final ts = h(SigHeaders.ts);
    final nonce = h(SigHeaders.nonce);
    final sig = h(SigHeaders.sig);
    if (dev == null ||
        ts == null ||
        nonce == null ||
        sig == null ||
        !isB64u(dev, 16) ||
        !isB64u(nonce, 16) ||
        !isB64u(sig, 64) ||
        !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(ts)) {
      return _err(401, 'bad_signature');
    }
    final now = _nowMs();
    if ((now - int.parse(ts)).abs() > 300000) {
      return _err(401, 'clock_skew', {'now': now});
    }
    final isRegister = method == 'POST' && requestUri == '/v1/devices';
    Uint8List pub;
    Map<String, dynamic>? regBody;
    if (isRegister) {
      try {
        regBody = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        pub = b64uDecode(regBody['sign_pub'] as String, length: 32);
        b64uDecode(regBody['delivery_hash'] as String, length: 32);
      } catch (_) {
        return _err(400, 'bad_request');
      }
      if (b64uEncode(await deviceIdOf(pub)) != dev) {
        return _err(401, 'bad_signature');
      }
    } else {
      final d = _devices[dev];
      if (d == null) return _err(401, 'unknown_device');
      pub = d.signPub;
    }
    final msg = await signingBytes(
      method: method,
      requestUri: requestUri,
      ts: ts,
      nonce: nonce,
      body: body,
    );
    if (!await ed25519Verify(pub, msg, b64uDecode(sig))) {
      return _err(401, 'bad_signature');
    }
    if (!_nonces.add('$dev/$nonce')) return _err(401, 'replay');

    if (isRegister) {
      final hash = b64uDecode(regBody!['delivery_hash'] as String);
      final existing = _devices[dev];
      registrations++;
      if (existing != null) {
        existing.deliveryHash = hash;
        return (200, {'device_id': dev});
      }
      _devices[dev] = _Device(pub, hash, _seqStart);
      _seqStart += 1000000;
      return (201, {'device_id': dev});
    }
    final d = _devices[dev]!;
    if (method == 'DELETE' && requestUri == '/v1/devices/me') {
      _devices.remove(dev);
      return (204, null);
    }
    if (method == 'GET' && requestUri.startsWith('/v1/envelopes?')) {
      final q = Uri.splitQueryString(requestUri.substring(14));
      final after = int.tryParse(q['after'] ?? '0') ?? 0;
      final limit = int.tryParse(q['limit'] ?? '100') ?? 100;
      final list = <Map<String, Object>>[];
      var bytes = 0;
      var more = false;
      for (final e in d.inbox.where(
        (e) => e.seq > after && e.expiresAt > now,
      )) {
        if (list.length >= limit ||
            (list.isNotEmpty && bytes + e.body.length > 1048576)) {
          more = true;
          break;
        }
        bytes += e.body.length;
        list.add({
          'seq': e.seq,
          'id': e.id,
          'server_ts': e.serverTs,
          'expires_at': e.expiresAt,
          'body': b64uEncode(e.body),
        });
      }
      return (200, {'now': now, 'envelopes': list, 'more': more});
    }
    if (method == 'POST' && requestUri == '/v1/envelopes/ack') {
      final ids = (jsonDecode(utf8.decode(body))['ids'] as List).toSet();
      final before = d.inbox.length;
      d.inbox.removeWhere((e) => ids.contains(e.id));
      return (200, {'deleted': before - d.inbox.length});
    }
    return _err(404, 'not_found');
  }
}

/// 화면 테스트용 아주 작은 [ApiClient].
class FakeApiClient implements ApiClient {
  /// 다음 등록 요청들이 차례로 던질 오류(비면 성공).
  final List<Object> registerFailures = [];

  /// 등록 요청이 끝나기 전에 기다릴 것(두 번 누르기 시험용).
  Completer<void>? registerGate;

  /// 받은 등록 요청: (sign_pub b64u, delivery_hash b64u).
  final List<(String, String)> registerCalls = [];

  /// 등록 요청을 받는 순간에 부를 함수(저장 순서 시험용).
  Future<void> Function()? onRegister;

  final Set<String> _known = {};

  @override
  Future<RegisterResult> register(DeviceAuth auth) async {
    registerCalls.add((
      b64uEncode(auth.keys.public.signPub),
      b64uEncode(auth.deliveryHash),
    ));
    final hook = onRegister;
    if (hook != null) await hook();
    final gate = registerGate;
    if (gate != null) await gate.future;
    if (registerFailures.isNotEmpty) throw registerFailures.removeAt(0);
    final created = _known.add(auth.deviceId);
    return RegisterResult(deviceId: auth.deviceId, created: created);
  }

  @override
  Future<void> deleteMe(DeviceAuth auth) async {
    _known.remove(auth.deviceId);
  }

  @override
  Future<EnvelopePage> fetchPage(
    DeviceAuth auth, {
    int after = 0,
    int limit = maxFetchLimit,
  }) async => const EnvelopePage(envelopes: [], more: false);

  @override
  Future<int> ack(DeviceAuth auth, List<String> ids) async => 0;

  /// close() 를 부른 횟수.
  int closes = 0;

  @override
  void close() => closes++;
}
