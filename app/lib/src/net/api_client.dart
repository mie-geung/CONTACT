// 우체통 서버와 이야기하는 부분(PROTOCOL 3·4장).
//
// [ApiClient] 는 화면·저장 코드가 쓰는 약속(인터페이스)이고, [HttpApiClient] 가 실제 HTTP 로
// 보낸다. 테스트는 fake_api_client.dart 의 가짜를 쓴다.
//
// 지키는 것
// - 서명 요청은 보내는 바이트 그대로 서명한다(signer.dart). 본문은 바이트로 보내고
//   `Content-Type: application/json` 을 직접 넣는다.
// - 15초 안에 끝나지 않으면 끊는다. 리디렉트(3xx)는 따라가지 않고 오류로 본다(다른 주소로
//   서명 요청이 새어 나가지 않게). 응답 본문은 2MiB 까지만 읽는다(넘으면 끊고 오류).
// - 모든 응답(오류 포함)의 `X-Contact-Now` 로 서버 시각을 잰다(server_time.dart).
// - `clock_skew`: 본문의 `now` 로 시계 차이를 고쳐 **한 번만** 다시 보낸다(새 nonce·새 시각).
// - `unknown_device`(서버가 90일 미사용 등으로 기기를 지움): 같은 열쇠·같은 `delivery_hash` 로
//   등록을 한 번 하고 원래 요청을 한 번 다시 보낸다. 동시에 여러 요청이 받아도 재등록은 한 번.
//   배달 토큰은 새로 만들지 않는다(친구가 가진 토큰이 계속 통하게).
//   재등록이 실패하거나 재등록 직후에도 `unknown_device` 가 오면 1분부터 두 배씩(최대 1시간)
//   재등록을 쉬고 그동안은 `unknown_device` 오류를 그대로 돌려준다(서버의 등록 한도를 아낌).
// - 서버 시각으로 최고 시각을 고치는 일(sweep 포함)은 응답 본문을 다 읽은 **뒤**에 한다
//   (시간 한도 밖). 오래 걸려도 서버가 이미 처리한 요청이 시간 초과로 실패하지 않게.
// - 요청·응답 내용·헤더·ID 는 로그에 찍지 않는다. 오류는 종류만 담는다.
// - 사진 blob(S7): 올리기는 `application/octet-stream`, 받기는 응답을 기대 크기까지만 읽는다. 둘 다 시간 한도
//   [blobRequestTimeout](2분). 그 밖 규칙(시각·clock_skew·재등록)은 다른 요청과 같다.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../crypto/b64u.dart';
import '../crypto/bytes.dart';
import '../crypto/delivery_token.dart';
import '../crypto/identity.dart';
import '../platform/push.dart' show isValidPushToken, pushKinds;
import 'server_time.dart';
import 'signer.dart';

/// 서버 오류·통신 오류의 종류.
enum ApiErrorKind {
  badRequest,
  badSignature,
  clockSkew,
  replay,
  unknownDevice,
  rateLimited,
  mailboxFull,
  serverFull,
  notFound,
  unknownRecipient,
  internal,

  /// 초대가 없음·만료·이미 쓰임(claim 404, S5).
  inviteUnavailable,

  /// 초대 ID 충돌(다른 기기의 ID, 409, S5).
  conflict,

  /// 살아 있는 초대가 너무 많음(429, S5).
  tooManyInvites,

  /// 연결 실패·시간 초과 등.
  network,

  /// 응답 모양이 약속과 다름(JSON 오류, 너무 큼, 리디렉트 등).
  badResponse,

  /// 위에 없는 서버 오류 코드(이 단계에서 쓰지 않는 경로의 코드 등).
  other,

  /// 서버가 `application/octet-stream` 으로 준 성공 응답 본문이 기대 크기(사진 받기의 `size`)보다 큼(S7 고침).
  /// 다시 받아도 같은 바이트이므로 받는 쪽은 영구 실패로 본다. 종속 포털·프록시의 HTML 같은 다른 응답은
  /// [badResponse](일시 실패).
  tooLarge,
}

const Map<String, ApiErrorKind> _codes = {
  'bad_request': ApiErrorKind.badRequest,
  'bad_signature': ApiErrorKind.badSignature,
  'clock_skew': ApiErrorKind.clockSkew,
  'replay': ApiErrorKind.replay,
  'unknown_device': ApiErrorKind.unknownDevice,
  'rate_limited': ApiErrorKind.rateLimited,
  'mailbox_full': ApiErrorKind.mailboxFull,
  'server_full': ApiErrorKind.serverFull,
  'not_found': ApiErrorKind.notFound,
  'unknown_recipient': ApiErrorKind.unknownRecipient,
  'internal': ApiErrorKind.internal,
  'invite_unavailable': ApiErrorKind.inviteUnavailable,
  'conflict': ApiErrorKind.conflict,
  'too_many_invites': ApiErrorKind.tooManyInvites,
};

/// 서버 요청 실패. 내용·ID 는 담지 않는다.
class ApiException implements Exception {
  const ApiException(this.kind, {this.status, this.serverNow, this.retryAfter});

  final ApiErrorKind kind;

  /// HTTP 상태(받았을 때만).
  final int? status;

  /// `clock_skew` 본문의 서버 시각.
  final int? serverNow;

  /// `rate_limited` 의 `Retry-After`.
  final Duration? retryAfter;

  @override
  String toString() => 'ApiException(${kind.name})';
}

/// 서명에 필요한 내 기기 정보: 신분 열쇠와 `delivery_hash`(재등록용).
///
/// 배달 토큰 자체는 담지 않는다(해시만 있으면 등록할 수 있음).
class DeviceAuth {
  DeviceAuth({required this.keys, required List<int> deliveryHash})
    : deliveryHash = Uint8List.fromList(deliveryHash).asUnmodifiableView() {
    if (deliveryHash.length != 32) {
      throw ArgumentError('delivery_hash 길이');
    }
  }

  /// 토큰에서 해시를 계산해 만든다.
  static Future<DeviceAuth> fromToken(
    IdentityKeys keys,
    SecretBytes token,
  ) async => DeviceAuth(keys: keys, deliveryHash: await deliveryHashOf(token));

  final IdentityKeys keys;
  final Uint8List deliveryHash;

  /// device_id(b64u 22글자).
  String get deviceId => b64uEncode(keys.deviceId);

  @override
  String toString() => 'DeviceAuth(…)';
}

/// 등록 결과.
class RegisterResult {
  const RegisterResult({required this.deviceId, required this.created});

  final String deviceId;

  /// 새로 만들어짐(201). 이미 있었으면(200) false.
  final bool created;
}

/// 가져온 봉투 하나(풀지 않은 상태, S6 가 처리).
class FetchedEnvelope {
  const FetchedEnvelope({
    required this.seq,
    required this.id,
    required this.serverTs,
    required this.expiresAt,
    required this.body,
  });

  final int seq;
  final String id;
  final int serverTs;
  final int expiresAt;
  final Uint8List body;

  @override
  String toString() => 'FetchedEnvelope(…)';
}

/// 봉투 보내기 결과(`POST /v1/envelopes` 201).
class SentEnvelopeInfo {
  const SentEnvelopeInfo({
    required this.id,
    required this.serverTs,
    required this.expiresAt,
  });

  final String id;
  final int serverTs;
  final int expiresAt;
}

/// 사진 올리기 결과(`POST /v1/blobs` 201).
class UploadedBlob {
  const UploadedBlob({required this.id, required this.expiresAt});

  /// blob ID(b64u 16바이트).
  final String id;

  /// 서버 만료(서버 시계 ms).
  final int expiresAt;

  @override
  String toString() => 'UploadedBlob(…)';
}

/// 사진 요청(올리기·받기) 하나의 시간 한도(S7, 제안 — 서버는 5분까지 기다림). 글 요청보다 길다.
const Duration blobRequestTimeout = Duration(minutes: 2);

/// 가져오기 한 페이지.
class EnvelopePage {
  const EnvelopePage({required this.envelopes, required this.more});

  final List<FetchedEnvelope> envelopes;
  final bool more;
}

/// 서버 API.
abstract interface class ApiClient {
  /// `POST /v1/devices`. 같은 열쇠로 다시 하면 200(멱등).
  Future<RegisterResult> register(DeviceAuth auth);

  /// `DELETE /v1/devices/me`(e2e 정리·재등록 시험용).
  Future<void> deleteMe(DeviceAuth auth);

  /// `GET /v1/envelopes?after=&limit=` 한 페이지.
  Future<EnvelopePage> fetchPage(
    DeviceAuth auth, {
    int after = 0,
    int limit = maxFetchLimit,
  });

  /// `POST /v1/envelopes/ack`. 지운 개수.
  Future<int> ack(DeviceAuth auth, List<String> ids);

  /// `POST /v1/invites {"id"}`(서명, S5). 서버가 정한 만료 시각(`expires_at`, 서버 시계 ms).
  /// 다른 기기의 ID 면 [ApiErrorKind.conflict], 살아 있는 초대가 20개 넘으면
  /// [ApiErrorKind.tooManyInvites].
  Future<int> createInvite(DeviceAuth auth, String id);

  /// `POST /v1/invites/claim {"id"}`(인증 없음, S5). 없음·만료·이미 쓰임은
  /// [ApiErrorKind.inviteUnavailable].
  Future<void> claimInvite(String id);

  /// `POST /v1/envelopes`(배달 토큰 헤더, S5). [token] 은 받는 사람의 배달 토큰 32바이트.
  Future<SentEnvelopeInfo> sendEnvelope({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> body,
  });

  /// `POST /v1/blobs?to=&ttl=`(배달 토큰, S7). [blob] 은 봉한 사진 1~10MiB. 서버가 정한 blob ID 와 만료
  /// (서버 시계 ms). 받는 사람이 없거나 토큰이 틀리면 [ApiErrorKind.unknownRecipient].
  Future<UploadedBlob> uploadBlob({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> blob,
  });

  /// `GET /v1/blobs/{id}`(서명, S7). 응답이 [maxBytes] 를 넘으면 끊고 [ApiErrorKind.badResponse].
  /// 없음·만료·내 것이 아님은 [ApiErrorKind.notFound].
  Future<Uint8List> getBlob(
    DeviceAuth auth,
    String id, {
    required int maxBytes,
  });

  /// `DELETE /v1/blobs/{id}`(서명, S7). 없어도 성공(204).
  Future<void> deleteBlob(DeviceAuth auth, String id);

  /// `PUT /v1/devices/me/push {"kind","token"}`(서명, S10b). 204. [kind] 는 `apns`·`apns_sandbox`·`fcm`,
  /// [token] 은 1~4,096바이트 출력 가능 ASCII(아니면 [ArgumentError], 보내지 않음).
  /// `unknown_device` 면 재등록 뒤 한 번 다시 보낸다(다른 서명 요청과 같음).
  Future<void> setPush(DeviceAuth auth, String kind, String token);

  /// `DELETE /v1/devices/me/push`(서명, S10b). 204.
  Future<void> clearPush(DeviceAuth auth);

  /// 이 프로세스(앱이 켜진 동안)에서 [deviceId] 의 등록(`POST /v1/devices`)이 성공한 횟수(S10b).
  /// 커졌으면 서버가 기기를 잊었다가 다시 등록된 것이라 알림 토큰을 다시 넣어야 한다.
  int registrationCount(String deviceId);

  /// 연결을 닫는다(앱이 끝날 때·모두 지우기). **진행 중인 요청도 바로 끊고**, 그 뒤의 요청은 보내지 않고
  /// [ApiErrorKind.network] 로 실패한다. 닫힌 클라이언트는 `unknown_device` 를 받아도 **재등록하지 않는다**
  /// (S11a 넓은 검정 1·2번 — 지운 기기가 서버에 되살아나지 않게).
  void close();
}

/// 재등록 쉬기: 처음 1분, 실패할 때마다 두 배, 최대 1시간.
const Duration reregisterBackoffMin = Duration(minutes: 1);
const Duration reregisterBackoffMax = Duration(hours: 1);

/// 사진 blob 최대 크기(10MiB, PROTOCOL 3.2).
const int maxBlobBytes = 10 * 1024 * 1024;

/// 가져오기 한 번의 최대 개수.
const int maxFetchLimit = 100;

/// ack 한 번의 최대 개수.
const int maxAckIds = 100;

/// 한 번의 가져오기에서 넘길 수 있는 가장 많은 페이지(받는 사람별 대기 2,000개면 충분).
const int maxFetchPages = 2000;

/// 한 번의 가져오기(PROTOCOL 3.2): `after=0` 부터 `more` 가 false 가 될 때까지 페이지를 넘기며
/// [onPage] 를 부른다. 다음 페이지는 개수가 아니라 `more` 로 판단한다(1MiB 상한 때문에 `limit`
/// 보다 적게 와도 `more` 가 true 일 수 있음). `after` 는 이 안에서만 쓰고 저장하지 않는다.
/// `more` 가 true 인데 `seq` 가 늘지 않으면 멈추고 [ApiErrorKind.badResponse](무한 반복 막기).
/// 가져온 봉투 수를 돌려준다.
Future<int> fetchAllEnvelopes(
  ApiClient api,
  DeviceAuth auth,
  Future<void> Function(List<FetchedEnvelope> page) onPage,
) async {
  var after = 0;
  var total = 0;
  for (var pages = 0; pages < maxFetchPages; pages++) {
    final page = await api.fetchPage(auth, after: after);
    var last = after;
    for (final e in page.envelopes) {
      if (e.seq <= last) {
        throw const ApiException(ApiErrorKind.badResponse);
      }
      last = e.seq;
    }
    total += page.envelopes.length;
    await onPage(page.envelopes);
    if (!page.more) return total;
    if (last <= after) throw const ApiException(ApiErrorKind.badResponse);
    after = last;
  }
  throw const ApiException(ApiErrorKind.badResponse);
}

/// 지나간 시간을 재는 함수(마이크로초, 늘기만 함). 테스트는 가짜를 넣는다.
typedef Ticker = int Function();

final Stopwatch _stopwatch = Stopwatch()..start();
int _systemTicker() => _stopwatch.elapsedMicroseconds;

// 응답 하나.
class _Resp {
  _Resp(this.status, this.headers, this.body);
  final int status;
  final Map<String, String> headers;
  final Uint8List body;
}

/// 실제 HTTP 로 보내는 [ApiClient].
class HttpApiClient implements ApiClient {
  HttpApiClient({
    required String origin,
    required ServerTime time,
    http.Client? client,
    Ticker? ticker,
    this.timeout = const Duration(seconds: 15),
    this.maxResponseBytes = 2 * 1024 * 1024,
  }) : _origin = origin,
       _time = time,
       _client = client ?? http.Client(),
       _ticker = ticker ?? _systemTicker;

  final String _origin;
  final ServerTime _time;
  final http.Client _client;
  final Ticker _ticker;

  /// 요청 하나(머리 받기 + 본문 읽기)의 시간 한도.
  final Duration timeout;

  /// 응답 본문 최대 크기(가져오기 1MiB 상한 + 여유).
  final int maxResponseBytes;

  // 재등록: 기기마다 진행 중인 것과, 지금까지 성공한 등록 수(세대).
  final Map<String, Future<void>> _reregistering = {};
  final Map<String, int> _registrations = {};

  // 재등록 쉬기: 기기마다 다음 재등록을 해도 되는 시각(ticker 마이크로초)과 지금 쉬는 길이.
  final Map<String, int> _reregisterNotBefore = {};
  final Map<String, Duration> _reregisterBackoff = {};

  // 닫혔는지와, 지금 진행 중인 요청들의 "끊기" 신호(닫을 때 모두 당긴다).
  bool _closed = false;
  final Set<Completer<void>> _inflight = {};

  /// 서버 시각 정보.
  ServerTime get time => _time;

  /// 닫혔는지(시험용).
  bool get closed => _closed;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final a in List.of(_inflight)) {
      if (!a.isCompleted) a.complete();
    }
    _inflight.clear();
    _client.close();
  }

  @override
  Future<RegisterResult> register(DeviceAuth auth) async {
    final body = _json({
      'sign_pub': b64uEncode(auth.keys.public.signPub),
      'delivery_hash': b64uEncode(auth.deliveryHash),
    });
    final r = await _signed(auth, 'POST', '/v1/devices', body, register: true);
    if (r.status != 200 && r.status != 201) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final m = _decodeObject(r.body);
    final id = m['device_id'];
    if (id is! String || id != auth.deviceId) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    _registrations[auth.deviceId] = (_registrations[auth.deviceId] ?? 0) + 1;
    return RegisterResult(deviceId: id, created: r.status == 201);
  }

  @override
  Future<void> deleteMe(DeviceAuth auth) async {
    // 지우려는 요청에는 재등록하지 않는다(이미 없으면 목적을 이룬 것과 같음 → 그대로 오류로 알림).
    final r = await _signed(
      auth,
      'DELETE',
      '/v1/devices/me',
      Uint8List(0),
      reregister: false,
    );
    if (r.status != 204) throw const ApiException(ApiErrorKind.badResponse);
  }

  @override
  Future<void> setPush(DeviceAuth auth, String kind, String token) async {
    if (!pushKinds.contains(kind) || !isValidPushToken(token)) {
      throw ArgumentError('알림 토큰 모양');
    }
    final r = await _signed(
      auth,
      'PUT',
      '/v1/devices/me/push',
      _json({'kind': kind, 'token': token}),
    );
    if (r.status != 204) throw const ApiException(ApiErrorKind.badResponse);
  }

  @override
  Future<void> clearPush(DeviceAuth auth) async {
    final r = await _signed(
      auth,
      'DELETE',
      '/v1/devices/me/push',
      Uint8List(0),
    );
    if (r.status != 204) throw const ApiException(ApiErrorKind.badResponse);
  }

  @override
  int registrationCount(String deviceId) => _registrations[deviceId] ?? 0;

  @override
  Future<EnvelopePage> fetchPage(
    DeviceAuth auth, {
    int after = 0,
    int limit = maxFetchLimit,
  }) async {
    if (after < 0 || limit < 1 || limit > maxFetchLimit) {
      throw ArgumentError('after/limit 범위');
    }
    // 값은 10진수뿐이라 퍼센트 인코딩이 필요 없다 → 서명한 문자열 그대로 보낸다.
    final r = await _signed(
      auth,
      'GET',
      '/v1/envelopes?after=$after&limit=$limit',
      Uint8List(0),
    );
    if (r.status != 200) throw const ApiException(ApiErrorKind.badResponse);
    return parseEnvelopePage(r.body);
  }

  @override
  Future<int> ack(DeviceAuth auth, List<String> ids) async {
    if (ids.isEmpty || ids.length > maxAckIds) {
      throw ArgumentError('ids 개수');
    }
    for (final id in ids) {
      if (!isB64u(id, 16)) throw ArgumentError('id 모양');
    }
    final r = await _signed(
      auth,
      'POST',
      '/v1/envelopes/ack',
      _json({'ids': ids}),
    );
    if (r.status != 200) throw const ApiException(ApiErrorKind.badResponse);
    final n = _decodeObject(r.body)['deleted'];
    if (n is! int || n < 0) throw const ApiException(ApiErrorKind.badResponse);
    return n;
  }

  @override
  Future<int> createInvite(DeviceAuth auth, String id) async {
    if (!isB64u(id, 16)) throw ArgumentError('id 모양');
    final r = await _signed(auth, 'POST', '/v1/invites', _json({'id': id}));
    if (r.status != 200 && r.status != 201) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final v = _decodeObject(r.body)['expires_at'];
    if (v is! int || !isPlausibleServerNow(v)) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    return v;
  }

  @override
  Future<void> claimInvite(String id) async {
    if (!isB64u(id, 16)) throw ArgumentError('id 모양');
    final r = await _plain(
      'POST',
      '/v1/invites/claim',
      _json({'id': id}),
      const {},
    );
    if (r.status != 200) throw _errorOf(r);
  }

  @override
  Future<SentEnvelopeInfo> sendEnvelope({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> body,
  }) async {
    if (token.length != 32 || !isB64u(to, 16) || body.isEmpty) {
      throw ArgumentError('봉투 모양');
    }
    final r = await _plain(
      'POST',
      '/v1/envelopes',
      _json({'to': to, 'ttl': ttl, 'body': b64uEncode(body)}),
      {'X-Contact-Delivery': b64uEncode(token)},
    );
    if (r.status != 201) throw _errorOf(r);
    final m = _decodeObject(r.body);
    final id = m['id'];
    final ts = m['server_ts'];
    final exp = m['expires_at'];
    if (id is! String || !isB64u(id, 16) || ts is! int || exp is! int) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    return SentEnvelopeInfo(id: id, serverTs: ts, expiresAt: exp);
  }

  @override
  Future<UploadedBlob> uploadBlob({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> blob,
  }) async {
    if (token.length != 32 ||
        !isB64u(to, 16) ||
        blob.isEmpty ||
        blob.length > maxBlobBytes) {
      throw ArgumentError('blob 모양');
    }
    // 값은 b64u·10진수뿐이라 퍼센트 인코딩이 필요 없다.
    final r = await _send(
      'POST',
      '/v1/blobs?to=$to&ttl=$ttl',
      Uint8List.fromList(blob),
      {'X-Contact-Delivery': b64uEncode(token)},
      contentType: 'application/octet-stream',
      timeoutOverride: blobRequestTimeout,
    );
    if (r.status != 201) throw _errorOf(r);
    final m = _decodeObject(r.body);
    final id = m['id'];
    final exp = m['expires_at'];
    if (id is! String || !isB64u(id, 16) || exp is! int) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    return UploadedBlob(id: id, expiresAt: exp);
  }

  @override
  Future<Uint8List> getBlob(
    DeviceAuth auth,
    String id, {
    required int maxBytes,
  }) async {
    if (!isB64u(id, 16) || maxBytes < 1 || maxBytes > maxBlobBytes) {
      throw ArgumentError('blob 요청 모양');
    }
    final r = await _signed(
      auth,
      'GET',
      '/v1/blobs/$id',
      Uint8List(0),
      maxBytes: maxBytes,
      timeoutOverride: blobRequestTimeout,
    );
    // 서버의 blob 응답은 늘 200 + `application/octet-stream`. 그 밖의 성공 응답(종속 포털의 HTML 등)은 일시 실패.
    if (r.status != 200 || !isOctetStream(r.headers)) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    return r.body;
  }

  @override
  Future<void> deleteBlob(DeviceAuth auth, String id) async {
    if (!isB64u(id, 16)) throw ArgumentError('blob ID 모양');
    final r = await _signed(auth, 'DELETE', '/v1/blobs/$id', Uint8List(0));
    if (r.status != 204) throw const ApiException(ApiErrorKind.badResponse);
  }

  // ------------------------------------------------------------ 보내기

  Uint8List _json(Object value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));

  /// 서명 요청을 보내고, 규칙대로 한 번씩 다시 보낸다. 2xx 가 아니면 [ApiException].
  Future<_Resp> _signed(
    DeviceAuth auth,
    String method,
    String requestUri,
    Uint8List body, {
    bool register = false,
    bool reregister = true,
    int? maxBytes,
    Duration? timeoutOverride,
  }) async {
    var skewRetried = false;
    var reregistered = false;
    while (true) {
      final generation = _registrations[auth.deviceId] ?? 0;
      final r = await _once(
        auth,
        method,
        requestUri,
        body,
        maxBytes: maxBytes,
        timeoutOverride: timeoutOverride,
      );
      if (r.status >= 200 && r.status < 300) {
        if (reregistered) _clearReregisterBackoff(auth.deviceId);
        return r;
      }
      final err = _errorOf(r);
      if (err.kind == ApiErrorKind.clockSkew &&
          !skewRetried &&
          err.serverNow != null) {
        skewRetried = true;
        _time.adoptSkewNow(err.serverNow!);
        continue;
      }
      if (err.kind == ApiErrorKind.unknownDevice && !register && reregister) {
        // 닫힌 클라이언트(모두 지우는 중·앱 끝)는 다시 등록하지 않는다.
        if (_closed) throw err;
        if (reregistered) {
          // 재등록했는데도 모르는 기기라고 함 → 한동안 쉰다.
          _noteReregisterFailure(auth.deviceId);
          throw err;
        }
        if (_reregisterPaused(auth.deviceId)) throw err;
        reregistered = true;
        try {
          await _reregister(auth, generation);
        } catch (_) {
          _noteReregisterFailure(auth.deviceId);
          rethrow;
        }
        continue;
      }
      if (reregistered) _clearReregisterBackoff(auth.deviceId);
      throw err;
    }
  }

  bool _reregisterPaused(String key) {
    final until = _reregisterNotBefore[key];
    return until != null && _ticker() < until;
  }

  // 실패를 적는다. 이미 쉬는 중이면(동시에 여러 요청이 같은 실패를 봄) 한 번만 늘린다.
  void _noteReregisterFailure(String key) {
    if (_reregisterPaused(key)) return;
    final prev = _reregisterBackoff[key];
    var next = prev == null ? reregisterBackoffMin : prev * 2;
    if (next > reregisterBackoffMax) next = reregisterBackoffMax;
    _reregisterBackoff[key] = next;
    _reregisterNotBefore[key] = _ticker() + next.inMicroseconds;
  }

  void _clearReregisterBackoff(String key) {
    _reregisterBackoff.remove(key);
    _reregisterNotBefore.remove(key);
  }

  /// 재등록을 한 번만: 진행 중이면 함께 기다리고, 내 요청을 보낸 뒤 이미 누가 다시 등록했으면
  /// 건너뛴다.
  Future<void> _reregister(DeviceAuth auth, int generation) {
    final key = auth.deviceId;
    final running = _reregistering[key];
    if (running != null) return running;
    if ((_registrations[key] ?? 0) != generation) return Future.value();
    final f = register(auth).then<void>((_) {}).whenComplete(() {
      _reregistering.remove(key);
    });
    _reregistering[key] = f;
    return f;
  }

  /// 한 번 보낸다(다시 보내기 없음). 상태 코드와 상관없이 응답을 돌려준다.
  Future<_Resp> _once(
    DeviceAuth auth,
    String method,
    String requestUri,
    Uint8List body, {
    int? maxBytes,
    Duration? timeoutOverride,
  }) async {
    final headers = await RequestSigner(auth.keys).sign(
      method: method,
      requestUri: requestUri,
      tsMs: _time.serverNowMs(),
      body: body,
    );
    return _send(
      method,
      requestUri,
      body,
      headers,
      maxBytes: maxBytes,
      timeoutOverride: timeoutOverride,
    );
  }

  /// 서명 없는 요청(초대 claim·봉투 보내기)을 한 번 보낸다. `clock_skew`·재등록이 없는 경로다.
  /// 2xx 가 아니어도 응답을 돌려준다(부르는 쪽이 [_errorOf] 로 바꿈).
  Future<_Resp> _plain(
    String method,
    String requestUri,
    Uint8List body,
    Map<String, String> headers,
  ) => _send(method, requestUri, body, headers);

  // [contentType] 은 본문이 있을 때 넣는 값(사진 올리기는 octet-stream). [maxBytes] 는 응답 본문 한도(없으면
  // [maxResponseBytes] — 사진 받기는 기대 크기), [timeoutOverride] 는 시간 한도(없으면 [timeout]).
  Future<_Resp> _send(
    String method,
    String requestUri,
    Uint8List body,
    Map<String, String> headers, {
    String contentType = 'application/json',
    int? maxBytes,
    Duration? timeoutOverride,
  }) async {
    // 닫힌 뒤에는 보내지 않는다(모두 지우기 뒤의 늦은 가져오기·알림 등록 등).
    if (_closed) throw const ApiException(ApiErrorKind.network);
    final timeout = timeoutOverride ?? this.timeout;
    final abort = Completer<void>();
    _inflight.add(abort);
    final req = http.AbortableRequest(
      method,
      Uri.parse('$_origin$requestUri'),
      abortTrigger: abort.future,
    );
    req.followRedirects = false;
    req.maxRedirects = 0;
    req.headers.addAll(headers);
    if (body.isNotEmpty) {
      req.headers['Content-Type'] = contentType;
      req.bodyBytes = body;
    }
    final timer = Timer(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final started = _ticker();
      final streamed = await _client.send(req).timeout(timeout);
      final rttMs = (_ticker() - started) ~/ 1000;
      // 시각은 머리를 받은 때 재고, 최고 시각 고치기는 본문을 다 읽은 뒤에 한다.
      final now = parseServerNow(streamed.headers['x-contact-now']);
      // 기대 크기 한도는 성공 응답의 본문에만(오류 응답의 JSON 은 기본 한도).
      // 기대 크기 한도는 서버의 바이트 응답(`application/octet-stream`)에만 — 종속 포털·프록시가 끼워 넣은 다른
      // 응답(HTML 등)은 기본 한도로 읽고 부르는 쪽이 모양을 보고 일시 실패로 다룬다(S7 고침).
      final ok = streamed.statusCode >= 200 && streamed.statusCode < 300;
      final sized = ok && maxBytes != null && isOctetStream(streamed.headers);
      final limit = sized ? maxBytes : maxResponseBytes;
      final tooBig = ApiException(
        sized ? ApiErrorKind.tooLarge : ApiErrorKind.badResponse,
        status: sized ? streamed.statusCode : null,
      );
      final declared = streamed.contentLength;
      if (declared != null && declared > limit) throw tooBig;
      final Uint8List bytes;
      try {
        bytes = await _readCapped(streamed.stream, limit).timeout(timeout);
      } on ApiException catch (e) {
        if (e.kind == ApiErrorKind.badResponse) throw tooBig;
        rethrow;
      }
      timer.cancel();
      // 응답이 오는 사이에 닫혔다: 결과를 쓰지 않는다(재등록·저장으로 이어지지 않게).
      if (_closed) throw const ApiException(ApiErrorKind.network);
      if (now != null) {
        try {
          await _time.observe(serverNow: now, rttMs: rttMs);
        } catch (_) {
          // observe 는 예외를 내지 않지만, 나더라도 요청은 실패시키지 않는다.
        }
      }
      return _Resp(streamed.statusCode, streamed.headers, bytes);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.network);
    } on http.ClientException {
      throw const ApiException(ApiErrorKind.network);
    } on IOException {
      throw const ApiException(ApiErrorKind.network);
    } finally {
      timer.cancel();
      _inflight.remove(abort);
      if (!abort.isCompleted) abort.complete();
    }
  }

  // 본문을 [limit] 바이트까지만 읽는다. 넘으면 끊고 오류.
  Future<Uint8List> _readCapped(Stream<List<int>> stream, int limit) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (out.length + chunk.length > limit) {
        // await for 를 빠져나가면 구독이 취소되어 연결이 끊긴다.
        throw const ApiException(ApiErrorKind.badResponse);
      }
      out.add(chunk);
    }
    return out.takeBytes();
  }

  ApiException _errorOf(_Resp r) {
    if (r.status >= 300 && r.status < 400) {
      return ApiException(ApiErrorKind.badResponse, status: r.status);
    }
    Map<String, dynamic>? m;
    try {
      m = _decodeObject(r.body);
    } on ApiException {
      m = null;
    }
    final code = m?['error'];
    var kind = code is String ? _codes[code] : null;
    if (kind == null) {
      if (code is String) {
        kind = ApiErrorKind.other;
      } else if (r.status == 429) {
        kind = ApiErrorKind.rateLimited;
      } else if (r.status >= 500) {
        kind = ApiErrorKind.internal;
      } else {
        kind = ApiErrorKind.badResponse;
      }
    }
    int? now;
    if (kind == ApiErrorKind.clockSkew) {
      final v = m?['now'];
      if (v is int && isPlausibleServerNow(v)) now = v;
    }
    Duration? retryAfter;
    if (kind == ApiErrorKind.rateLimited) {
      final v = r.headers['retry-after'];
      if (v != null && RegExp(r'^[1-9][0-9]{0,5}$').hasMatch(v)) {
        retryAfter = Duration(seconds: int.parse(v));
      }
    }
    return ApiException(
      kind,
      status: r.status,
      serverNow: now,
      retryAfter: retryAfter,
    );
  }
}

/// 응답 머리의 Content-Type 이 `application/octet-stream`(매개변수 없음, 대소문자 무시)인지.
bool isOctetStream(Map<String, String> headers) {
  final v = headers['content-type'];
  return v != null && v.trim().toLowerCase() == 'application/octet-stream';
}

Map<String, dynamic> _decodeObject(List<int> body) {
  try {
    final v = jsonDecode(utf8.decode(body));
    if (v is Map<String, dynamic>) return v;
  } on FormatException {
    // 아래에서 오류.
  }
  throw const ApiException(ApiErrorKind.badResponse);
}

/// 가져오기 응답 본문을 읽는다. 모양이 틀리면 [ApiErrorKind.badResponse].
EnvelopePage parseEnvelopePage(List<int> body) {
  final m = _decodeObject(body);
  final list = m['envelopes'];
  final more = m['more'];
  if (list is! List || more is! bool || list.length > maxFetchLimit) {
    throw const ApiException(ApiErrorKind.badResponse);
  }
  final out = <FetchedEnvelope>[];
  for (final e in list) {
    if (e is! Map<String, dynamic>) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final seq = e['seq'];
    final id = e['id'];
    final serverTs = e['server_ts'];
    final expiresAt = e['expires_at'];
    final b = e['body'];
    if (seq is! int ||
        seq < 1 ||
        id is! String ||
        !isB64u(id, 16) ||
        serverTs is! int ||
        expiresAt is! int ||
        b is! String) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final Uint8List bytes;
    try {
      bytes = b64uDecode(b);
    } catch (_) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    if (bytes.isEmpty || bytes.length > 65536) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    out.add(
      FetchedEnvelope(
        seq: seq,
        id: id,
        serverTs: serverTs,
        expiresAt: expiresAt,
        body: bytes,
      ),
    );
  }
  return EnvelopePage(envelopes: out, more: more);
}
