// 친구 연결(S5): 카드 만들기(QR·초대 링크), 카드 읽기·판정, 연결(claim → X3DH → hello), 받기·보내기 묶음.
//
// 화면은 [PairingBackend] 인터페이스만 본다(화면 테스트는 메모리 가짜). 실제 구현은
// [StoragePairingBackend] 가 S3 저장소·S2 암호·S4 서버 클라이언트를 엮는다.
//
// 지키는 것(PROTOCOL 5·6.2·7·8장, docs/stages/S5.md)
// - QR: 새 opk 를 DB 에 저장한 **뒤에** 카드를 만든다(그려진 QR 의 opk 는 반드시 저장돼 있음). 유효 = 만든 때 + 30분.
// - 초대: ① opk·카드를 메모리에서 만듦(opk_id = 무작위 16바이트) ② `POST /v1/invites` ③ 성공하면 opk 저장
//   (유효 = 응답 expires_at − offset) ④ 그 뒤에만 링크를 돌려준다. 409 면 새 ID 로 한 번만 다시.
// - 카드 판정 순서: 해석·검증 실패 → 내 카드 → 같은 신분 친구(방으로) → 같은 sign_pub 다른 dh_pub(거부) → 새 연결.
// - 연결: 초대 카드면 claim → startSession(hello, ttl = 카드 ttl) → saveStartedSession(한 트랜잭션) → outbox 보내기.
// - 링크·카드·토큰·열쇠는 로그에 찍지 않는다. 비밀 바이트는 쓰고 나면 0으로 덮는다(최선 노력).

import 'dart:async';
import 'dart:typed_data';

import '../../app_state.dart';
import '../../crypto/b64u.dart';
import '../../crypto/bytes.dart';
import '../../crypto/card.dart';
import '../../crypto/crypto_failure.dart';
import '../../crypto/identity.dart';
import '../../crypto/payload.dart';
import '../../crypto/primitives.dart';
import '../../crypto/session.dart';
import '../../data/envelope_store.dart';
import '../../data/repos/contact_repo.dart';
import '../../data/repos/identity_repo.dart';
import '../../data/repos/opk_repo.dart';
import '../../data/repos/settings_repo.dart';
import '../../data/storage.dart';
import '../../net/api_client.dart';
import '../../net/envelope_receiver.dart';
import '../../net/envelope_sender.dart';
import '../../net/realtime.dart';
import '../../net/server_time.dart';
import '../../net/signer.dart';
import '../../net/sync_service.dart';
import '../photo/photo_service.dart';
import '../room/chat_service.dart';
import '../safety/safety_service.dart';

export '../../net/envelope_receiver.dart' show RoomChange;

/// QR 카드 유효 시간(PROTOCOL 5.3).
const Duration qrCardLifetime = Duration(minutes: 30);

/// I 쪽이 QR 카드의 `issued` 로 오래된 카드를 거를 때 두는 여유(두 기기 시계 차이용, PROTOCOL 5.3, 제안).
const Duration qrCardStaleGrace = Duration(minutes: 10);

/// QR 카드(kind 0x01)가 너무 오래됐는지(I 쪽 판정, S5 넓은 검정 1번).
///
/// R 은 QR 의 opk 를 만든 때 + 30분까지만 받으므로, 그보다 오래된 카드(스크린숏·복사한 글자)로 연결하면
/// I 쪽에만 방이 생기고 상대에게는 닿지 않는다("답이 없는 방"). 그래서 `issued + 30분 + 여유` 가 지금(내 앱
/// 시계)보다 이르면 쓸 수 없는 코드로 본다. `issued` 는 R 의 시계라 두 기기 시계가 다를 수 있으므로 여유를
/// 두고, 미래 시각은 거부하지 않는다(받는 쪽 판단은 그대로 R). 초대 카드는 서버 claim 이 막으므로 보지 않는다.
bool isStaleQrCard(ContactCard card, int nowMs) =>
    card.kind == CardKind.qr &&
    card.issuedMs +
            qrCardLifetime.inMilliseconds +
            qrCardStaleGrace.inMilliseconds <
        nowMs;

/// 새 대화 기본 시간(초). 설정 화면(S8·S11)이 생기기 전까지 24시간(제안).
const int defaultNewRoomTtl = 86400;

/// 내 QR 카드.
class MyQr {
  const MyQr({
    required this.text,
    required this.opkId,
    required this.validUntilMs,
    required this.name,
  });

  /// QR 에 넣을 글자(초대 링크와 같은 모양).
  final String text;

  /// 이 카드의 opk ID(b64u). 받기에서 이 opk 로 새 연결이 생기면 화면 4 가 그 방으로 간다.
  final String opkId;

  /// 유효 기한(앱 시계 ms).
  final int validUntilMs;

  /// 내 이름(QR 아래).
  final String name;

  @override
  String toString() => 'MyQr(…)';
}

/// 카드 판정 결과.
sealed class CardCheck {
  const CardCheck();
}

/// 쓸 수 없는 코드(해석·검증 실패, 같은 sign_pub 다른 dh_pub).
final class CardInvalid extends CardCheck {
  const CardInvalid();
}

/// 내 코드.
final class CardOwn extends CardCheck {
  const CardOwn();
}

/// 이미 친구(같은 신분): hello 없이 그 방으로.
final class CardKnownFriend extends CardCheck {
  const CardKnownFriend(this.roomId);
  final String roomId;
}

/// 내가 차단한 친구의 카드(S11a, 제안): 방으로 가지 않고 "차단한 사람이에요" 한 줄.
final class CardBlockedFriend extends CardCheck {
  const CardBlockedFriend();
}

/// 새 연결할 카드.
final class CardFresh extends CardCheck {
  const CardFresh(this.card);
  final ContactCard card;

  bool get isInvite => card.kind == CardKind.invite;
  String get name => card.name;
}

/// 연결·초대 실패의 종류(화면 한 줄을 고를 때).
enum PairingError {
  /// 초대가 이미 쓰였거나 만료(claim 404).
  linkUsed,

  /// 연결 실패·서버 오류·요청 제한 등(다시 누를 수 있음).
  network,

  /// 쓸 수 없는 카드(연결하는 사이 바뀐 판정 등).
  invalid,

  /// 기기 안 저장 실패.
  storage,
}

class PairingException implements Exception {
  const PairingException(this.error);
  final PairingError error;

  @override
  String toString() => 'PairingException(${error.name})';
}

/// 방 하나의 요약(대화 목록·방 머리).
class RoomSummary {
  const RoomSummary({required this.id, required this.name, required this.ttl});

  final String id;

  /// 상대 이름.
  final String name;

  /// 방 시간(초).
  final int ttl;
}

/// 화면이 쓰는 친구 연결·방 기능.
abstract interface class PairingBackend {
  /// 내 이름(QR 아래·I3 의 내 첫 글자).
  Future<String> myName();

  /// 새 QR 카드(opk 저장이 끝난 뒤 돌려줌).
  Future<MyQr> createQr();

  /// 새 초대 링크(서버 등록·opk 저장이 끝난 뒤 돌려줌). 실패는 [PairingException].
  Future<String> createInviteLink();

  /// 주소·QR 글자를 판정한다(아무것도 보내지 않음).
  Future<CardCheck> check(String text);

  /// 새 연결(초대 카드면 claim 먼저). 방 ID. 실패는 [PairingException].
  Future<String> connect(ContactCard card);

  /// 방 목록(만든 순서). 차단한 상대의 방은 빠진다(S11a).
  Future<List<RoomSummary>> rooms();

  /// 방 하나. 없으면 null.
  Future<RoomSummary?> room(String id);

  /// 방이 바뀔 때(새 연결·새 메시지).
  Stream<RoomChange> get changes;

  /// 대화 주고받기(S6a). 없으면(화면 시험의 가짜) null.
  ChatService? get chat;

  /// 이름 바꾸기·차단·안전 번호(S11a). 없으면(화면 시험의 가짜) null.
  SafetyService? get safety;

  /// 사진 보내기·열기(S7). 없으면(화면 시험의 가짜) null — 방 화면이 + 버튼을 숨긴다.
  PhotoService? get photos;

  /// 앱이 앞/뒤로 갈 때(가져오기·실시간 연결·다시 보내기를 켜고 끔).
  void setForeground(bool foreground);

  /// 끝내기.
  Future<void> close();
}

/// 실제 구현: 저장소 + 서버.
class StoragePairingBackend implements PairingBackend {
  StoragePairingBackend({
    required Storage storage,
    required ProfileStore profile,
    required ApiClient api,
    required ServerTime time,
    required String webBase,
    this.defaultTtl = defaultNewRoomTtl,
    Duration pollInterval = fallbackPollInterval,
    bool startPolling = true,
    RealtimeConnector? realtime,
    String? serverOrigin,
    Stream<void>? expiryChanges,
  }) : _s = storage,
       _profile = profile,
       _api = api,
       _time = time,
       _webBase = webBase,
       _store = EnvelopeStore(storage) {
    _sender = EnvelopeSender(
      storage: storage,
      api: api,
      offsetMs: () => _time.offsetMs,
      onChange: _emit,
    );
    _receiver = EnvelopeReceiver(
      storage: storage,
      store: _store,
      offsetMs: () => _time.offsetMs,
      serverNowMs: _time.serverNowMs,
      onChange: _emit,
      onPhotoBlobsDropped: (ids) => _photos.dropBlobs(ids),
    );
    final origin = serverOrigin;
    _sync = SyncService(
      fetch: () async {
        await fetchOnce();
      },
      sender: _sender,
      pollInterval: pollInterval,
      realtime: realtime == null || origin == null
          ? null
          : (sync) => RealtimeClient(
              connector: realtime,
              url: realtimeUrl(origin),
              signHeaders: _signRealtime,
              onSignal: () => unawaited(sync.requestFetch()),
              onReady: sync.onRealtimeReady,
              onUpgradeFailed: () => unawaited(sync.requestFetch()),
              onConnectedChanged: sync.onRealtimeConnected,
            ),
    );
    _safety = StorageSafetyService(
      storage: storage,
      store: _store,
      profile: profile,
      flush: _sender.flush,
      onRoomChanged: (roomId) => _emit(RoomChange(roomId: roomId)),
    );
    _chat = StorageChatService(
      storage: storage,
      store: _store,
      profile: profile,
      flush: _sender.flush,
      roomChanges: _changes.stream,
      expiryChanges: expiryChanges,
    );
    _photos = StoragePhotoService(
      storage: storage,
      store: _store,
      profile: profile,
      api: api,
      flush: _sender.flush,
      onChange: _emit,
      loadAuth: _downloadAuth,
    );
    if (startPolling) _sync.setReady(true);
  }

  final Storage _s;
  final ProfileStore _profile;
  final ApiClient _api;
  final ServerTime _time;
  final String _webBase;
  final EnvelopeStore _store;

  /// 새 대화 기본 시간을 읽지 못할 때 쓰는 값(초). 평소에는 설정 `default_ttl`(S8)을 카드마다 읽는다.
  final int defaultTtl;

  // 내 카드에 넣을 ttl: 설정 "새 대화 기본 시간"(S8). 없거나 이상하거나 읽지 못하면 [defaultTtl].
  Future<int> _cardTtl() async {
    try {
      final v = await _s.settings.getInt(SettingKeys.defaultTtl);
      if (v != null && allowedTtls.contains(v)) return v;
    } catch (_) {}
    return defaultTtl;
  }

  late final EnvelopeSender _sender;
  late final EnvelopeReceiver _receiver;
  late final SyncService _sync;
  late final StorageChatService _chat;
  late final StorageSafetyService _safety;

  late final StoragePhotoService _photos;
  final StreamController<RoomChange> _changes =
      StreamController<RoomChange>.broadcast();

  void _emit(RoomChange c) {
    if (!_changes.isClosed) _changes.add(c);
  }

  @override
  Stream<RoomChange> get changes => _changes.stream;

  /// 보내기 담당(시험용).
  EnvelopeSender get sender => _sender;

  /// 가져오기·실시간·폴링 묶음(시험용).
  SyncService get sync => _sync;

  @override
  ChatService get chat => _chat;

  @override
  SafetyService get safety => _safety;

  @override
  StoragePhotoService get photos => _photos;

  // 실시간 연결 업그레이드 요청 서명(GET /v1/ws, 빈 본문). 열쇠는 쓰고 바로 지운다.
  Future<Map<String, String>> _signRealtime() async {
    final keys = await _profile.loadKeys();
    if (keys == null) throw const PairingException(PairingError.storage);
    try {
      return await RequestSigner(keys).sign(
        method: 'GET',
        requestUri: realtimePath,
        tsMs: _time.serverNowMs(),
        body: const <int>[],
      );
    } finally {
      keys.destroy();
    }
  }

  // 내 열쇠·정보. 다 쓰면 keys.destroy() 와 토큰 wipe 를 부르는 쪽이 한다.
  Future<(IdentityKeys, MyProfile)> _me() async {
    final keys = await _profile.loadKeys();
    final me = await _profile.load();
    final token = me?.deliveryToken;
    if (keys == null || me == null || token == null || token.length != 32) {
      keys?.destroy();
      if (token != null) wipe(token);
      throw const PairingException(PairingError.storage);
    }
    return (keys, me);
  }

  @override
  Future<String> myName() async {
    final me = await _profile.load();
    final t = me?.deliveryToken;
    if (t != null) wipe(t);
    return me?.name ?? '';
  }

  // ------------------------------------------------------------ 카드 만들기

  @override
  Future<MyQr> createQr() async {
    final ttl = await _cardTtl();
    final (keys, me) = await _me();
    final token = SecretBytes.adopt(me.deliveryToken!);
    final opk = await x25519NewKeyPair();
    try {
      final opkId = randomBytes(16);
      final now = _s.nowMs();
      final validUntil = now + qrCardLifetime.inMilliseconds;
      // 먼저 저장하고 그 뒤에 카드를 만든다(그려진 QR 의 opk 는 반드시 DB 에 있음).
      await _s.opks.insert(
        opkId: opkId,
        keyPair: opk,
        kind: OpkKind.qr,
        cardTtl: ttl,
        validUntil: validUntil,
      );
      final card = await buildCard(
        me: keys,
        kind: CardKind.qr,
        opkId: opkId,
        opkPub: opk.publicKey,
        token: token,
        ttl: ttl,
        issuedMs: now,
        name: me.name,
      );
      return MyQr(
        text: cardQrText(card, _webBase),
        opkId: b64uEncode(opkId),
        validUntilMs: validUntil,
        name: me.name,
      );
    } finally {
      opk.destroy();
      token.destroy();
      keys.destroy();
    }
  }

  @override
  Future<String> createInviteLink() async {
    final ttl = await _cardTtl();
    final (keys, me) = await _me();
    final token = SecretBytes.adopt(me.deliveryToken!);
    final auth = await DeviceAuth.fromToken(keys, token);
    DhKeyPair? opk;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        opk?.destroy();
        // ① 메모리에서 opk·카드를 만든다(아직 저장하지 않음).
        opk = await x25519NewKeyPair();
        final opkId = randomBytes(16);
        final card = await buildCard(
          me: keys,
          kind: CardKind.invite,
          opkId: opkId,
          opkPub: opk.publicKey,
          token: token,
          ttl: ttl,
          issuedMs: _s.nowMs(),
          name: me.name,
        );
        // ② 서버에 초대 등록.
        final int expiresAt;
        try {
          expiresAt = await _api.createInvite(auth, b64uEncode(opkId));
        } on ApiException catch (e) {
          if (e.kind == ApiErrorKind.conflict && attempt == 0) continue;
          throw const PairingException(PairingError.network);
        }
        // ③ 성공한 뒤에만 opk 저장(유효 = 서버 만료 − offset, 내 시계 기준).
        try {
          await _s.opks.insert(
            opkId: opkId,
            keyPair: opk,
            kind: OpkKind.invite,
            cardTtl: ttl,
            validUntil: expiresAt - _time.offsetMs,
          );
        } catch (_) {
          throw const PairingException(PairingError.storage);
        }
        // ④ 그 뒤에만 링크를 내준다.
        return cardWebLink(card, _webBase);
      }
      throw const PairingException(PairingError.network);
    } finally {
      opk?.destroy();
      token.destroy();
      keys.destroy();
    }
  }

  // ------------------------------------------------------------ 카드 읽기

  @override
  Future<CardCheck> check(String text) async {
    final bytes = cardBytesFromAddress(text, _webBase);
    if (bytes == null) return const CardInvalid();
    final ContactCard card;
    try {
      card = await parseCard(bytes);
    } on CryptoFailure {
      return const CardInvalid();
    }
    final keys = await _profile.loadKeys();
    if (keys == null) {
      card.token.destroy();
      throw const PairingException(PairingError.storage);
    }
    try {
      if (bytesEqual(card.signPub, keys.public.signPub) ||
          bytesEqual(card.dhPub, keys.public.dhPub)) {
        card.token.destroy();
        return const CardOwn();
      }
    } finally {
      keys.destroy();
    }
    final friend = await _s.contacts.byDeviceId(await deviceIdOf(card.signPub));
    final friendToken = friend?.deliveryToken;
    if (friendToken != null) wipe(friendToken);
    if (friend != null) {
      card.token.destroy();
      if (!bytesEqual(friend.dhPub, card.dhPub)) return const CardInvalid();
      final room = await _s.rooms.byContact(friend.id);
      if (room == null) return const CardInvalid();
      return friend.blocked
          ? const CardBlockedFriend()
          : CardKnownFriend(room.id);
    }
    // 이미 친구면 위에서 방으로 갔다(아무것도 보내지 않으니 오래된 카드여도 괜찮음). 새 연결만 거른다.
    if (isStaleQrCard(card, _s.nowMs())) {
      card.token.destroy();
      return const CardInvalid();
    }
    return CardFresh(card);
  }

  // ------------------------------------------------------------ 연결

  @override
  Future<String> connect(ContactCard card) async {
    // 판정과 연결 사이에 시간이 흘렀을 수 있다(확인 화면을 오래 띄워 둠): 다시 본다.
    if (isStaleQrCard(card, _s.nowMs())) {
      throw const PairingException(PairingError.invalid);
    }
    if (card.kind == CardKind.invite) {
      try {
        await _api.claimInvite(b64uEncode(card.opkId));
      } on ApiException catch (e) {
        throw PairingException(
          e.kind == ApiErrorKind.inviteUnavailable
              ? PairingError.linkUsed
              : PairingError.network,
        );
      }
    }
    final (keys, me) = await _me();
    final myToken = me.deliveryToken!;
    try {
      final now = _s.nowMs();
      final hello = HelloPayload(
        id: b64uEncode(randomBytes(16)),
        at: now,
        ttl: card.ttl,
        name: me.name,
        token: b64uEncode(myToken),
      );
      final SessionSendResult started;
      try {
        started = await startSession(
          me: keys,
          card: card,
          hello: hello,
          nowMs: now,
        );
      } on CryptoFailure {
        throw const PairingException(PairingError.invalid);
      }
      final peerId = await deviceIdOf(card.signPub);
      final friend = await _s.contacts.byDeviceId(peerId);
      final ft = friend?.deliveryToken;
      if (ft != null) wipe(ft);
      if (friend != null && !bytesEqual(friend.dhPub, card.dhPub)) {
        throw const PairingException(PairingError.invalid);
      }
      final cardToken = card.token.copyBytes();
      try {
        final r = await _store.saveStartedSession(
          started: started,
          request: (roomId) => SendRequest(
            roomId: roomId,
            msgId: hello.id,
            ttl: card.ttl,
            expiresAt: now + card.ttl * 1000,
          ),
          roomTtl: card.ttl,
          contactId: friend?.id,
          newContact: friend == null
              ? ContactDraft(
                  deviceId: peerId,
                  signPub: Uint8List.fromList(card.signPub),
                  dhPub: Uint8List.fromList(card.dhPub),
                  name: card.name,
                  deliveryToken: cardToken,
                )
              : null,
          // 그사이 상대의 hello 가 먼저 와 친구가 이미 있다(동시 연결): 방 시간 = 보내기에 쓰는 세션
          // (시작자 ID 가 더 작은 쪽)이 쓴 카드의 ttl. 내 세션이 그쪽이면 이 카드의 ttl(PROTOCOL 7장).
          extra: friend == null
              ? null
              : (txn, ctx) async {
                  final rid = ctx.roomId;
                  if (rid == null) return;
                  // 상대 카드로 새로 시작했다 = 더 보낼 수 없음 표시를 끈다(404 면 다시 켜짐).
                  await _s.rooms.setPeerGone(rid, false, ex: txn);
                  if (compareBytes(keys.deviceId, peerId) >= 0) return;
                  final room = await _s.rooms.get(rid, ex: txn);
                  if (room != null && room.ttl != card.ttl) {
                    await _s.rooms.setTtl(
                      rid,
                      ttl: card.ttl,
                      ep: room.ep,
                      ex: txn,
                    );
                  }
                },
        );
        _emit(RoomChange(roomId: r.roomId, connected: true));
        // hello 를 바로 보내 본다. 실패해도 연결은 된 것이고 보내기 담당이 다시 보낸다.
        try {
          await _sender.flush();
        } catch (_) {}
        return r.roomId;
      } on PairingException {
        rethrow;
      } catch (_) {
        throw const PairingException(PairingError.storage);
      } finally {
        wipe(cardToken);
        started.session.ratchet.destroy();
      }
    } finally {
      wipe(myToken);
      keys.destroy();
    }
  }

  // ------------------------------------------------------------ 방

  @override
  Future<List<RoomSummary>> rooms() async {
    final out = <RoomSummary>[];
    for (final r in await _s.rooms.list()) {
      final c = await _s.contacts.get(r.contactId);
      if (c == null) continue;
      final t = c.deliveryToken;
      if (t != null) wipe(t);
      if (c.blocked) continue;
      out.add(RoomSummary(id: r.id, name: c.name, ttl: r.ttl));
    }
    return out;
  }

  @override
  Future<RoomSummary?> room(String id) async {
    final r = await _s.rooms.get(id);
    if (r == null) return null;
    final c = await _s.contacts.get(r.contactId);
    if (c == null) return null;
    final t = c.deliveryToken;
    if (t != null) wipe(t);
    return RoomSummary(id: r.id, name: c.name, ttl: r.ttl);
  }

  // ------------------------------------------------------------ 받기·보내기

  /// 한 번 가져오기(실시간 신호·폴링 예비·앞으로 옴이 [SyncService] 로 부름). 받은 봉투 수.
  Future<int> fetchOnce() async {
    final (keys, me) = await _me();
    final token = SecretBytes.adopt(me.deliveryToken!);
    try {
      final auth = await DeviceAuth.fromToken(keys, token);
      final n = await _receiver.fetchOnce(_api, auth);
      // 받은 사진의 blob 은 ack 까지 끝난 뒤 내려받는다(S7). 부탁만 하고 기다리지 않는다 — 느린 사진 내려받기가
      // 다음 가져오기(새 글)를 막지 않게(S7 넓은 검정 문제 5). 내려받기는 자기 열쇠를 따로 불러 쓴다.
      _photos.requestDownloads();
      return n;
    } finally {
      token.destroy();
      keys.destroy();
    }
  }

  // 사진 내려받기 한 차례의 서명 정보(가져오기와 따로 불러 쓰고 지움).
  Future<DownloadAuth> _downloadAuth() async {
    final (keys, me) = await _me();
    final token = SecretBytes.adopt(me.deliveryToken!);
    try {
      return (await DeviceAuth.fromToken(keys, token), keys.destroy);
    } catch (_) {
      keys.destroy();
      rethrow;
    } finally {
      token.destroy();
    }
  }

  @override
  void setForeground(bool foreground) => _sync.setForeground(foreground);

  @override
  Future<void> close() async {
    await _sync.dispose();
    await _photos.close();
    await _chat.dispose();
    await _safety.dispose();
    await _changes.close();
  }
}
