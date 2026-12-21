// 받기 처리(PROTOCOL 7장·11장 받기, S5). S6~S11 이 payload 종류별 처리를 넓힌다.
//
// 한 번의 가져오기 = `fetchAllEnvelopes`(more 로 페이지 넘김)로 받은 봉투를 하나씩 처리하고 ack 를 모아
// 보낸다. 봉투마다:
//   1. 처리한 봉투 ID 목록에 있으면 ack 만.
//   2. 봉인 풀기·해석 실패 → 버리고 ack.
//   3. type 0x02 → 언제나 `receivePrekey`(같은 시작의 둘째 이후 봉투도 opk 기록의 세션을 넘겨서).
//      새 세션이면 hello 로 친구 관계를 판정(classifyHello): 새 친구 / 재연결 / 동시 연결 / 신분 불일치.
//   4. type 0x01 → 보낸 이의 세션으로 `sessionReceive`. 세션이 없으면 버리고 ack.
//   5. `too_early`(hello 보다 먼저 온 같은 시작의 뒷 메시지)는 저장·ack 하지 않고 모아 두었다가, **같은 가져오기
//      안에서** hello 로 새 세션이 생길 때마다 그 자리에서 다시 처리한다(새 세션 하나당 한 번씩). 끝까지
//      `too_early` 면 ack 하지 않는다(다음 가져오기에 다시 옴).
//      단, 카드 하나로 편지함을 막지 못하게 남기는 것을 좁힌다(S5 넓은 검정 2번, PROTOCOL 7장 2):
//      서버가 받은 지 [tooEarlyWindow] 가 지났거나, 같은 opk 로 [maxTooEarlyPerOpk] 통, 한 가져오기에
//      [maxTooEarlyPerFetch] 통을 넘으면 버리고 ack 한다.
//   6. 그 밖의 실패는 버리고 ack. 저장 실패(DB 오류)는 ack 하지 않는다(다음에 다시).
// 저장은 상대 잠금 안에서 한 트랜잭션(EnvelopeStore.saveReceivedEnvelope). 오류 내용·봉투는 로그에 남기지 않는다.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../crypto/b64u.dart';
import '../crypto/bytes.dart';
import '../crypto/crypto_failure.dart';
import '../crypto/envelope.dart';
import '../crypto/identity.dart';
import '../crypto/payload.dart';
import '../crypto/session.dart';
import '../data/envelope_store.dart';
import '../data/repos/contact_repo.dart';
import '../data/repos/message_repo.dart';
import '../data/repos/session_repo.dart';
import '../data/storage.dart';
import 'api_client.dart';

/// 방이 바뀌었다는 알림(대화 목록 다시 그리기, 화면 4 의 QR 이 쓰였을 때 그 방으로 가기).
class RoomChange {
  const RoomChange({required this.roomId, this.opkId, this.connected = false});

  final String roomId;

  /// 새 연결이면 그 연결에 쓰인 내 opk ID(b64u). 화면 4 가 지금 보이는 QR 과 비교한다.
  final String? opkId;

  /// 새 연결(새 친구·재연결·동시 연결)인지.
  final bool connected;

  @override
  String toString() => 'RoomChange(…)';
}

/// `too_early` 봉투를 남겨 두는 최대 시간(서버가 받은 시각부터). hello 는 같은 시작의 앞 봉투라 보통 몇 초,
/// 늦어도 몇 분 안에 서버에 있다. 이보다 오래 hello 가 없으면 다시 와도 소용없다고 보고 버린다.
const Duration tooEarlyWindow = Duration(minutes: 10);

/// 같은 opk(같은 시작)로 남겨 두는 `too_early` 봉투 수 상한. 넘는 것은 버리고 ack.
const int maxTooEarlyPerOpk = 20;

/// 한 가져오기에서 남겨 두는 `too_early` 봉투 수 상한. 넘는 것은 버리고 ack.
const int maxTooEarlyPerFetch = 50;

/// 한 가져오기 동안 `too_early` 로 남긴 봉투(부르는 쪽이 가져오기 하나에 하나씩 만듦).
class TooEarlyQueue {
  final List<FetchedEnvelope> _items = [];
  final Map<String, String> _opkOf = {};

  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  List<FetchedEnvelope> snapshot() => List.of(_items);
  bool contains(FetchedEnvelope e) => _opkOf.containsKey(e.id);

  /// 남길 수 있으면 넣고 true. 상한을 넘으면 넣지 않고 false(부르는 쪽이 버리고 ack).
  bool tryAdd(FetchedEnvelope e, String opkKey) {
    if (contains(e)) return true;
    if (_items.length >= maxTooEarlyPerFetch) return false;
    var same = 0;
    for (final k in _opkOf.values) {
      if (k == opkKey) same++;
    }
    if (same >= maxTooEarlyPerOpk) return false;
    _items.add(e);
    _opkOf[e.id] = opkKey;
    return true;
  }

  void remove(FetchedEnvelope e) {
    _items.removeWhere((x) => x.id == e.id);
    _opkOf.remove(e.id);
  }
}

enum _Outcome { ack, keep, failed, saved, connected }

class _Result {
  const _Result(this.outcome, [this.change, this.opkKey]);
  final _Outcome outcome;
  final RoomChange? change;

  /// keep(`too_early`)일 때 그 시작의 opk ID(b64u). 상한을 셀 때 쓴다.
  final String? opkKey;
}

class EnvelopeReceiver {
  EnvelopeReceiver({
    required Storage storage,
    required EnvelopeStore store,
    required int Function() offsetMs,
    required void Function(RoomChange) onChange,
  }) : _s = storage,
       _store = store,
       _offsetMs = offsetMs,
       _onChange = onChange;

  final Storage _s;
  final EnvelopeStore _store;
  final int Function() _offsetMs;
  final void Function(RoomChange) _onChange;

  /// 한 번의 가져오기: 모든 페이지를 처리하고 ack 를 보낸다. 받은 봉투 수.
  Future<int> fetchOnce(ApiClient api, DeviceAuth auth) async {
    final deferred = TooEarlyQueue();
    final pendingAcks = <String>[];
    Future<void> sendAcks() async {
      while (pendingAcks.isNotEmpty) {
        final n = pendingAcks.length > maxAckIds
            ? maxAckIds
            : pendingAcks.length;
        final chunk = pendingAcks.sublist(0, n);
        await api.ack(auth, chunk);
        pendingAcks.removeRange(0, n);
      }
    }

    final total = await fetchAllEnvelopes(api, auth, (page) async {
      pendingAcks.addAll(await processPage(page, auth.keys, deferred));
      await sendAcks();
    });
    await sendAcks();
    return total;
  }

  /// 한 페이지를 처리하고 ack 할 ID 를 돌려준다. [deferred] 는 같은 가져오기 동안 `too_early` 로 남긴 봉투
  /// (부르는 쪽이 가져오기 하나에 하나씩 만들어 넘김).
  Future<List<String>> processPage(
    List<FetchedEnvelope> page,
    IdentityKeys me,
    TooEarlyQueue deferred,
  ) async {
    final acks = <String>[];
    for (final e in page) {
      final r = await _process(e, me);
      _apply(e, r, acks, deferred);
      if (r.outcome == _Outcome.connected && deferred.isNotEmpty) {
        // 새 세션이 생겼다: 모아 둔 봉투를 한 번씩 다시(이 안에서 또 새 세션이 생겨도 다시 돌지 않음).
        for (final d in deferred.snapshot()) {
          final r2 = await _process(d, me);
          if (r2.outcome == _Outcome.keep) continue;
          deferred.remove(d);
          _apply(d, r2, acks, null);
        }
      }
    }
    return acks;
  }

  void _apply(
    FetchedEnvelope e,
    _Result r,
    List<String> acks,
    TooEarlyQueue? deferred,
  ) {
    switch (r.outcome) {
      case _Outcome.ack:
      case _Outcome.saved:
      case _Outcome.connected:
        acks.add(e.id);
      case _Outcome.keep:
        // 상한을 넘으면 남기지 않고 버린다(ack). 다시 처리 중(deferred == null)이면 이미 목록에 있다.
        if (deferred != null && !deferred.tryAdd(e, r.opkKey ?? '')) {
          acks.add(e.id);
        }
      case _Outcome.failed:
        break;
    }
    final c = r.change;
    if (c != null) _onChange(c);
  }

  Future<_Result> _process(FetchedEnvelope e, IdentityKeys me) async {
    try {
      if (await _s.processed.contains(e.id)) return const _Result(_Outcome.ack);
    } catch (_) {
      return const _Result(_Outcome.failed);
    }
    final Inner inner;
    try {
      inner = await openEnvelope(e.body, me);
    } on CryptoFailure {
      return const _Result(_Outcome.ack);
    } catch (_) {
      return const _Result(_Outcome.ack);
    }
    // 봉투 ttl(서버가 정한 만료 − 받은 시각)은 세 값 중 하나여야 하고 payload ttl 과 같아야 한다(8장).
    final lifeMs = e.expiresAt - e.serverTs;
    if (lifeMs % 1000 != 0 || !allowedTtls.contains(lifeMs ~/ 1000)) {
      return const _Result(_Outcome.ack);
    }
    final lockKey = peerLockKey(inner.senderId);
    try {
      return await _store.withPeerLock(
        lockKey,
        () => inner.prekey != null ? _prekey(e, inner, me) : _normal(e, inner),
      );
    } on CryptoFailure catch (f) {
      if (!f.retryLater) return const _Result(_Outcome.ack);
      // 서버가 받은 지 오래됐는데 아직 hello 가 없으면 남기지 않는다(편지함 막기 방어).
      if (_s.nowMs() - _localMs(e) > tooEarlyWindow.inMilliseconds) {
        return const _Result(_Outcome.ack);
      }
      final p = inner.prekey;
      return _Result(_Outcome.keep, null, p == null ? '' : b64uEncode(p.opkId));
    } on StaleSessionException {
      return const _Result(_Outcome.failed);
    } on StorageException catch (s) {
      // 'opk_used' 등 규칙 위반은 다시 해도 같다 → 버림. 그 밖은 다음에 다시.
      return s.kind == 'opk_used'
          ? const _Result(_Outcome.ack)
          : const _Result(_Outcome.failed);
    } on DatabaseException {
      return const _Result(_Outcome.failed);
    }
  }

  int _envTtl(FetchedEnvelope e) => (e.expiresAt - e.serverTs) ~/ 1000;

  int _localMs(FetchedEnvelope e) => e.serverTs - _offsetMs();

  // ------------------------------------------------------------ type 0x02

  Future<_Result> _prekey(
    FetchedEnvelope e,
    Inner inner,
    IdentityKeys me,
  ) async {
    final p = inner.prekey!;
    final stored = await _s.opks.find(p.opkId);
    StoredSession? existing;
    final sid = stored?.sessionId;
    if (stored != null && stored.record.isUsed && sid != null) {
      existing = await _s.sessions.load(sid);
    }
    try {
      final r = await receivePrekey(
        me: me,
        inner: inner,
        opk: stored?.record,
        envelopeLocalMs: _localMs(e),
        nowMs: _s.nowMs(),
        existingSession: existing?.session,
      );
      if (r.payload.ttl != _envTtl(e)) return const _Result(_Outcome.ack);
      if (!r.isNewSession) {
        return await _saveInSession(e, existing!, r.session, r.payload);
      }
      return await _newSession(e, inner, r, me);
    } finally {
      existing?.session.ratchet.destroy();
      stored?.record.keyPair?.destroy();
    }
  }

  Future<_Result> _newSession(
    FetchedEnvelope e,
    Inner inner,
    PrekeyReceiveResult r,
    IdentityKeys me,
  ) async {
    final hello = r.payload as HelloPayload;
    final p = inner.prekey!;
    final friend = await _s.contacts.byDeviceId(inner.senderId);
    StoredSession? current;
    if (friend != null) current = await _s.sessions.chooseForSend(friend.id);
    final HelloRelation relation;
    try {
      relation = classifyHello(
        senderSignPub: p.senderSignPub,
        senderDhPub: p.senderDhPub,
        friendSignPub: friend?.signPub,
        friendDhPub: friend?.dhPub,
        currentSession: current?.session,
      );
    } finally {
      current?.session.ratchet.destroy();
    }
    final token = b64uDecode(hello.token, length: 32);
    try {
      final NewPrekeySession created;
      ReceiveExtra? extra;
      switch (relation) {
        case HelloRelation.identityMismatch:
          return const _Result(_Outcome.ack);
        case HelloRelation.newFriend:
          created = NewPrekeySession(
            session: r.session,
            opkId: p.opkId,
            usedBySignPub: r.usedBySignPub,
            usedEk: r.usedEk,
            newContact: ContactDraft(
              deviceId: Uint8List.fromList(inner.senderId),
              signPub: Uint8List.fromList(p.senderSignPub),
              dhPub: Uint8List.fromList(p.senderDhPub),
              name: hello.name,
              deliveryToken: token,
            ),
            roomTtl: hello.ttl,
          );
        case HelloRelation.simultaneous:
          // 동시 연결: 두 세션 유지. 방 시간 = 보내기에 쓰는 세션(시작자 ID 가 더 작은 쪽)이 쓴 카드의 ttl.
          // 이 hello 의 시작자(상대)가 나보다 작으면 hello ttl(= 내 카드 ttl), 크면 그대로(PROTOCOL 7장).
          final peerSmaller = compareBytes(inner.senderId, me.deviceId) < 0;
          created = NewPrekeySession(
            session: r.session,
            opkId: p.opkId,
            usedBySignPub: r.usedBySignPub,
            usedEk: r.usedEk,
            contactId: friend!.id,
            roomTtl: hello.ttl,
          );
          extra = (txn, ctx) async {
            await _s.contacts.setDeliveryToken(ctx.contactId, token, ex: txn);
            final rid = ctx.roomId;
            if (peerSmaller && rid != null) {
              final room = await _s.rooms.get(rid, ex: txn);
              if (room != null && room.ttl != hello.ttl) {
                await _s.rooms.setTtl(
                  rid,
                  ttl: hello.ttl,
                  ep: room.ep,
                  ex: txn,
                );
              }
            }
          };
        case HelloRelation.reconnect:
          // 재연결: 새 세션으로 바꾸고 옛 세션은 받기 전용, 방은 유지하되 방 시간 = hello ttl, ep 0,
          // pending 없음(상대가 새로 만든 방과 같은 상태, PROTOCOL 7장).
          created = NewPrekeySession(
            session: r.session,
            opkId: p.opkId,
            usedBySignPub: r.usedBySignPub,
            usedEk: r.usedEk,
            contactId: friend!.id,
            roomTtl: hello.ttl,
            reconnect: true,
          );
          extra = (txn, ctx) async {
            await _s.contacts.setDeliveryToken(ctx.contactId, token, ex: txn);
            await _s.contacts.setName(ctx.contactId, hello.name, ex: txn);
            final rid = ctx.roomId;
            if (rid != null) {
              await _s.rooms.setTtl(rid, ttl: hello.ttl, ep: 0, ex: txn);
            }
          };
      }
      final saved = await _store.saveReceivedEnvelope(
        envelopeId: e.id,
        envelopeExpiresAt: _localMs(e) + _envTtl(e) * 1000,
        created: created,
        extra: extra,
      );
      final rid = saved.roomId;
      return _Result(
        _Outcome.connected,
        rid == null
            ? null
            : RoomChange(
                roomId: rid,
                opkId: b64uEncode(p.opkId),
                connected: true,
              ),
      );
    } finally {
      wipe(token);
      r.session.ratchet.destroy();
    }
  }

  // ------------------------------------------------------------ type 0x01

  Future<_Result> _normal(FetchedEnvelope e, Inner inner) async {
    final contact = await _s.contacts.byDeviceId(inner.senderId);
    if (contact == null) return const _Result(_Outcome.ack);
    final sessions = await _s.sessions.listForContact(contact.id);
    try {
      for (final st in sessions) {
        final SessionReceiveResult r;
        try {
          r = await sessionReceive(
            session: st.session,
            inner: inner,
            nowMs: _s.nowMs(),
          );
        } on CryptoFailure {
          continue;
        }
        if (r.payload.ttl != _envTtl(e) || r.payload is HelloPayload) {
          r.session.ratchet.destroy();
          return const _Result(_Outcome.ack);
        }
        return await _saveInSession(e, st, r.session, r.payload);
      }
      return const _Result(_Outcome.ack);
    } finally {
      for (final st in sessions) {
        st.session.ratchet.destroy();
      }
    }
  }

  /// 있는 세션으로 연 봉투 저장. 이 단계에서 저장하는 내용은 `text` 뿐(화면은 S6). 그 밖 종류는 세션 상태와
  /// 처리한 봉투 ID 만 저장한다(S6~S11 이 넓힘).
  Future<_Result> _saveInSession(
    FetchedEnvelope e,
    StoredSession read,
    Session newState,
    Payload payload,
  ) async {
    try {
      MessageDraft Function(String roomId)? message;
      final now = _s.nowMs();
      if (payload is TextPayload) {
        final ttlMs = payload.ttl * 1000;
        var exp = _localMs(e) + ttlMs;
        if (exp > now + ttlMs) exp = now + ttlMs;
        final room = await _s.rooms.byContact(read.contactId);
        final dup =
            room != null &&
            await _s.messages.idByMsgId(room.id, payload.id, fromMe: false) !=
                null;
        if (exp > now && !dup) {
          message = (roomId) => MessageDraft(
            roomId: roomId,
            msgId: payload.id,
            fromMe: false,
            kind: 'text',
            expiresAt: exp,
            status: 'received',
            body: utf8.encode(payload.body),
            serverTs: e.serverTs,
          );
        }
      }
      final saved = await _store.saveReceivedEnvelope(
        envelopeId: e.id,
        envelopeExpiresAt: _localMs(e) + _envTtl(e) * 1000,
        read: read,
        newState: newState,
        message: message,
      );
      final rid = saved.roomId;
      return _Result(
        _Outcome.saved,
        rid == null || saved.messageId == null ? null : RoomChange(roomId: rid),
      );
    } finally {
      newState.ratchet.destroy();
    }
  }
}
