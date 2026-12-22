// 세션: 보내기·받기를 한 번에 하는 고수준 API (PROTOCOL 6.2, 7장, 11장).
//
// 세션 = 세션 AD + ratchet 상태 + (시작자면 아직 prekey(type 0x02)로 보낼지).
// 모든 함수는 순수하다: 입력 세션을 바꾸지 않고 새 세션을 돌려준다. 저장(S3)과 네트워크(S4)는
// 여기서 하지 않는다. 시각은 인자(ms)로만 받는다.
//
// 보내기(11장 1): payload → 패딩(inner 전체 길이가 256 배수, 512 이상) → ratchet 암호화 → inner → 봉인.
//   부르는 쪽은 돌려받은 새 세션과 봉투 바이트를 **한 트랜잭션으로 저장한 뒤에만** 보낸다
//   (mk 를 두 번 쓰지 않게, 6.3).
// 받기(7장): 봉인 풀기 → inner 해석 → type 0x02 면 [receivePrekey], 0x01 이면 [sessionReceive].

import 'dart:typed_data';

import 'bytes.dart';
import 'card.dart';
import 'crypto_failure.dart';
import 'envelope.dart';
import 'identity.dart';
import 'padding.dart';
import 'payload.dart';
import 'primitives.dart';
import 'ratchet.dart';
import 'seal.dart';
import 'x3dh.dart';

/// 세션 직렬화 판 번호.
const int sessionStateVersion = 0x01;

/// 한 상대와의 세션(값 객체).
final class Session {
  Session._({
    required List<int> ad,
    required this.ratchet,
    required this.isInitiator,
    required List<int> initiatorDeviceId,
    required this.pendingPrekey,
  }) : ad = Uint8List.fromList(ad).asUnmodifiableView(),
       initiatorDeviceId = Uint8List.fromList(
         initiatorDeviceId,
       ).asUnmodifiableView() {
    if (this.ad.length != sessionAdLength ||
        !bytesEqual(this.ad.sublist(0, 10), sessionAdPrefix) ||
        this.initiatorDeviceId.length != deviceIdLength ||
        (pendingPrekey != null && !isInitiator)) {
      throw const CryptoFailure('bad_state');
    }
    final p = pendingPrekey;
    // 기다리는 시작 정보의 보낸 이 열쇠는 AD 안의 시작자(= 나) 열쇠와 같아야 한다.
    if (p != null &&
        (!bytesEqual(p.senderSignPub, this.ad.sublist(10, 42)) ||
            !bytesEqual(p.senderDhPub, this.ad.sublist(42, 74)))) {
      throw const CryptoFailure('bad_state');
    }
  }

  /// 세션 AD(138바이트, 6.2).
  final Uint8List ad;

  /// ratchet 상태.
  final RatchetState ratchet;

  /// 내가 시작자(I)인지.
  final bool isInitiator;

  /// 시작자의 device_id(동시 연결 고르기에 씀, 7장).
  final Uint8List initiatorDeviceId;

  /// 시작자가 상대에게서 아직 아무것도 받지 못했으면 type 0x02 시작 정보(7장). 받은 뒤 null.
  final PrekeyPart? pendingPrekey;

  /// 답을 기다리는 시작자인지(아직 type 0x02 로 보냄).
  bool get awaitingReply => pendingPrekey != null;

  /// 이 세션으로 보낼 수 있는지.
  bool get canSend => ratchet.canSend;

  /// 시작자 신분 공개 열쇠(AD 안).
  Uint8List get initiatorSignPub => Uint8List.fromList(ad.sublist(10, 42));
  Uint8List get initiatorDhPub => Uint8List.fromList(ad.sublist(42, 74));

  /// 응답자 신분 공개 열쇠(AD 안).
  Uint8List get responderSignPub => Uint8List.fromList(ad.sublist(74, 106));
  Uint8List get responderDhPub => Uint8List.fromList(ad.sublist(106, 138));

  /// 상대 신분 공개 열쇠.
  Uint8List get peerSignPub =>
      isInitiator ? responderSignPub : initiatorSignPub;
  Uint8List get peerDhPub => isInitiator ? responderDhPub : initiatorDhPub;

  Session _with({RatchetState? ratchet, bool clearPrekey = false}) => Session._(
    ad: ad,
    ratchet: ratchet ?? this.ratchet,
    isInitiator: isInitiator,
    initiatorDeviceId: initiatorDeviceId,
    pendingPrekey: clearPrekey ? null : pendingPrekey,
  );

  // ver 1 | flags 1 (bit0 시작자, bit1 prekey 있음) | ad 138 | 시작자 ID 16 | [prekey 176]
  // | ratchet 길이 u32 | ratchet 바이트

  /// 저장용 바이트(비밀 값 포함 — S3 가 `db_key` 로 암호화해 저장).
  Uint8List toBytes() {
    final r = ratchet.toBytes();
    return concatBytes([
      [
        sessionStateVersion,
        (isInitiator ? 1 : 0) | (pendingPrekey != null ? 2 : 0),
      ],
      ad,
      initiatorDeviceId,
      if (pendingPrekey != null) pendingPrekey!.encode(),
      u32be(r.length),
      r,
    ]);
  }

  /// [toBytes] 결과를 되살린다. 틀리면 [CryptoFailure]('bad_state').
  static Session fromBytes(List<int> bytes) {
    try {
      final r = ByteReader(Uint8List.fromList(bytes));
      if (r.u8() != sessionStateVersion) throw const CryptoFailure('bad_state');
      final flags = r.u8();
      if (flags & ~3 != 0) throw const CryptoFailure('bad_state');
      final ad = r.take(sessionAdLength);
      final initiatorId = r.take(deviceIdLength);
      final prekey = flags & 2 != 0
          ? PrekeyPart.parse(r.take(prekeyPartLength))
          : null;
      final len = r.u32();
      final ratchet = RatchetState.fromBytes(r.take(len));
      r.expectEnd();
      return Session._(
        ad: ad,
        ratchet: ratchet,
        isInitiator: flags & 1 != 0,
        initiatorDeviceId: initiatorId,
        pendingPrekey: prekey,
      );
    } on CryptoFailure {
      throw const CryptoFailure('bad_state');
    }
  }

  @override
  String toString() => 'Session(initiator: $isInitiator, …)';
}

/// 저장해 둔 세션을 되살리고 서로 맞는지까지 확인한다(S3 가 DB 에서 읽을 때 쓴다):
/// [Session.fromBytes] 의 검사 + 시작자 device_id = SHA-256(AD 안 시작자 sign_pub)[0:16]
/// + ratchet DHs 공개 열쇠가 비밀 열쇠와 맞는지([checkRatchetKeys]).
/// 틀리면 [CryptoFailure]('bad_state').
Future<Session> restoreSession(List<int> bytes) async {
  final s = Session.fromBytes(bytes);
  if (!bytesEqual(await deviceIdOf(s.initiatorSignPub), s.initiatorDeviceId)) {
    s.ratchet.destroy();
    throw const CryptoFailure('bad_state');
  }
  try {
    await checkRatchetKeys(s.ratchet);
  } on CryptoFailure {
    s.ratchet.destroy();
    rethrow;
  }
  return s;
}

/// 7일 지난 건너뛴 열쇠를 뺀 새 세션(S3 만료 엔진, PROTOCOL 6.3). 뺄 것이 없으면 null.
/// 입력 세션은 바꾸지 않는다. 저장은 부르는 쪽이 세션 쓰기 규칙(PROTOCOL 13장)대로 한다.
Session? pruneSessionSkipped(Session session, int nowMs) {
  final pruned = pruneSkipped(session.ratchet, nowMs);
  if (pruned.skipped.length == session.ratchet.skipped.length) {
    pruned.destroy();
    return null;
  }
  return session._with(ratchet: pruned);
}

/// 보내기 결과: 새 세션과 서버에 보낼 봉인 바이트(`body`).
final class SessionSendResult {
  const SessionSendResult(this.session, this.body);

  final Session session;
  final Uint8List body;
}

/// 받기 결과: 새 세션과 해석한 payload.
final class SessionReceiveResult {
  const SessionReceiveResult(this.session, this.payload);

  final Session session;
  final Payload payload;
}

// ---------------------------------------------------------------- 보내기

/// I 쪽: 카드로 세션을 시작하고 첫 메시지(hello, n = 0)를 봉인해 돌려준다(6.2).
/// hello 의 ttl 은 카드의 ttl 과 같아야 한다(8장). 내 카드면 [CryptoFailure]('self')
/// (자기 자신을 친구로 만들지 않음, 7장).
/// 임시 열쇠 EK·첫 ratchet 열쇠는 늘 새로 만든다(바깥에서 넣을 수 없음).
Future<SessionSendResult> startSession({
  required IdentityKeys me,
  required ContactCard card,
  required HelloPayload hello,
  required int nowMs,
}) async {
  if (bytesEqual(card.signPub, me.public.signPub) ||
      bytesEqual(card.dhPub, me.public.dhPub)) {
    throw const CryptoFailure('self');
  }
  if (hello.ttl != card.ttl) {
    throw const CryptoFailure('bad_payload');
  }
  final init = await x3dhInitiate(
    me: me,
    responderSignPub: card.signPub,
    responderDhPub: card.dhPub,
    responderOpkPub: card.opkPub,
  );
  try {
    final ratchet = await ratchetInitInitiator(
      sk: init.secret.sk,
      responderOpkPub: card.opkPub,
    );
    final sig = await signHello(
      me: me,
      responderSignPub: card.signPub,
      ekPub: init.ekPub,
      opkId: card.opkId,
    );
    final session = Session._(
      ad: init.secret.ad,
      ratchet: ratchet,
      isInitiator: true,
      initiatorDeviceId: me.deviceId,
      pendingPrekey: PrekeyPart(
        senderSignPub: me.public.signPub,
        senderDhPub: me.public.dhPub,
        ekPub: init.ekPub,
        opkId: card.opkId,
        helloSig: sig,
      ),
    );
    return await sessionSend(
      session: session,
      me: me,
      payload: hello,
      nowMs: nowMs,
    );
  } finally {
    init.secret.sk.destroy();
  }
}

/// 세션으로 payload 하나를 보낸다. 시작자가 아직 답을 받지 못했으면 type 0x02, 아니면 0x01.
/// inner 전체 길이가 256의 배수이고 512 이상이 되도록 패딩한다(7장 — S13: 연결 시작 봉투와 같은 크기).
Future<SessionSendResult> sessionSend({
  required Session session,
  required IdentityKeys me,
  required Payload payload,
  required int nowMs,
}) async {
  final json = payload.encode();
  final prekey = session.pendingPrekey;
  final pt = padPlaintext(json, innerOverhead(prekey: prekey != null));
  final enc = await ratchetEncrypt(session.ratchet, pt, session.ad, nowMs);
  final inner = Inner(
    senderId: me.deviceId,
    prekey: prekey,
    header: enc.header,
    ciphertext: enc.ciphertext,
  ).encode();
  final body = await seal(inner, session.peerDhPub);
  return SessionSendResult(session._with(ratchet: enc.state), body);
}

// ---------------------------------------------------------------- 받기

/// 봉투 `body` 를 풀어 inner 를 해석한다(7장 1). 실패는 [CryptoFailure] → 버리고 ack.
Future<Inner> openEnvelope(List<int> body, IdentityKeys me) async {
  final inner = await unseal(body, me.dh);
  return Inner.parse(inner);
}

/// 있는 세션으로 type 0x01 inner 를 복호화한다(7장 3).
/// 성공하면 시작자는 더 이상 type 0x02 로 보내지 않는다(답을 받았으므로).
/// type 0x02 inner 는 받지 않는다([CryptoFailure]('use_receive_prekey')): 그 시작 정보
/// (보낸 이 열쇠·ek·opk_id·hello 서명)는 ratchet AD 에 들어가지 않아 여기서는 확인할 수 없으므로,
/// 반드시 [receivePrekey] 로 확인한 뒤 연다.
/// 실패(보낸 사람 불일치·복호화·패딩·JSON)는 [CryptoFailure] 이고 세션은 그대로다.
Future<SessionReceiveResult> sessionReceive({
  required Session session,
  required Inner inner,
  required int nowMs,
}) async {
  if (inner.prekey != null) {
    throw const CryptoFailure('use_receive_prekey');
  }
  return _decryptInSession(session: session, inner: inner, nowMs: nowMs);
}

// 세션으로 inner 를 연다. 시작 정보 확인은 부르는 쪽 책임([sessionReceive]·[receivePrekey]).
Future<SessionReceiveResult> _decryptInSession({
  required Session session,
  required Inner inner,
  required int nowMs,
}) async {
  final peerId = await deviceIdOf(session.peerSignPub);
  if (!bytesEqual(peerId, inner.senderId)) {
    throw const CryptoFailure('wrong_sender');
  }
  final dec = await ratchetDecrypt(
    session.ratchet,
    inner.header,
    inner.ciphertext,
    session.ad,
    nowMs,
  );
  final payload = Payload.decode(unpadPlaintext(dec.plaintext));
  return SessionReceiveResult(
    session._with(ratchet: dec.state, clearPrekey: true),
    payload,
  );
}

/// R 이 카드에 넣었던 1회용 열쇠(opk)의 기록. 저장은 S3 가 한다.
final class OpkRecord {
  OpkRecord({
    required List<int> opkId,
    this.keyPair,
    required this.validUntilMs,
    required this.cardTtl,
    List<int>? usedBySignPub,
    List<int>? usedEk,
  }) : opkId = Uint8List.fromList(opkId).asUnmodifiableView(),
       usedBySignPub = usedBySignPub == null
           ? null
           : Uint8List.fromList(usedBySignPub).asUnmodifiableView(),
       usedEk = usedEk == null
           ? null
           : Uint8List.fromList(usedEk).asUnmodifiableView() {
    if (this.opkId.length != 16 ||
        (usedBySignPub == null) != (usedEk == null)) {
      throw ArgumentError('opk 기록 형식이 틀림');
    }
  }

  final Uint8List opkId;

  /// opk 열쇠쌍. 아직 쓰이지 않았으면 꼭 있어야 한다. 쓰인 뒤에는 지워도 된다(null) —
  /// 같은 시작의 다음 봉투는 이미 만든 세션으로 열기 때문(6.2: opk 비밀 열쇠는 ratchet 첫
  /// 열쇠로만 남김).
  final DhKeyPair? keyPair;

  /// 유효 기한(내 시계, ms). QR = 만든 때 + 30분, 초대 = 서버 expires_at − offset (5.3).
  final int validUntilMs;

  /// 카드에 넣었던 방 시간(hello 의 ttl 과 같아야 함).
  final int cardTtl;

  /// 이미 쓰였으면 쓴 사람의 sign_pub 과 ek.
  final Uint8List? usedBySignPub;
  final Uint8List? usedEk;

  bool get isUsed => usedBySignPub != null;
}

/// R 쪽 type 0x02 처리 결과.
final class PrekeyReceiveResult {
  const PrekeyReceiveResult({
    required this.session,
    required this.payload,
    required this.isNewSession,
    required this.usedBySignPub,
    required this.usedEk,
  });

  /// 새 세션(또는 갱신된 기존 세션).
  final Session session;
  final Payload payload;

  /// true 면 이 봉투로 세션이 새로 생김(payload 는 hello). 부르는 쪽은 opk 를
  /// "사용됨(usedBySignPub, usedEk)"으로, 세션·친구를 한 트랜잭션으로 저장한다.
  final bool isNewSession;
  final Uint8List usedBySignPub;
  final Uint8List usedEk;
}

/// R 쪽: type 0x02 봉투를 판정·복호화한다(6.2, 7장 2). 저장은 하지 않는다.
///
/// - [opk]: inner 의 opk_id 로 찾은 내 opk 기록(없으면 null → 거부).
/// - [envelopeLocalMs]: 봉투 `server_ts − offset`(9장). opk 유효 기한 이하여야 한다.
/// - [existingSession]: opk 가 이미 같은 (sender_sign_pub, ek) 로 쓰였을 때 그 세션.
///
/// 거부(내 열쇠, 서명·ID 불일치, 모르는 opk, 기한 지남, 다른 사람이 쓴 opk, 첫 payload 가
/// hello 가 아님, 복호화 실패)는 모두 [CryptoFailure] 이고 아무 상태도 바뀌지 않는다.
/// 단 하나 [CryptoFailure]('too_early')(hello 보다 먼저 온 같은 시작의 뒷 메시지)는 버리지 말고
/// ack 하지 않은 채 두었다가 hello 로 세션이 생긴 뒤 다시 처리한다([CryptoFailure.retryLater],
/// 7장 2).
Future<PrekeyReceiveResult> receivePrekey({
  required IdentityKeys me,
  required Inner inner,
  required OpkRecord? opk,
  required int envelopeLocalMs,
  required int nowMs,
  Session? existingSession,
}) async {
  final p = inner.prekey;
  if (p == null) throw const CryptoFailure('not_prekey');
  // 내 열쇠로 온 시작 = 내 카드를 내가 읽은 것: 자기 자신과는 연결하지 않는다(7장).
  if (bytesEqual(p.senderSignPub, me.public.signPub) ||
      bytesEqual(p.senderDhPub, me.public.dhPub)) {
    throw const CryptoFailure('self');
  }
  if (!bytesEqual(await deviceIdOf(p.senderSignPub), inner.senderId)) {
    throw const CryptoFailure('wrong_sender');
  }
  await verifyHello(
    senderSignPub: p.senderSignPub,
    responderSignPub: me.public.signPub,
    senderDhPub: p.senderDhPub,
    ekPub: p.ekPub,
    opkId: p.opkId,
    signature: p.helloSig,
  );
  if (opk == null || !bytesEqual(opk.opkId, p.opkId)) {
    throw const CryptoFailure('unknown_opk');
  }
  if (envelopeLocalMs > opk.validUntilMs) {
    throw const CryptoFailure('opk_expired');
  }

  if (opk.isUsed) {
    // 같은 시작(I 가 답을 받기 전에 여러 통 보냄)이면 그 세션으로, 아니면 버림.
    final same =
        bytesEqual(opk.usedBySignPub!, p.senderSignPub) &&
        bytesEqual(opk.usedEk!, p.ekPub);
    if (!same ||
        existingSession == null ||
        existingSession.isInitiator ||
        !bytesEqual(existingSession.initiatorSignPub, p.senderSignPub) ||
        !bytesEqual(existingSession.initiatorDhPub, p.senderDhPub)) {
      throw const CryptoFailure('opk_used');
    }
    // 시작 정보(서명·ID·opk·ek)는 위에서 모두 확인했다.
    final r = await _decryptInSession(
      session: existingSession,
      inner: inner,
      nowMs: nowMs,
    );
    return PrekeyReceiveResult(
      session: r.session,
      payload: r.payload,
      isNewSession: false,
      usedBySignPub: p.senderSignPub,
      usedEk: p.ekPub,
    );
  }

  final opkPair = opk.keyPair;
  if (opkPair == null) {
    throw const CryptoFailure('unknown_opk');
  }
  final secret = await x3dhRespond(
    me: me,
    opk: opkPair,
    initiatorSignPub: p.senderSignPub,
    initiatorDhPub: p.senderDhPub,
    ekPub: p.ekPub,
  );
  try {
    final session = Session._(
      ad: secret.ad,
      ratchet: ratchetInitResponder(sk: secret.sk, opk: opkPair),
      isInitiator: false,
      initiatorDeviceId: inner.senderId,
      pendingPrekey: null,
    );
    final r = await _decryptInSession(
      session: session,
      inner: inner,
      nowMs: nowMs,
    );
    // 첫 메시지는 반드시 hello 이고 ttl 은 카드의 ttl 과 같아야 한다(6.2, 8장).
    final payload = r.payload;
    if (payload is! HelloPayload) {
      // 진짜(복호화에 성공한) 같은 시작의 뒷 메시지(n ≥ 1)가 서버 순서 탓에 hello 보다 먼저
      // 왔다: 버리지 말고 나중에 다시 처리하라고 알린다(7장 2, 'too_early' → ack 하지 않음).
      if (inner.header.n > 0) throw const CryptoFailure('too_early');
      throw const CryptoFailure('not_hello');
    }
    if (payload.ttl != opk.cardTtl) {
      throw const CryptoFailure('not_hello');
    }
    return PrekeyReceiveResult(
      session: r.session,
      payload: payload,
      isNewSession: true,
      usedBySignPub: p.senderSignPub,
      usedEk: p.ekPub,
    );
  } finally {
    secret.sk.destroy();
  }
}

// ---------------------------------------------------------------- 동시 연결·재연결 (7장)

/// 같은 상대와 세션이 둘 이상이면 **시작자의 device_id 바이트가 더 작은 세션**으로 보낸다.
/// 두 기기가 같은 규칙으로 같은 세션을 고른다. 나머지는 받기 전용(7일 뒤 삭제는 S3).
///
/// [sessions] 는 "보내기 후보"만이다. 같은 시작자의 세션이 둘이면(재연결 뒤 옛 세션을 후보에서
/// 빼지 않음) 두 기기가 같은 것을 고른다는 보장이 없으므로 [ArgumentError] 로 막는다
/// (재연결은 옛 세션을 받기 전용으로 돌린다, 7장).
Session chooseSendSession(List<Session> sessions) {
  if (sessions.isEmpty) {
    throw ArgumentError('세션이 없음');
  }
  for (var i = 0; i < sessions.length; i++) {
    for (var j = i + 1; j < sessions.length; j++) {
      if (bytesEqual(
        sessions[i].initiatorDeviceId,
        sessions[j].initiatorDeviceId,
      )) {
        throw ArgumentError('같은 시작자의 보내기 후보 세션이 둘');
      }
    }
  }
  var best = sessions.first;
  for (final s in sessions.skip(1)) {
    if (compareBytes(s.initiatorDeviceId, best.initiatorDeviceId) < 0) {
      best = s;
    }
  }
  return best;
}

/// 새 hello 를 받았을 때 기존 친구와의 관계.
enum HelloRelation {
  /// 모르는 신분: 새 친구.
  newFriend,

  /// 이미 친구인 같은 신분의 재연결: 새 세션으로 바꾸고 방은 유지.
  reconnect,

  /// 서로 동시에 카드를 읽음(내가 시작한 세션이 아직 답을 기다림): 두 세션을 두고
  /// [chooseSendSession] 으로 보낼 세션을 고른다.
  simultaneous,

  /// device_id(sign_pub)는 같은데 dh_pub 이 다름: 받아들이지 않음 (제안).
  identityMismatch,
}

/// 새 hello(보낸 이 [senderSignPub]·[senderDhPub])와 기존 친구 관계를 판정한다.
/// [friendSignPub]·[friendDhPub] 는 같은 device_id 의 기존 친구(없으면 null),
/// [currentSession] 은 그 친구와의 지금 보내는 세션.
HelloRelation classifyHello({
  required List<int> senderSignPub,
  required List<int> senderDhPub,
  List<int>? friendSignPub,
  List<int>? friendDhPub,
  Session? currentSession,
}) {
  if (friendSignPub == null || friendDhPub == null) {
    return HelloRelation.newFriend;
  }
  if (!bytesEqual(friendSignPub, senderSignPub) ||
      !bytesEqual(friendDhPub, senderDhPub)) {
    return HelloRelation.identityMismatch;
  }
  if (currentSession != null &&
      currentSession.isInitiator &&
      currentSession.awaitingReply) {
    return HelloRelation.simultaneous;
  }
  return HelloRelation.reconnect;
}
