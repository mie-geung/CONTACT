// 대화 화면(S6b)이 쓰는 주고받기 API(S6a, PROTOCOL 8·9·11장).
//
// 화면은 [ChatService] 인터페이스만 본다(위젯 시험은 가짜). 실제 구현 [StorageChatService] 는 저장소·암호·
// 보내기를 엮는다.
//
// 지키는 것
// - 글 보내기: 앞뒤 공백을 지운 글이 비면 아무것도 안 함 → 코드 포인트 1~4,000 → payload 를 **먼저 encode 해 봄**
//   (JSON 20KiB 를 넘으면 저장·암호화하지 않고 [SendResult.tooLong] — 세션 상태도 그대로, S2 넓은 검정 9번)
//   → 방이 "더 보낼 수 없음"이면 [SendResult.recipientGone] → 세션 상태·outbox·메시지(`sending`)를 한 트랜잭션
//   → 커밋 뒤 보내기.
// - 사진(S7): 메시지 목록에 크기·받음 여부([ChatPhoto])만 담는다. 실패한 사진 다시 보내기는 같은 blob·열쇠로 새로 암호화.
// - 다시 보내기: `sending` 이면 그 방 outbox 를 바로 보낼 차례로(같은 바이트). `failed` 면 같은 메시지 ID·같은
//   글로 **새로 암호화**(받는 쪽은 같은 ID 를 무시하므로 두 번 보이지 않음). 내 쪽 만료는 늘리지 않는다.
// - 모두에게서 지우기(제안): 내가 보낸 메시지만. 로컬 행 삭제 + 아직 안 나간 outbox 삭제 + `delete` 를 outbox 에
//   (한 트랜잭션). 대상이 이미 날아가는 중일 수 있으므로 `delete` 는 늘 보낸다(같은 방 순서상 대상 뒤에 도착).
//   `delete` 를 저장하지 못하면 내 기기에서도 지우지 않는다([DeleteResult.failed]). 더 보낼 수 없는 방은
//   내 기기에서만([DeleteResult.thisDeviceOnly]).
// - 방 시간 바꾸기(S8, PROTOCOL 10장): 요청·수락·거절·취소는 상태 기계(`timer/timer_state.dart`)로 정하고, 신호
//   암호화·저장과 **같은 트랜잭션**에서 방을 다시 읽어 같은 결론일 때만 새 상태를 쓴다(그사이 상대 신호가 오면
//   아무것도 바꾸지 않음). 동시 요청에서 진 쪽 취소 신호는 받기 저장이 끝난 뒤([RoomChange.lostTimerReq]) 보낸다.
//   요청 봉투의 payload `id` 는 요청 ID(`req`)와 같게 둔다 — 보내기 담당이 서버가 받은 때로 내 요청 만료를 늘릴 때
//   봉투와 요청을 잇는 데 쓴다(S8 넓은 검정 1번). 지우기 신호 ttl = 대상 메시지의 ttl(S8 넓은 검정 2번).
// - 목록·메시지는 살아 있는 것만(`expires_at > now`, SQL·Dart 양쪽). 모든 시각은 저장소의 Clock(되감기 막기).
// - 글·열쇠·토큰은 로그에 찍지 않는다. 쓰고 난 비밀 바이트는 0으로 덮는다(최선 노력).

import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:sqflite/sqflite.dart';

import '../../app_state.dart';
import '../../crypto/b64u.dart';
import '../../crypto/bytes.dart';
import '../../crypto/crypto_failure.dart';
import '../../crypto/payload.dart';
import '../../core/clock.dart';
import '../../crypto/primitives.dart';
import '../../data/envelope_store.dart';
import '../../data/repos/contact_repo.dart';
import '../../data/repos/message_repo.dart';
import '../../data/repos/room_repo.dart';
import '../../data/storage.dart';
import '../../data/renamed.dart';
import '../../net/envelope_receiver.dart' show RoomChange;
import '../photo/photo_meta.dart';
import '../photo/photo_service.dart' show photoUnavailableStatus;
import '../timer/timer_state.dart';
import '../timer/timer_store.dart';

/// 글 보내기·다시 보내기 결과.
enum SendResult {
  /// 저장했고 보내는 중(outbox).
  queued,

  /// 보낼 글이 없음(공백뿐) — 아무것도 하지 않음.
  empty,

  /// 글이 너무 김(4,000 코드 포인트 또는 payload 20KiB 초과) — 저장하지 않음.
  tooLong,

  /// 상대가 서버에서 사라져 더 보낼 수 없음.
  recipientGone,

  /// 방·세션이 없거나 기기 안 저장이 실패함.
  unavailable,
}

/// 모두에게서 지우기 결과.
enum DeleteResult {
  /// 내 기기에서 지웠고 상대에게 지우기 신호를 보내는 중.
  everyone,

  /// 상대가 서버에서 사라진 방이라 내 기기에서만 지웠음.
  thisDeviceOnly,

  /// 아무것도 지우지 않음(내 메시지가 아님·없음, 또는 지우기 신호를 저장하지 못함 — 상대에게 남는데 지운 줄
  /// 알게 하지 않으려고 내 기기에서도 지우지 않는다, S6a 넓은 검정 11번).
  failed,
}

/// 방 시간 바꾸기(요청·수락·거절·취소) 결과(S8).
enum TimerResult {
  /// 저장했고 신호를 보내는 중.
  queued,

  /// 이미 답을 기다리는 요청이 있음(요청 보내기).
  busy,

  /// 지금 시간과 같음·쓸 수 없는 값(요청 보내기).
  same,

  /// 답할 요청이 없음(그사이 사라짐·취소됨).
  noRequest,

  /// 상대가 서버에서 사라져 보낼 수 없음.
  recipientGone,

  /// 방·세션이 없거나 기기 안 저장이 실패함.
  unavailable,
}

/// 메시지 상태(`messages.status`).
abstract final class MessageStatus {
  static const sending = 'sending';
  static const sent = 'sent';
  static const failed = 'failed';
  static const gone = 'gone';
  static const received = 'received';
}

/// 대화 목록 미리보기 글의 최대 길이(코드 포인트).
const int previewMaxCodePoints = 80;

/// 무엇이 바뀌었는지(화면 다시 그리기). [roomId] 가 null 이면 모든 방(만료 sweep 등).
class ChatChange {
  const ChatChange({this.roomId, this.connected = false});

  final String? roomId;

  /// 새 연결로 생긴 변화인지.
  final bool connected;

  @override
  String toString() => 'ChatChange(…)';
}

/// 대화 목록 한 줄.
class ChatSummary {
  const ChatSummary({
    required this.roomId,
    required this.name,
    required this.roomTtl,
    required this.peerGone,
    required this.roomCreated,
    this.lastKind,
    this.preview,
    this.lastSortAt,
    this.earliestExpiresAt,
    this.earliestTtl,
    this.pendingTo,
    this.pendingFromMe = false,
    this.pendingExpiresAt,
  });

  final String roomId;

  /// 상대 이름.
  final String name;

  /// 지금 방 시간(초).
  final int roomTtl;

  /// 더 보낼 수 없음.
  final bool peerGone;

  /// 방을 만든 때(사라진 대화의 순서).
  final int roomCreated;

  /// 마지막 살아 있는 메시지의 종류(text, photo …). 없으면 사라진 대화.
  final String? lastKind;

  /// 글이면 첫 줄 앞 80 코드 포인트. 사진 등은 null(종류만).
  final String? preview;

  /// 마지막 메시지의 화면 시각(내 시계 ms).
  final int? lastSortAt;

  /// 가장 먼저 사라질 메시지의 만료와 그 ttl(초) — 링.
  final int? earliestExpiresAt;
  final int? earliestTtl;

  /// 보이는 시간 바꾸기 요청(S8): 바꾸려는 시간(초). 없으면 null.
  final int? pendingTo;

  /// 그 요청이 내가 보낸 것인지.
  final bool pendingFromMe;

  /// 그 요청 줄이 사라지는 때(내 시계 ms).
  final int? pendingExpiresAt;

  /// 살아 있는 메시지가 하나도 없음(사라진 대화).
  bool get cleared => lastKind == null;

  @override
  String toString() => 'ChatSummary(…)';
}

/// 방의 메시지 하나.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.fromMe,
    required this.kind,
    required this.sortAt,
    required this.createdAt,
    required this.expiresAt,
    required this.ttl,
    required this.status,
    this.body,
    this.sendingSince,
    this.photo,
    this.renamedFrom,
    this.renamedTo,
  });

  /// 행 ID(다시 보내기·지우기에 씀).
  final String id;
  final bool fromMe;
  final String kind;

  /// 글(종류가 text 일 때).
  final String? body;

  /// 화면 순서·시각(내 시계 ms).
  final int sortAt;

  /// 이 기기에 저장한 때.
  final int createdAt;

  /// 내가 보낸 것을 마지막으로 보내기 시작한 때(처음 보낼 때·다시 보내기를 누를 때마다 새로). "30초 넘게
  /// sending 이면 실패 한 줄"은 이것으로 잰다. 받은 것은 null.
  final int? sendingSince;
  final int expiresAt;

  /// 사라지는 시간(초). 모르면 null.
  final int? ttl;
  final String status;

  /// 사진(종류가 photo 일 때, S7). 그 밖은 null.
  final ChatPhoto? photo;

  /// 상대 이름 바뀜 줄(종류가 renamed 일 때, S11a (제안)): 옛 이름·새 이름. 그 밖은 null.
  final String? renamedFrom;
  final String? renamedTo;

  @override
  String toString() => 'ChatMessage($id, $kind, $status, …)';
}

/// 말풍선이 사진을 그릴 때 필요한 것(S7). 사진 바이트는 담지 않는다(`PhotoService.open` 으로 그때그때 풂).
class ChatPhoto {
  const ChatPhoto({
    required this.width,
    required this.height,
    required this.ready,
  });

  final int width;
  final int height;

  /// 기기에 파일이 있어 열 수 있음. false 면 받기 전이거나 받을 수 없음(회색 상자).
  final bool ready;
}

/// 화면이 쓰는 API.
abstract interface class ChatService {
  /// 받기·보내기 상태·만료 sweep 으로 무엇이 바뀜.
  Stream<ChatChange> get changes;

  /// 화면이 남은 시간·흐림·시각을 잴 때 쓰는 시계(S6b). 엔진이 "살아 있음"을 가릴 때 쓰는 것과 **같은**
  /// 되감기 막기 시계라서, 화면과 엔진이 만료를 다르게 보는 일이 없다(제안).
  Clock get clock;

  /// 대화 목록(차단한 상대의 방은 뺌. 정렬: 살아 있는 메시지가 있는 방은 마지막 시각 늦은 순, 사라진 대화는 그 아래 방 만든 때 늦은 순).
  Future<List<ChatSummary>> chats();

  /// 방 하나의 요약(방 머리·더 보낼 수 없음·방 시간, S6b). 방이 없으면 null.
  Future<ChatSummary?> chat(String roomId);

  /// 방의 살아 있는 메시지(화면 순서).
  Future<List<ChatMessage>> messages(String roomId);

  /// 글 보내기.
  Future<SendResult> sendText(String roomId, String text);

  /// 다시 보내기.
  Future<SendResult> retry(String messageId);

  /// 모두에게서 지우기(내 메시지만).
  Future<DeleteResult> deleteForEveryone(String messageId);

  /// 방 시간 바꾸기 요청 보내기(S8).
  Future<TimerResult> requestTimer(String roomId, int to);

  /// 받은 요청 수락(보내는 순간 새 시간 적용).
  Future<TimerResult> acceptTimer(String roomId);

  /// 받은 요청 거절.
  Future<TimerResult> declineTimer(String roomId);

  /// 내 요청 취소.
  Future<TimerResult> cancelTimer(String roomId);

  /// 이 방에서 화면을 캡처했다고 상대에게 알린다(S9b, `screenshot`). 내 방에는 줄을 만들지 않는다.
  /// 더 보낼 수 없는 방은 [SendResult.recipientGone], 방이 없거나 차단한 상대·저장 실패는 [SendResult.unavailable].
  Future<SendResult> sendScreenshot(String roomId);
}

/// 실제 구현.
class StorageChatService implements ChatService {
  StorageChatService({
    required Storage storage,
    required EnvelopeStore store,
    required ProfileStore profile,
    required Future<void> Function() flush,
    required Stream<RoomChange> roomChanges,
    Stream<void>? expiryChanges,
  }) : _s = storage,
       _store = store,
       _profile = profile,
       _flush = flush {
    _subs.add(
      roomChanges.listen((c) {
        _emit(ChatChange(roomId: c.roomId, connected: c.connected));
        final lost = c.lostTimerReq;
        if (lost != null) {
          final f = _sendLostCancel(c.roomId, lost);
          _lostCancels.add(f);
          unawaited(f.whenComplete(() => _lostCancels.remove(f)));
        }
      }),
    );
    if (expiryChanges != null) {
      _subs.add(expiryChanges.listen((_) => _emit(const ChatChange())));
    }
  }

  final Storage _s;
  final EnvelopeStore _store;
  final ProfileStore _profile;
  final Future<void> Function() _flush;
  final List<StreamSubscription<Object?>> _subs = [];

  // 보내는 중인 "진 쪽 취소 신호"(시험이 끝나기를 기다릴 때·끝낼 때 기다림).
  final Set<Future<void>> _lostCancels = {};

  /// 시험용 걸쇠: 시간 바꾸기에서 첫 판단 뒤, 저장 트랜잭션을 시작하기 전에 부른다. 그 사이에 상대 신호를
  /// 받게 해 트랜잭션 안 다시 읽기(그사이 바뀌었으면 아무것도 바꾸지 않음)를 시험한다(S8 넓은 검정 3번).
  @visibleForTesting
  Future<void> Function()? debugBeforeTimerSave;

  /// 시험용: 보내는 중인 진 쪽 취소 신호가 모두 저장될 때까지 기다린다.
  @visibleForTesting
  Future<void> timerIdle() async {
    while (_lostCancels.isNotEmpty) {
      await Future.wait(List.of(_lostCancels));
    }
  }

  final StreamController<ChatChange> _changes =
      StreamController<ChatChange>.broadcast();

  void _emit(ChatChange c) {
    if (!_changes.isClosed) _changes.add(c);
  }

  @override
  Stream<ChatChange> get changes => _changes.stream;

  // 커밋 뒤 보내기(실패해도 보내기 담당이 다시 보냄).
  void _send() {
    unawaited(_flush().catchError((Object _) {}));
  }

  static String _newId() => b64uEncode(randomBytes(16));

  // ------------------------------------------------------------ 목록

  @override
  Clock get clock => _s.clock;

  @override
  Future<List<ChatSummary>> chats() async {
    final out = <ChatSummary>[];
    for (final r in await _s.rooms.list()) {
      // 차단한 상대의 방은 목록에서 숨긴다(S11a).
      if (await _s.contacts.isBlocked(r.contactId)) continue;
      final c = await _summary(r);
      if (c != null) out.add(c);
    }
    out.sort((a, b) {
      final la = a.lastSortAt;
      final lb = b.lastSortAt;
      if (la != null && lb != null) return lb.compareTo(la);
      if (la != null) return -1;
      if (lb != null) return 1;
      return b.roomCreated.compareTo(a.roomCreated);
    });
    return out;
  }

  @override
  Future<ChatSummary?> chat(String roomId) async {
    final r = await _s.rooms.get(roomId);
    return r == null ? null : _summary(r);
  }

  // 방 하나의 요약(목록 한 줄·방 머리가 함께 씀). 상대 연락처가 없으면 null.
  Future<ChatSummary?> _summary(Room r) async {
    final c = await _s.contacts.get(r.contactId);
    if (c == null) return null;
    _wipeToken(c);
    final last = await _s.messages.lastAlive(r.id);
    final first = await _s.messages.earliestAlive(r.id);
    final preview = last == null ? null : _preview(last);
    _wipeMessage(last);
    final p = r.pending;
    return ChatSummary(
      roomId: r.id,
      name: c.name,
      roomTtl: r.ttl,
      peerGone: r.peerGone,
      roomCreated: r.created,
      lastKind: last?.kind,
      preview: preview,
      lastSortAt: last?.sortAt,
      earliestExpiresAt: first?.expiresAt,
      earliestTtl: first?.ttl,
      pendingTo: p?.to,
      pendingFromMe: p?.fromMe ?? false,
      pendingExpiresAt: p?.expiresAt,
    );
  }

  // 글은 첫 줄 앞 80 코드 포인트. 그 밖 종류는 null(화면이 종류 이름을 보여 줌).
  static String? _preview(Message m) {
    if (m.kind != 'text') return null;
    final b = m.body;
    if (b == null) return null;
    final String text;
    try {
      text = utf8.decode(b);
    } on FormatException {
      return null;
    } finally {
      wipe(b);
    }
    final line = text.trim().split('\n').first.trim();
    final runes = line.runes;
    if (runes.length <= previewMaxCodePoints) return line;
    return String.fromCharCodes(runes.take(previewMaxCodePoints));
  }

  @override
  Future<List<ChatMessage>> messages(String roomId) async {
    final now = _s.nowMs();
    final out = <ChatMessage>[];
    for (final m in await _s.messages.listByRoom(roomId)) {
      if (m.expiresAt <= now) continue;
      String? body;
      ChatPhoto? photo;
      ({String from, String to})? renamed;
      final b = m.body;
      if (m.kind == 'photo') photo = _photoOf(m);
      if (b != null) {
        if (m.kind == 'text') {
          try {
            body = utf8.decode(b);
          } on FormatException {
            body = null;
          }
        } else if (m.kind == renamedKind) {
          renamed = decodeRenamed(b);
        }
        wipe(b);
      }
      // 읽지 못한 이름 바뀜 줄은 보이지 않는다(만료 때 지워짐).
      if (m.kind == renamedKind && renamed == null) continue;
      final k = m.photoKey;
      if (k != null) wipe(k);
      out.add(
        ChatMessage(
          id: m.id,
          fromMe: m.fromMe,
          kind: m.kind,
          body: body,
          sortAt: m.sortAt,
          createdAt: m.created,
          expiresAt: m.expiresAt,
          ttl: m.ttl,
          status: m.status,
          sendingSince: m.fromMe ? (m.sendStarted ?? m.created) : null,
          photo: photo,
          renamedFrom: renamed?.from,
          renamedTo: renamed?.to,
        ),
      );
    }
    return out;
  }

  // 사진 말풍선 정보: 메타(body)의 크기와, 파일이 있는지(받을 수 없음 상태면 false).
  ChatPhoto? _photoOf(Message m) {
    final meta = PhotoMeta.decode(m.body);
    if (meta == null) return null;
    final name = m.photoName;
    final file = name == null ? null : _s.mediaFile(name);
    final ready =
        m.status != photoUnavailableStatus && file != null && file.existsSync();
    return ChatPhoto(width: meta.width, height: meta.height, ready: ready);
  }

  // ------------------------------------------------------------ 보내기

  @override
  Future<SendResult> sendText(String roomId, String text) async {
    final body = text.trim();
    if (body.isEmpty) return SendResult.empty;
    if (body.runes.length > maxTextCodePoints) return SendResult.tooLong;
    final room = await _s.rooms.get(roomId);
    if (room == null) return SendResult.unavailable;
    final now = _s.nowMs();
    final payload = TextPayload(
      id: _newId(),
      at: now,
      ttl: room.ttl,
      ep: room.ep,
      body: body,
    );
    // 먼저 encode 해 본다: JSON 20KiB 를 넘으면(제어 문자가 많으면 4,000자도 넘을 수 있음) 아무것도 저장하지 않는다.
    try {
      payload.encode();
    } on CryptoFailure {
      return SendResult.tooLong;
    }
    if (room.peerGone) return SendResult.recipientGone;
    final expiresAt = now + room.ttl * 1000;
    final bytes = utf8.encode(body);
    final ok = await _encryptAndSave(
      room.contactId,
      payload,
      SendRequest(
        roomId: roomId,
        msgId: payload.id,
        ttl: room.ttl,
        expiresAt: expiresAt,
        message: MessageDraft(
          roomId: roomId,
          msgId: payload.id,
          fromMe: true,
          kind: 'text',
          expiresAt: expiresAt,
          status: MessageStatus.sending,
          body: bytes,
          ttl: room.ttl,
          sortAt: now,
        ),
      ),
    );
    wipe(bytes);
    if (!ok) return SendResult.unavailable;
    _emit(ChatChange(roomId: roomId));
    _send();
    return SendResult.queued;
  }

  @override
  Future<SendResult> retry(String messageId) async {
    final m = await _s.messages.get(messageId);
    if (m == null || !m.fromMe) {
      _wipeMessage(m);
      return SendResult.unavailable;
    }
    try {
      switch (m.status) {
        case MessageStatus.sending:
          if (await _s.outbox.hasMsgId(m.roomId, m.msgId)) {
            // 아직 outbox 에 있다: 기다림 없이 같은 바이트로 다시.
            await _s.outbox.resetRoom(m.roomId);
            await _s.messages.touchSendStarted(m.id);
            _emit(ChatChange(roomId: m.roomId));
            _send();
            return SendResult.queued;
          }
          return await _reencrypt(m);
        case MessageStatus.failed:
          return await _reencrypt(m);
        case MessageStatus.gone:
          return SendResult.recipientGone;
        default:
          return SendResult.unavailable;
      }
    } finally {
      _wipeMessage(m);
    }
  }

  // 실패한 글을 같은 ID·같은 글로 새로 암호화해 outbox 에(지금 방 ttl·ep, 새 ratchet 열쇠. 사진은 처음 ttl).
  // 읽은 뒤 그사이 보내기가 끝나 `sent` 가 됐거나 같은 글이 이미 outbox 에 다시 들어갔으면(다른 다시 보내기),
  // 저장 트랜잭션 안에서 알아채 모두 되돌리고 새로 보내지 않는다(S6a 넓은 검정 3번) — 이때는 이미 보냈거나
  // 보내는 중이므로 [SendResult.queued].
  Future<SendResult> _reencrypt(Message m) async {
    if ((m.kind != 'text' && m.kind != 'photo') || m.body == null) {
      return SendResult.unavailable;
    }
    final room = await _s.rooms.get(m.roomId);
    if (room == null) return SendResult.unavailable;
    if (room.peerGone) return SendResult.recipientGone;
    final now = _s.nowMs();
    // 다시 보낼 때의 ttl: 글은 지금 방 시간. 사진(S7)은 **처음 보낸 때의 ttl**(= 서버 blob 을 올린 ttl) 그대로 —
    // 그사이 방 시간이 바뀌었어도(S8) 받는 쪽 메시지가 서버 blob 보다 훨씬 오래 남아 회색 상자가 되거나(늘림),
    // 메시지가 사라진 뒤에도 서버에 blob 이 남지(줄임) 않게(S7 넓은 검정 8번).
    final ttl = m.kind == 'photo' && allowedMessageTtls.contains(m.ttl)
        ? m.ttl!
        : room.ttl;
    final Payload payload;
    if (m.kind == 'photo') {
      // 사진(S7): 같은 blob·열쇠·메타로 새로 암호화(서버 blob 은 그대로 있음).
      final meta = PhotoMeta.decode(m.body);
      final key = m.photoKey;
      if (meta == null || key == null) return SendResult.unavailable;
      payload = meta.payload(
        id: m.msgId,
        at: now,
        ttl: ttl,
        ep: room.ep,
        key: key,
      );
    } else {
      final String body;
      try {
        body = utf8.decode(m.body!);
      } on FormatException {
        return SendResult.unavailable;
      }
      payload = TextPayload(
        id: m.msgId,
        at: now,
        ttl: ttl,
        ep: room.ep,
        body: body,
      );
    }
    try {
      payload.encode();
    } on CryptoFailure {
      return SendResult.tooLong;
    }
    final resendExpires = now + ttl * 1000;
    var raced = false;
    // 내 쪽 만료는 늘리지 않는다: outbox 도 원래 만료를 넘지 않게.
    final outboxExpires = resendExpires < m.expiresAt
        ? resendExpires
        : m.expiresAt;
    final ok = await _encryptAndSave(
      room.contactId,
      payload,
      SendRequest(
        roomId: m.roomId,
        msgId: m.msgId,
        ttl: ttl,
        expiresAt: outboxExpires,
        extra: (txn) async {
          final cur = await _s.messages.sentByMsgId(m.roomId, m.msgId, ex: txn);
          final queuedAgain =
              cur != null &&
              cur.status == MessageStatus.sending &&
              await _s.outbox.hasMsgId(m.roomId, m.msgId, ex: txn);
          if (cur == null ||
              queuedAgain ||
              !await _s.messages.markResending(
                m.id,
                resendExpiresAt: resendExpires,
                ttl: ttl,
                ex: txn,
              )) {
            // 이미 나갔거나(sent) 다시 줄에 섰으면 할 일이 없다. 사라짐(gone) 등은 아래에서 그대로 실패.
            raced =
                cur != null &&
                (cur.status == MessageStatus.sent || queuedAgain);
            throw const StorageException('not_resendable');
          }
        },
      ),
    );
    if (raced) return SendResult.queued;
    if (!ok) return SendResult.unavailable;
    _emit(ChatChange(roomId: m.roomId));
    _send();
    return SendResult.queued;
  }

  // ------------------------------------------------------------ 지우기

  @override
  Future<DeleteResult> deleteForEveryone(String messageId) async {
    final m = await _s.messages.get(messageId);
    _wipeMessage(m);
    if (m == null || !m.fromMe) return DeleteResult.failed;
    final room = await _s.rooms.get(m.roomId);
    if (room == null) return DeleteResult.failed;
    Future<void> localDelete(DatabaseExecutor txn) async {
      await _s.messages.deleteByIds([m.id], ex: txn);
      await _s.outbox.deleteByMsgId(m.roomId, m.msgId, ex: txn);
    }

    final sent = !room.peerGone;
    if (sent) {
      final now = _s.nowMs();
      // 지우기 신호는 대상보다 먼저 서버에서 사라지면 안 된다: 대상 메시지의 ttl 을 그대로 쓴다. 지우기는 대상보다
      // 늦게 올라가므로 대상이 늦게 올라갔어도, 방 시간이 줄어든 뒤에도 늘 대상을 덮는다(S8 넓은 검정 2번).
      final ttl = deleteTtlFor(m.ttl);
      final payload = DeletePayload(
        id: _newId(),
        at: now,
        ttl: ttl,
        ep: room.ep,
        targets: [m.msgId],
      );
      final ok = await _encryptAndSave(
        room.contactId,
        payload,
        SendRequest(
          roomId: m.roomId,
          msgId: payload.id,
          ttl: ttl,
          expiresAt: now + ttl * 1000,
          extra: localDelete,
        ),
      );
      // 지우기 신호를 저장하지 못함(세션 없음·저장 오류): 로컬도 지우지 않는다(지운 줄 알지만 상대에게 남는 일 막기).
      if (!ok) return DeleteResult.failed;
    } else {
      // 더 보낼 수 없는 방: 내 기기에서만 지운다.
      try {
        await _s.db.transaction(localDelete);
      } catch (_) {
        return DeleteResult.failed;
      }
    }
    try {
      await _s.fileTrash.retry();
    } catch (_) {}
    _emit(ChatChange(roomId: m.roomId));
    if (sent) _send();
    return sent ? DeleteResult.everyone : DeleteResult.thisDeviceOnly;
  }

  // ------------------------------------------------------------ 방 시간(S8)

  @override
  Future<TimerResult> requestTimer(String roomId, int to) {
    final req = _newId();
    return _timerAction(
      roomId,
      (r, now) => requestChange(r, to: to, req: req, nowMs: now),
    );
  }

  @override
  Future<TimerResult> acceptTimer(String roomId) =>
      _timerAction(roomId, (r, now) => acceptChange(r, nowMs: now));

  @override
  Future<TimerResult> declineTimer(String roomId) =>
      _timerAction(roomId, (r, now) => declineChange(r, nowMs: now));

  @override
  Future<TimerResult> cancelTimer(String roomId) =>
      _timerAction(roomId, (r, now) => cancelChange(r, nowMs: now));

  static TimerResult _refused(TimerRefusal r) => switch (r) {
    TimerRefusal.busy => TimerResult.busy,
    TimerRefusal.same || TimerRefusal.badValue => TimerResult.same,
    TimerRefusal.noRequest => TimerResult.noRequest,
  };

  // 상태 기계로 한 걸음 → 신호를 암호화·저장. 저장 트랜잭션 안에서 방을 다시 읽어 같은 신호가 나올 때만 새
  // 상태를 쓴다(그사이 상대 취소·수락이 도착했으면 모두 되돌리고 그 이유를 돌려줌).
  Future<TimerResult> _timerAction(
    String roomId,
    TimerStep Function(TimerRoom room, int nowMs) step,
  ) async {
    final Room? room;
    try {
      room = await _s.rooms.get(roomId);
    } catch (_) {
      return TimerResult.unavailable;
    }
    if (room == null) return TimerResult.unavailable;
    final now = _s.nowMs();
    final first = step(timerRoomOf(room), now);
    if (!first.ok) return _refused(first.refusal!);
    if (room.peerGone) return TimerResult.recipientGone;
    final out = first.out!;
    // 요청 봉투의 id = 요청 ID: 서버에 올라간 때 보내기 담당이 이 id 로 내 요청을 찾아 만료를 늘린다(S8 넓은 검정 1번).
    final payload = timerPayload(
      out,
      id: out.signal == TimerSignal.request ? out.req : _newId(),
      at: now,
    );
    final hook = debugBeforeTimerSave;
    if (hook != null) await hook();
    TimerResult? raced;
    final ok = await _encryptAndSave(
      room.contactId,
      payload,
      SendRequest(
        roomId: roomId,
        msgId: payload.id,
        ttl: out.envelopeTtl,
        expiresAt: now + out.envelopeTtl * 1000,
        extra: (txn) async {
          final cur = await _s.rooms.get(roomId, ex: txn);
          if (cur == null) {
            raced = TimerResult.unavailable;
            throw const StorageException('timer_raced');
          }
          if (cur.peerGone) {
            raced = TimerResult.recipientGone;
            throw const StorageException('timer_raced');
          }
          final before = timerRoomOf(cur);
          // 잠금을 기다린 사이 시간이 흘렀을 수 있으므로 새 시각으로 다시 판단한다(S8 넓은 검정 9번). 보낼 신호는
          // 같아야 한다(요청 ID·값·판).
          final again = step(before, _s.nowMs());
          if (!again.ok || again.out != out) {
            raced = again.ok ? TimerResult.noRequest : _refused(again.refusal!);
            throw const StorageException('timer_raced');
          }
          await writeTimerRoom(_s, txn, roomId, before, again.room);
        },
      ),
    );
    final r = raced;
    if (r != null) return r;
    if (!ok) return TimerResult.unavailable;
    _emit(ChatChange(roomId: roomId));
    _send();
    return TimerResult.queued;
  }

  // ------------------------------------------------------------ 캡처 알림(S9b)

  @override
  Future<SendResult> sendScreenshot(String roomId) async {
    final Room? room;
    final Contact? contact;
    try {
      room = await _s.rooms.get(roomId);
      contact = room == null ? null : await _s.contacts.get(room.contactId);
    } catch (_) {
      return SendResult.unavailable;
    }
    if (room == null || contact == null) return SendResult.unavailable;
    _wipeToken(contact);
    if (room.peerGone) return SendResult.recipientGone;
    // 차단한 상대에게는 아무것도 보내지 않는다(S11 차단 열).
    if (contact.blocked) return SendResult.unavailable;
    final now = _s.nowMs();
    final payload = ScreenshotPayload(
      id: _newId(),
      at: now,
      ttl: room.ttl,
      ep: room.ep,
    );
    var refused = SendResult.unavailable;
    final ok = await _encryptAndSave(
      room.contactId,
      payload,
      SendRequest(
        roomId: roomId,
        msgId: payload.id,
        ttl: room.ttl,
        expiresAt: now + room.ttl * 1000,
        // 메시지 행 없음: 보낸 쪽 방에는 줄이 없다(디자인은 받은 쪽만 보임, 제안).
        // 저장 트랜잭션 안에서 다시 확인한다(그사이 404·차단이 들어왔으면 아무것도 저장하지 않음).
        extra: (txn) async {
          final cur = await _s.rooms.get(roomId, ex: txn);
          if (cur == null) {
            throw const StorageException('screenshot_raced');
          }
          if (cur.peerGone) {
            refused = SendResult.recipientGone;
            throw const StorageException('screenshot_raced');
          }
          if (await _s.contacts.isBlocked(cur.contactId, ex: txn)) {
            throw const StorageException('screenshot_raced');
          }
        },
      ),
    );
    if (!ok) return refused;
    _send();
    return SendResult.queued;
  }

  // 동시 요청에서 진 내 요청 [req] 에 취소 신호를 보낸다(받기 저장이 이미 상대 요청으로 바꿔 두었으므로 상태는
  // 그대로). 실패해도 다른 일을 막지 않는다(이긴 쪽에서 맞지 않는 취소는 무시되므로 늦어도 해가 없음).
  Future<void> _sendLostCancel(String roomId, String req) async {
    try {
      final room = await _s.rooms.get(roomId);
      if (room == null || room.peerGone) return;
      final now = _s.nowMs();
      final payload = TimerCancelPayload(
        id: _newId(),
        at: now,
        ttl: room.ttl,
        ep: room.ep,
        req: req,
      );
      final ok = await _encryptAndSave(
        room.contactId,
        payload,
        SendRequest(
          roomId: roomId,
          msgId: payload.id,
          ttl: room.ttl,
          expiresAt: now + room.ttl * 1000,
        ),
      );
      if (ok) _send();
    } catch (_) {}
  }

  // ------------------------------------------------------------ 도우미

  // 세션을 골라 암호화·저장(한 트랜잭션). 성공하면 true. 실패는 아무것도 저장되지 않는다.
  Future<bool> _encryptAndSave(
    String contactId,
    Payload payload,
    SendRequest request,
  ) async {
    final contact = await _s.contacts.get(contactId);
    if (contact == null) return false;
    _wipeToken(contact);
    final keys = await _profile.loadKeys();
    if (keys == null) return false;
    try {
      await _store.encryptAndSave(
        contact: contact,
        me: keys,
        payload: payload,
        request: request,
      );
      return true;
    } catch (_) {
      // 세션 없음·판 충돌·저장 오류 등(내용은 남기지 않음).
      return false;
    } finally {
      keys.destroy();
    }
  }

  static void _wipeToken(Contact c) {
    final t = c.deliveryToken;
    if (t != null) wipe(t);
  }

  static void _wipeMessage(Message? m) {
    final b = m?.body;
    if (b != null) wipe(b);
    final k = m?.photoKey;
    if (k != null) wipe(k);
  }

  /// 끝내기. 보내는 중인 진 쪽 취소 신호는 저장이 끝날 때까지 기다린다(S8 넓은 검정 5번 — 앱을 끝낼 때 버리지
  /// 않게).
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await timerIdle();
    } catch (_) {}
    await _changes.close();
  }
}
