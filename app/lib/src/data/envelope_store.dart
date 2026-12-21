// 보내기·받기 저장(PROTOCOL 11장). 세션 상태와 봉투·메시지를 **한 트랜잭션**으로 저장한다.
//
// 왜 한 트랜잭션인가: ratchet 은 메시지마다 열쇠(mk)를 한 번만 쓴다. 새 세션 상태를 저장하지
// 못했는데 봉투가 나가면, 다음에 옛 상태로 같은 mk 를 다시 써서 다른 내용을 암호화하게 된다
// (6.3). 그래서
// - 보내기: 새 세션 상태 + outbox 봉투 + 보낸 메시지를 한 번에 저장하고, **커밋된 뒤에만** 봉투
//   바이트를 돌려준다(S6 은 그 바이트만 보낸다). 다시 보내기는 outbox 의 바이트를 그대로 쓴다.
// - 받기: 메시지 + 새 세션 상태 + 처리한 봉투 ID(+ 새 세션이면 opk "사용됨"·비밀 열쇠 지우기,
//   재연결이면 옛 세션 받기 전용)를 한 번에 저장한다.
// 한 상대의 일은 `Storage.peerLocks` 로 한 줄로 세우고, 세션 쓰기는 `ver` 를 확인한다(13장).

import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:sqflite/sqflite.dart';

import '../crypto/identity.dart';
import '../crypto/payload.dart';
import '../crypto/session.dart';
import 'repos/contact_repo.dart';
import 'repos/message_repo.dart';
import 'repos/outbox_repo.dart';
import 'repos/session_repo.dart';
import 'storage.dart';

/// 보낼 봉투의 겉 정보(봉투 바이트는 암호화 결과에서 온다).
class SendRequest {
  const SendRequest({
    required this.roomId,
    required this.msgId,
    required this.ttl,
    required this.expiresAt,
    this.message,
    this.extra,
  });

  final String roomId;
  final String msgId;
  final int ttl;
  final int expiresAt;

  /// 방에 보일 내 메시지 행(없으면 화면에 안 보이는 제어 메시지).
  final MessageDraft? message;

  /// 같은 트랜잭션에서 함께 할 일(S6a: 다시 보내기의 상태 바꾸기, 모두에게서 지우기의 로컬 삭제).
  /// 실패하면 세션 상태·outbox 도 함께 되돌려진다.
  final Future<void> Function(Transaction txn)? extra;
}

/// 커밋된 보내기. [body] 를 서버로 보낸다.
class SentEnvelope {
  const SentEnvelope({
    required this.body,
    required this.outboxId,
    required this.messageId,
    required this.sessionId,
  });

  final Uint8List body;
  final String outboxId;
  final String? messageId;
  final String sessionId;
}

/// type 0x02 로 새로 생긴 세션(R 쪽, `receivePrekey` 의 isNewSession).
class NewPrekeySession {
  const NewPrekeySession({
    required this.session,
    required this.opkId,
    required this.usedBySignPub,
    required this.usedEk,
    this.contactId,
    this.newContact,
    this.roomTtl,
    this.reconnect = false,
  }) : assert((contactId == null) != (newContact == null));

  final Session session;
  final Uint8List opkId;
  final Uint8List usedBySignPub;
  final Uint8List usedEk;

  /// 이미 친구면 그 id(재연결·동시 연결).
  final String? contactId;

  /// 새 친구면 넣을 행.
  final ContactDraft? newContact;

  /// 방이 없을 때 만들 방 시간(hello 의 ttl).
  final int? roomTtl;

  /// 재연결이면 그 상대의 다른 보내기 후보를 모두 받기 전용으로 돌린다(7장).
  final bool reconnect;
}

/// 받기 저장 안에서 쓸 수 있는 값(추가 일 [ReceiveExtra] 에 넘김).
class ReceiveContext {
  const ReceiveContext({
    required this.contactId,
    required this.roomId,
    required this.sessionId,
  });

  final String contactId;
  final String? roomId;
  final String sessionId;
}

/// 받기 트랜잭션 안에서 함께 할 일(방 시간 바꾸기, 메시지 지우기 등 — S6).
typedef ReceiveExtra =
    Future<void> Function(Transaction txn, ReceiveContext ctx);

/// 받기 저장 결과.
class ReceivedSave {
  const ReceivedSave({
    required this.contactId,
    required this.roomId,
    required this.sessionId,
    required this.messageId,
    required this.blocked,
  });

  final String contactId;
  final String? roomId;
  final String sessionId;
  final String? messageId;

  /// 차단한 상대여서 메시지를 저장하지 않았는지.
  final bool blocked;
}

class EnvelopeStore {
  EnvelopeStore(this._s);

  final Storage _s;

  /// 상대 [lockKey] 의 일을 한 줄로 돌린다(세션을 읽고-바꾸고-쓰는 모든 일은 이 안에서).
  ///
  /// 주의: 잠금은 다시 들어갈 수 없다. 이 안에서 같은 상대 잠금을 잡는 일 —
  /// [encryptAndSave]·[saveStartedSession]·만료 엔진 `sweep()`(건너뛴 열쇠 정리가 상대 잠금을
  /// 잡음) — 을 **기다리면 영원히 멈춘다**.
  Future<T> withPeerLock<T>(String lockKey, Future<T> Function() task) =>
      _s.peerLocks.run(lockKey, task);

  // ------------------------------------------------------------ 보내기

  /// 보내기 저장(PROTOCOL 11장 보내기 1): `sessionSend` 가 돌려준 새 세션 상태·outbox 봉투·
  /// 보낸 메시지를 한 트랜잭션으로 저장한다. [read] 는 암호화에 쓴 세션(읽은 판 포함).
  /// 판이 바뀌었으면 [StaleSessionException], 그 밖의 실패도 예외 — 어느 쪽이든 아무것도
  /// 저장되지 않고 봉투 바이트도 돌려주지 않는다(그 봉투는 보내면 안 됨).
  ///
  /// 앱 코드는 [encryptAndSave] 만 쓴다(잠금·세션 고르기·암호화를 함께 함). 이 함수를 따로 부르면
  /// 커밋 전 봉투 바이트를 이미 손에 쥔 상태가 되므로 테스트에서만 쓴다(S3 넓은 검정 13번).
  @visibleForTesting
  Future<SentEnvelope> saveSentEnvelope({
    required StoredSession read,
    required SessionSendResult sent,
    required SendRequest request,
  }) async {
    late String outboxId;
    String? messageId;
    await _s.db.transaction((txn) async {
      await _s.sessions.updateState(
        txn,
        id: read.id,
        expectedVer: read.ver,
        session: sent.session,
      );
      outboxId = await _s.outbox.insert(_outboxDraft(request, sent), ex: txn);
      final m = request.message;
      if (m != null) messageId = await _s.messages.insert(m, ex: txn);
      final extra = request.extra;
      if (extra != null) await extra(txn);
    });
    return SentEnvelope(
      body: Uint8List.fromList(sent.body),
      outboxId: outboxId,
      messageId: messageId,
      sessionId: read.id,
    );
  }

  OutboxDraft _outboxDraft(SendRequest r, SessionSendResult sent) =>
      OutboxDraft(
        roomId: r.roomId,
        msgId: r.msgId,
        envelope: sent.body,
        ttl: r.ttl,
        expiresAt: r.expiresAt,
      );

  /// 상대 잠금 안에서: 보낼 세션 고르기(보내기 후보만) → `sessionSend`([me] 로 [payload] 를
  /// 암호화·봉인) → 저장. **커밋된 뒤에만** 봉투를 돌려준다 — 암호화를 이 함수 안에서 하므로
  /// 부르는 쪽은 커밋 전 봉투 바이트를 볼 길이 없다. 세션이 없으면 [StorageException]('no_session').
  Future<SentEnvelope> encryptAndSave({
    required Contact contact,
    required IdentityKeys me,
    required Payload payload,
    required SendRequest request,
  }) => withPeerLock(contact.lockKey, () async {
    final chosen = await _s.sessions.chooseForSend(contact.id);
    if (chosen == null) throw const StorageException('no_session');
    SessionSendResult? sent;
    try {
      sent = await sessionSend(
        session: chosen.session,
        me: me,
        payload: payload,
        nowMs: _s.nowMs(),
      );
      return await saveSentEnvelope(read: chosen, sent: sent, request: request);
    } finally {
      // 저장했든 못 했든 메모리의 상태 복사본은 0으로 덮는다(최선 노력).
      chosen.session.ratchet.destroy();
      sent?.session.ratchet.destroy();
    }
  });

  /// I 쪽 시작 저장: `startSession` 결과(새 세션 + hello 봉투)를 친구·방(없으면)과 함께 저장한다.
  /// [reconnect] 면 그 상대의 옛 보내기 후보를 같은 트랜잭션에서 받기 전용으로 돌린다(7장).
  /// [request] 의 roomId 는 무시하고 이 함수가 정한 방을 쓴다. [extra] 는 같은 트랜잭션에서 함께 할 일
  /// (S5: 동시 연결 때 방 시간 맞추기).
  /// 상대 잠금을 **이 함수가 잡는다**(같은 상대의 보내기와 겹치지 않게). 그러니 [withPeerLock]
  /// 안에서 부르지 않는다.
  Future<({SentEnvelope sent, String contactId, String roomId})>
  saveStartedSession({
    required SessionSendResult started,
    required SendRequest Function(String roomId) request,
    required int roomTtl,
    String? contactId,
    ContactDraft? newContact,
    bool reconnect = false,
    ReceiveExtra? extra,
  }) async {
    if ((contactId == null) == (newContact == null)) {
      throw ArgumentError('contactId 또는 newContact 하나만');
    }
    final String lockKey;
    if (newContact != null) {
      lockKey = peerLockKey(newContact.deviceId);
    } else {
      final c = await _s.contacts.get(contactId!);
      if (c == null) throw const StorageException('no_contact');
      lockKey = c.lockKey;
    }
    return withPeerLock(
      lockKey,
      () => _saveStarted(
        started: started,
        request: request,
        roomTtl: roomTtl,
        contactId: contactId,
        newContact: newContact,
        reconnect: reconnect,
        extra: extra,
      ),
    );
  }

  Future<({SentEnvelope sent, String contactId, String roomId})> _saveStarted({
    required SessionSendResult started,
    required SendRequest Function(String roomId) request,
    required int roomTtl,
    required String? contactId,
    required ContactDraft? newContact,
    required bool reconnect,
    ReceiveExtra? extra,
  }) async {
    late String cid;
    late String roomId;
    late String sessionId;
    late String outboxId;
    String? messageId;
    await _s.db.transaction((txn) async {
      cid = contactId ?? await _s.contacts.insert(newContact!, ex: txn);
      roomId =
          (await _s.rooms.byContact(cid, ex: txn))?.id ??
          await _s.rooms.insert(cid, roomTtl, ex: txn);
      sessionId = await _s.sessions.insert(
        txn,
        contactId: cid,
        session: started.session,
        retireOthers: reconnect,
      );
      final r = request(roomId);
      final fixed = SendRequest(
        roomId: roomId,
        msgId: r.msgId,
        ttl: r.ttl,
        expiresAt: r.expiresAt,
        message: r.message,
      );
      outboxId = await _s.outbox.insert(_outboxDraft(fixed, started), ex: txn);
      final m = r.message;
      if (m != null) messageId = await _s.messages.insert(m, ex: txn);
      if (extra != null) {
        await extra(
          txn,
          ReceiveContext(contactId: cid, roomId: roomId, sessionId: sessionId),
        );
      }
    });
    return (
      sent: SentEnvelope(
        body: Uint8List.fromList(started.body),
        outboxId: outboxId,
        messageId: messageId,
        sessionId: sessionId,
      ),
      contactId: cid,
      roomId: roomId,
    );
  }

  // ------------------------------------------------------------ 받기

  /// 받기 저장(PROTOCOL 11장 받기 3). 상대 잠금 안에서 부른다([withPeerLock]).
  ///
  /// 둘 중 하나:
  /// - 있는 세션으로 연 봉투: [read](연 세션과 판) + [newState](복호화 뒤 세션).
  /// - 새 세션(type 0x02 처음): [created]. opk 를 "사용됨"으로·비밀 열쇠를 지우고, 친구·방이
  ///   없으면 만들고, 재연결이면 옛 세션을 받기 전용으로 돌린다.
  ///
  /// [message] 는 방 id 를 받아 메시지 행을 만든다(없으면 메시지 없음). 차단한 상대면 메시지와
  /// [extra] 없이 세션 상태와 처리한 봉투 ID 만 저장한다. 메시지가 저장하는 순간 이미 만료됐으면
  /// 메시지만 빼고 저장한다(messageId == null).
  /// 모두 한 트랜잭션이다. 실패하면 아무것도 저장되지 않는다(봉투는 ack 하지 않음).
  Future<ReceivedSave> saveReceivedEnvelope({
    required String envelopeId,
    required int envelopeExpiresAt,
    StoredSession? read,
    Session? newState,
    NewPrekeySession? created,
    MessageDraft Function(String roomId)? message,
    ReceiveExtra? extra,
  }) async {
    if ((read == null) == (created == null) ||
        (read != null && newState == null)) {
      throw ArgumentError('read+newState 또는 created 하나만');
    }
    late String contactId;
    String? roomId;
    late String sessionId;
    String? messageId;
    var blocked = false;
    await _s.db.transaction((txn) async {
      if (read != null) {
        contactId = read.contactId;
        sessionId = read.id;
        await _s.sessions.updateState(
          txn,
          id: read.id,
          expectedVer: read.ver,
          session: newState!,
        );
        roomId = (await _s.rooms.byContact(contactId, ex: txn))?.id;
      } else {
        final c = created!;
        contactId =
            c.contactId ?? await _s.contacts.insert(c.newContact!, ex: txn);
        roomId = (await _s.rooms.byContact(contactId, ex: txn))?.id;
        if (roomId == null) {
          final ttl = c.roomTtl;
          if (ttl == null) throw const StorageException('no_room_ttl');
          roomId = await _s.rooms.insert(contactId, ttl, ex: txn);
        }
        sessionId = await _s.sessions.insert(
          txn,
          contactId: contactId,
          session: c.session,
          retireOthers: c.reconnect,
        );
        await _s.opks.markUsed(
          txn,
          opkId: c.opkId,
          usedBySignPub: c.usedBySignPub,
          usedEk: c.usedEk,
          sessionId: sessionId,
        );
      }
      await _s.processed.add(envelopeId, envelopeExpiresAt, ex: txn);
      blocked = await _s.contacts.isBlocked(contactId, ex: txn);
      if (blocked) return;
      final rid = roomId;
      if (message != null) {
        if (rid == null) throw const StorageException('no_room');
        try {
          messageId = await _s.messages.insert(message(rid), ex: txn);
        } on StorageException catch (e) {
          // 처리하는 사이에 만료가 지났다(서버 만료 직전에 받음 등): 다시 해도 같으므로 메시지 없이 세션
          // 상태·처리한 ID 만 저장하고 ack 한다(흔적 없음, S6a 넓은 검정 14번). insert 는 쓰기 전에 검사한다.
          if (e.kind != 'already_expired') rethrow;
        }
      }
      if (extra != null) {
        await extra(
          txn,
          ReceiveContext(
            contactId: contactId,
            roomId: rid,
            sessionId: sessionId,
          ),
        );
      }
    });
    return ReceivedSave(
      contactId: contactId,
      roomId: roomId,
      sessionId: sessionId,
      messageId: messageId,
      blocked: blocked,
    );
  }

  // ------------------------------------------------------------ 만료 엔진용

  /// 7일 지난 건너뛴 열쇠를 세션에서 뺀다(상대 잠금 안에서, `ver` 확인). 정리 때(`prune_at`)가 된
  /// 세션만 푼다. 정리한 세션 수.
  Future<int> pruneSkippedKeys(int nowMs) async {
    var changed = 0;
    for (final e in await _s.sessions.dueForPrune(nowMs)) {
      final did = await withPeerLock(e.lockKey, () async {
        final stored = await _s.sessions.load(e.id);
        if (stored == null) {
          // 되살리지 못한 세션은 정리할 수 없다. 정리 시각을 지워 타이머가 계속 깨지 않게.
          await _s.sessions.setPruneAt(e.id, null);
          return false;
        }
        final pruned = pruneSessionSkipped(stored.session, nowMs);
        if (pruned == null) {
          // 정리할 것이 없다: 정리 시각만 바로잡는다(상태는 그대로).
          await _s.sessions.setPruneAt(e.id, skippedPruneAt(stored.session));
          stored.session.ratchet.destroy();
          return false;
        }
        try {
          await _s.db.transaction(
            (txn) => _s.sessions.updateState(
              txn,
              id: stored.id,
              expectedVer: stored.ver,
              session: pruned,
            ),
          );
          return true;
        } on StaleSessionException {
          return false;
        } finally {
          stored.session.ratchet.destroy();
          pruned.ratchet.destroy();
        }
      });
      if (did) changed++;
    }
    return changed;
  }
}
