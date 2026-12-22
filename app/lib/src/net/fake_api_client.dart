// 테스트용 가짜 서버(S4). 실제 앱은 쓰지 않는다.
//
// - [FakeContactServer]: HTTP 수준의 메모리 우체통 서버. [HttpApiClient] 에 http.Client 로 끼워
//   서명·시각·재등록·페이지 넘기기를 실제처럼 확인한다. PROTOCOL 규칙 중 최소한만 구현한다:
//   서명 확인(4.2, 등록은 4.3), 시각 차이 5분(`clock_skew` + `now`), nonce 다시 쓰기(`replay`),
//   등록 201/200, 없는 기기 `unknown_device`, 가져오기의 1MiB 상한과 `more`, ack, 기기 지우기.
//   모든 응답에 `X-Contact-Now`. S5: 초대 만들기(201/200 멱등·409·20개 한도)·claim(한 번만, 인증 없음)·
//   봉투 보내기(배달 토큰 해시 비교, `unknown_recipient`). S7: 사진 blob 올리기(배달 토큰·octet-stream·10MiB)·
//   받기(받는 사람만, 바이트 그대로)·지우기(없어도 204).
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
import '../platform/push.dart' show isValidPushToken, pushKinds;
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

  /// 알림 (kind, token)(S10b). 없으면 null.
  (String, String)? push;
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

  // 초대: id → (만든 기기, 만료 ms).
  final Map<String, (String, int)> _invites = {};

  /// 살아 있는 초대 수(시험 확인용).
  int get liveInvites => _invites.values.where((v) => v.$2 > _nowMs()).length;

  /// 다음 봉투 보내기 요청들이 차례로 받을 (상태, 오류 코드). 비면 정상 처리.
  final List<(int, String)> sendFailures = [];

  /// 다음 claim 요청들이 차례로 받을 (상태, 오류 코드).
  final List<(int, String)> claimFailures = [];

  /// 다음 초대 만들기 요청들이 차례로 받을 (상태, 오류 코드).
  final List<(int, String)> inviteFailures = [];

  /// 다음 알림 토큰 PUT·DELETE 요청들이 차례로 받을 (상태, 오류 코드)(S10b).
  final List<(int, String)> pushFailures = [];

  /// [deviceId] 에 들어 있는 알림 (kind, token)(S10b). 없으면 null.
  (String, String)? pushOf(String deviceId) => _devices[deviceId]?.push;

  /// 사진 blob: id → (받는 기기, 바이트, 만료 ms)(S7).
  final Map<String, (String, Uint8List, int)> blobs = {};

  /// 다음 blob 올리기 요청들이 차례로 받을 (상태, 오류 코드).
  final List<(int, String)> blobUploadFailures = [];

  /// 다음 blob 받기 요청들이 차례로 받을 (상태, 오류 코드).
  final List<(int, String)> blobGetFailures = [];

  /// 다음 blob 지우기 요청들이 차례로 받을 (상태, 오류 코드)(S7 고침).
  final List<(int, String)> blobDeleteFailures = [];

  /// blob 받기 응답 전에 기다릴 것(느린 내려받기 흉내, S7 고침).
  Future<void> Function()? beforeBlobGet;

  /// 다음 blob 받기 요청들이 차례로 받을 날 응답 (상태, Content-Type, 본문) — 종속 포털·프록시 흉내(S7 고침).
  final List<(int, String, List<int>)> blobGetRaw = [];

  /// blob 받기 응답 바이트를 바꾼다(변조 시험).
  Uint8List Function(Uint8List bytes)? mapBlobDownload;

  /// 받은 봉투 보내기 요청의 body(b64u 를 푼 것) — 같은 바이트로 다시 보냈는지 확인용.
  final List<Uint8List> sentBodies = [];

  /// [deviceId] 의 받은 편지함 봉투들(시험이 순서를 바꿔 넣을 때).
  List<FetchedEnvelope> inboxOf(String deviceId) => _devices[deviceId]!.inbox;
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
    final raw = json is Uint8List;
    final odd = json is _RawResponse;
    final bytes = json == null
        ? <int>[]
        : odd
        ? json.body
        : raw
        ? json
        : utf8.encode(jsonEncode(json));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: request,
      headers: {
        'x-contact-now': _nowMs().toString(),
        if (odd)
          'content-type': json.contentType
        else if (json != null)
          'content-type': raw ? 'application/octet-stream' : 'application/json',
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
    // 서명 없는 경로(S5).
    if (method == 'POST' && requestUri == '/v1/invites/claim') {
      if (claimFailures.isNotEmpty) {
        final f = claimFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      final id = (jsonDecode(utf8.decode(body)) as Map)['id'] as String;
      final inv = _invites.remove(id);
      if (inv == null || inv.$2 <= _nowMs()) {
        return _err(404, 'invite_unavailable');
      }
      return (200, <String, Object>{});
    }
    if (method == 'POST' && requestUri == '/v1/envelopes') {
      if (sendFailures.isNotEmpty) {
        final f = sendFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      final m = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      final token = h('X-Contact-Delivery');
      final to = m['to'] as String;
      final ttl = m['ttl'] as int;
      if (token == null ||
          !isB64u(token, 32) ||
          ![3600, 86400, 604800].contains(ttl)) {
        return _err(400, 'bad_request');
      }
      final d = _devices[to];
      if (d == null ||
          b64uEncode(await sha256(b64uDecode(token))) !=
              b64uEncode(d.deliveryHash)) {
        return _err(404, 'unknown_recipient');
      }
      final bytes = b64uDecode(m['body'] as String);
      sentBodies.add(bytes);
      deliver(to, bytes, ttlMs: ttl * 1000);
      final e = d.inbox.last;
      return (
        201,
        {'id': e.id, 'server_ts': e.serverTs, 'expires_at': e.expiresAt},
      );
    }
    if (method == 'POST' && requestUri.startsWith('/v1/blobs?')) {
      if (blobUploadFailures.isNotEmpty) {
        final f = blobUploadFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      if ((h('Content-Type') ?? '').toLowerCase() !=
          'application/octet-stream') {
        return _err(415, 'unsupported_media_type');
      }
      if (body.isEmpty) return _err(400, 'bad_request');
      if (body.length > 10 * 1024 * 1024) return _err(413, 'too_large');
      final q = Uri.splitQueryString(requestUri.substring(10));
      final to = q['to'];
      final ttl = int.tryParse(q['ttl'] ?? '');
      final token = h('X-Contact-Delivery');
      if (to == null ||
          !isB64u(to, 16) ||
          ttl == null ||
          ![3600, 86400, 604800].contains(ttl) ||
          q.length != 2 ||
          token == null ||
          !isB64u(token, 32)) {
        return _err(400, 'bad_request');
      }
      final d = _devices[to];
      if (d == null ||
          b64uEncode(await sha256(b64uDecode(token))) !=
              b64uEncode(d.deliveryHash)) {
        return _err(404, 'unknown_recipient');
      }
      final id = b64uEncode(randomBytes(16));
      final exp = _nowMs() + ttl * 1000;
      blobs[id] = (to, Uint8List.fromList(body), exp);
      return (201, {'id': id, 'expires_at': exp});
    }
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
    if (requestUri == '/v1/devices/me/push' &&
        (method == 'PUT' || method == 'DELETE')) {
      if (pushFailures.isNotEmpty) {
        final f = pushFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      if (method == 'DELETE') {
        d.push = null;
        return (204, null);
      }
      final Object? m;
      try {
        m = jsonDecode(utf8.decode(body));
      } catch (_) {
        return _err(400, 'bad_request');
      }
      if (m is! Map || m.length != 2) return _err(400, 'bad_request');
      final kind = m['kind'];
      var token = m['token'];
      if (kind is! String ||
          token is! String ||
          !pushKinds.contains(kind) ||
          !isValidPushToken(token)) {
        return _err(400, 'bad_request');
      }
      if (kind != 'fcm') token = token.toLowerCase();
      // 같은 토큰을 가진 다른 기기 것은 지운다(PROTOCOL 3.2).
      for (final other in _devices.values) {
        if (other != d && other.push?.$2 == token) other.push = null;
      }
      d.push = (kind, token);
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
    if (method == 'POST' && requestUri == '/v1/invites') {
      if (inviteFailures.isNotEmpty) {
        final f = inviteFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      final id = (jsonDecode(utf8.decode(body)) as Map)['id'] as String;
      final existing = _invites[id];
      if (existing != null && existing.$2 > now) {
        if (existing.$1 != dev) return _err(409, 'conflict');
        return (200, {'expires_at': existing.$2});
      }
      final live = _invites.values
          .where((v) => v.$1 == dev && v.$2 > now)
          .length;
      if (live >= 20) return _err(429, 'too_many_invites');
      final exp = now + 24 * 3600 * 1000;
      _invites[id] = (dev, exp);
      return (201, {'expires_at': exp});
    }
    if (requestUri.startsWith('/v1/blobs/') &&
        (method == 'GET' || method == 'DELETE')) {
      final id = requestUri.substring(10);
      final b = blobs[id];
      final mine = b != null && b.$1 == dev && b.$3 > now;
      if (method == 'DELETE') {
        if (blobDeleteFailures.isNotEmpty) {
          final f = blobDeleteFailures.removeAt(0);
          return _err(f.$1, f.$2);
        }
        if (mine) blobs.remove(id);
        return (204, null);
      }
      final gate = beforeBlobGet;
      if (gate != null) await gate();
      if (blobGetRaw.isNotEmpty) {
        final r = blobGetRaw.removeAt(0);
        return (r.$1, _RawResponse(r.$2, r.$3));
      }
      if (blobGetFailures.isNotEmpty) {
        final f = blobGetFailures.removeAt(0);
        return _err(f.$1, f.$2);
      }
      if (!mine) return _err(404, 'not_found');
      final m = mapBlobDownload;
      return (200, m == null ? Uint8List.fromList(b.$2) : m(b.$2));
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

// 시험이 정한 날 응답(Content-Type 과 본문 그대로).
class _RawResponse {
  const _RawResponse(this.contentType, this.body);
  final String contentType;
  final List<int> body;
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

  /// 기기 지우기 요청 수(S11a 모두 지우기 시험).
  int deleteCalls = 0;

  /// 다음 기기 지우기 요청들이 차례로 던질 오류. 비면 정상.
  final List<Object> deleteFailures = [];

  @override
  Future<void> deleteMe(DeviceAuth auth) async {
    deleteCalls++;
    if (deleteFailures.isNotEmpty) throw deleteFailures.removeAt(0);
    _known.remove(auth.deviceId);
  }

  /// 받은 알림 토큰 요청: ('put', kind, token) 또는 ('delete', '', '')(S10b).
  final List<(String, String, String)> pushCalls = [];

  /// 다음 알림 토큰 요청들이 차례로 던질 오류(비면 성공).
  final List<Object> pushFailures = [];

  /// 알림 토큰 요청이 끝나기 전에 기다릴 것(동시 실행 시험).
  Completer<void>? pushGate;

  /// [registrationCount] 가 돌려줄 값(기기 ID → 등록 수). 없으면 0.
  final Map<String, int> registrations = {};

  Future<void> _pushCall((String, String, String) call) async {
    pushCalls.add(call);
    final gate = pushGate;
    if (gate != null) await gate.future;
    if (pushFailures.isNotEmpty) throw pushFailures.removeAt(0);
  }

  /// 마지막 알림 토큰 요청을 보낸 기기 ID(재등록 흉내 시험용).
  String? lastPushDevice;

  @override
  Future<void> setPush(DeviceAuth auth, String kind, String token) {
    lastPushDevice = auth.deviceId;
    return _pushCall(('put', kind, token));
  }

  @override
  Future<void> clearPush(DeviceAuth auth) {
    lastPushDevice = auth.deviceId;
    return _pushCall(('delete', '', ''));
  }

  @override
  int registrationCount(String deviceId) => registrations[deviceId] ?? 0;

  @override
  Future<EnvelopePage> fetchPage(
    DeviceAuth auth, {
    int after = 0,
    int limit = maxFetchLimit,
  }) async => const EnvelopePage(envelopes: [], more: false);

  @override
  Future<int> ack(DeviceAuth auth, List<String> ids) async => 0;

  @override
  Future<int> createInvite(DeviceAuth auth, String id) async =>
      DateTime.utc(2026, 12, 22).millisecondsSinceEpoch;

  @override
  Future<void> claimInvite(String id) async {}

  @override
  Future<SentEnvelopeInfo> sendEnvelope({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> body,
  }) async => SentEnvelopeInfo(
    id: b64uEncode(randomBytes(16)),
    serverTs: DateTime.utc(2026, 12, 21).millisecondsSinceEpoch,
    expiresAt: DateTime.utc(2026, 12, 22).millisecondsSinceEpoch,
  );

  /// 올린 blob(S7, 화면 시험용): id → 바이트.
  final Map<String, Uint8List> blobs = {};

  /// 다음 blob 올리기들이 차례로 던질 오류(비면 성공).
  final List<Object> uploadFailures = [];

  /// blob 올리기가 끝나기 전에 기다릴 것(보내는 중 화면 시험).
  Completer<void>? uploadGate;

  @override
  Future<UploadedBlob> uploadBlob({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> blob,
  }) async {
    final gate = uploadGate;
    if (gate != null) await gate.future;
    if (uploadFailures.isNotEmpty) throw uploadFailures.removeAt(0);
    final id = b64uEncode(randomBytes(16));
    blobs[id] = Uint8List.fromList(blob);
    return UploadedBlob(
      id: id,
      expiresAt: DateTime.utc(2026, 12, 22).millisecondsSinceEpoch,
    );
  }

  @override
  Future<Uint8List> getBlob(
    DeviceAuth auth,
    String id, {
    required int maxBytes,
  }) async {
    final b = blobs[id];
    if (b == null) throw const ApiException(ApiErrorKind.notFound);
    return Uint8List.fromList(b);
  }

  @override
  Future<void> deleteBlob(DeviceAuth auth, String id) async {
    blobs.remove(id);
  }

  /// close() 를 부른 횟수.
  int closes = 0;

  @override
  void close() => closes++;
}
