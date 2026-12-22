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
//      같은 opk 로 [maxTooEarlyPerOpk] 통, 한 가져오기에 [maxTooEarlyPerFetch] 통을 넘으면 버리고 ack 한다.
//      서버가 받은 지 [tooEarlyWindow] 가 지난 것(서버 지금 − server_ts 로 잼)은 **가져오기가 끝날 때** 버리고
//      ack 한다 — 단 그 가져오기에 일시 실패(DB 오류 등)가 하나라도 있었으면 버리지 않는다. 일시 실패가 바로
//      그 hello 였을 수 있기 때문이다(S5 최종 검정 F2).
//   6. 그 밖의 실패는 버리고 ack. 저장 실패(DB 오류)는 ack 하지 않는다(다음에 다시).
// 종류별 저장(S6a): `text` 는 메시지 행(ttl·sort_at 포함), `photo`(S7)는 메타·열쇠·파일 이름을 가진 메시지 행(blob 은
// 가져오기가 끝난 뒤 PhotoService 가 내려받음), `screenshot`(S9b)은 내용 없는 표시 줄 행, `delete` 는 보낸 사람 자신의 메시지만 같은 트랜잭션에서
// 지움(남의 것·없는 ID 는 무시, 흔적 없음). `timer_*`(S8)는 같은 트랜잭션에서 방 시간 상태 기계를 한 걸음
// 진행(요청 줄 만료 = 메시지와 같은 규칙). 동시 요청에서 내 요청이 지면 [RoomChange.lostTimerReq] 로 알려, 받기
// 저장이 끝난 뒤(상대 잠금 밖에서) 대화 엔진이 취소 신호를 보내게 한다. 차단한 상대는 세션 상태·처리한 ID 만. 그 밖 종류는 상태·처리한 ID 만.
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
import '../data/renamed.dart';
import '../data/repos/session_repo.dart';
import '../data/storage.dart';
import '../features/photo/photo_meta.dart';
import '../features/timer/timer_state.dart';
import '../features/timer/timer_store.dart';
import 'api_client.dart';

/// 방이 바뀌었다는 알림(대화 목록 다시 그리기, 화면 4 의 QR 이 쓰였을 때 그 방으로 가기).
class RoomChange {
  const RoomChange({
    required this.roomId,
    this.opkId,
    this.connected = false,
    this.lostTimerReq,
  });

  final String roomId;

  /// 새 연결이면 그 연결에 쓰인 내 opk ID(b64u). 화면 4 가 지금 보이는 QR 과 비교한다.
  final String? opkId;

  /// 새 연결(새 친구·재연결·동시 연결)인지.
  final bool connected;

  /// 동시 요청에서 진 내 시간 바꾸기 요청 ID(S8). 있으면 받는 쪽 대화 엔진이 이 요청에 취소 신호를 보낸다.
  final String? lostTimerReq;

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
  final Set<String> _stale = {};

  /// 이 가져오기에 일시 실패(DB 오류·판 충돌 등 — ack 하지 않은 것)가 있었는지. 있으면 창이 지난 것도
  /// 버리지 않는다(F2).
  bool hadTransientFailure = false;

  /// 창([tooEarlyWindow])이 지난 것으로 표시한다(가져오기가 끝날 때 버릴 후보).
  void markStale(FetchedEnvelope e) {
    if (contains(e)) _stale.add(e.id);
  }

  /// 가져오기가 끝날 때: 일시 실패가 없었으면 창이 지난 것을 빼서 ID 를 돌려준다(부르는 쪽이 ack).
  List<String> takeStaleIfClean() {
    if (hadTransientFailure) return const [];
    final out = <String>[];
    for (final e in List.of(_items)) {
      if (_stale.contains(e.id)) {
        out.add(e.id);
        remove(e);
      }
    }
    return out;
  }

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
    _stale.remove(e.id);
  }
}

enum _Outcome { ack, keep, failed, saved, connected }

class _Result {
  const _Result(this.outcome, [this.change, this.opkKey, this.stale = false]);
  final _Outcome outcome;
  final RoomChange? change;

  /// keep(`too_early`)일 때 그 시작의 opk ID(b64u). 상한을 셀 때 쓴다.
  final String? opkKey;

  /// keep 일 때 서버가 받은 지 [tooEarlyWindow] 가 지났는지.
  final bool stale;
}

class EnvelopeReceiver {
  EnvelopeReceiver({
    required Storage storage,
    required EnvelopeStore store,
    required int Function() offsetMs,
    required void Function(RoomChange) onChange,
    int Function()? serverNowMs,
    void Function(List<String> blobIds)? onPhotoBlobsDropped,
  }) : _s = storage,
       _store = store,
       _offsetMs = offsetMs,
       _onChange = onChange,
       _onPhotoBlobsDropped = onPhotoBlobsDropped,
       _serverNowMs = serverNowMs ?? (() => storage.nowMs() + offsetMs());

  final Storage _s;
  final EnvelopeStore _store;
  final int Function() _offsetMs;
  final void Function(RoomChange) _onChange;

  /// 상대의 `delete` 로 **아직 내려받지 않은** 받은 사진을 지웠을 때, 그 사진들의 서버 blob ID(S7 넓은 검정 9번).
  /// 사진 쪽이 서버에서 지운다(받는 사람만 지울 수 있음). 없으면(시험) 서버 만료를 기다린다.
  final void Function(List<String> blobIds)? _onPhotoBlobsDropped;

  /// 서버 기준 지금(`ServerTime.serverNowMs`). `too_early` 창을 잴 때 쓴다(앱 시계와 offset 을 섞지 않음).
  final int Function() _serverNowMs;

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
    // 창이 지난 too_early 는 가져오기가 끝날 때 버린다(일시 실패가 있었으면 남김, F2).
    pendingAcks.addAll(deferred.takeStaleIfClean());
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
      _apply(e, r, acks, deferred, requeue: false);
      if (r.outcome == _Outcome.connected && deferred.isNotEmpty) {
        // 새 세션이 생겼다: 모아 둔 봉투를 한 번씩 다시(이 안에서 또 새 세션이 생겨도 다시 돌지 않음).
        for (final d in deferred.snapshot()) {
          final r2 = await _process(d, me);
          if (r2.outcome == _Outcome.keep) continue;
          deferred.remove(d);
          _apply(d, r2, acks, deferred, requeue: true);
        }
      }
    }
    return acks;
  }

  void _apply(
    FetchedEnvelope e,
    _Result r,
    List<String> acks,
    TooEarlyQueue deferred, {
    required bool requeue,
  }) {
    switch (r.outcome) {
      case _Outcome.ack:
      case _Outcome.saved:
      case _Outcome.connected:
        acks.add(e.id);
      case _Outcome.keep:
        // 상한을 넘으면 남기지 않고 버린다(ack). 다시 처리 중(requeue)이면 이미 목록에 있다.
        if (!requeue) {
          if (!deferred.tryAdd(e, r.opkKey ?? '')) {
            acks.add(e.id);
          } else if (r.stale) {
            deferred.markStale(e);
          }
        }
      case _Outcome.failed:
        deferred.hadTransientFailure = true;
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
        () => inner.prekey != null
            ? _prekey(e, inner, me)
            : _normal(e, inner, me),
      );
    } on CryptoFailure catch (f) {
      if (!f.retryLater) return const _Result(_Outcome.ack);
      // 서버가 받은 지 오래됐는데 아직 hello 가 없으면 가져오기 끝에 버린다(편지함 막기 방어). 창은 서버 시각끼리
      // 비교한다(서버 지금 − server_ts).
      final stale = _serverNowMs() - e.serverTs > tooEarlyWindow.inMilliseconds;
      final p = inner.prekey;
      return _Result(
        _Outcome.keep,
        null,
        p == null ? '' : b64uEncode(p.opkId),
        stale,
      );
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
        return await _saveInSession(
          e,
          existing!,
          r.session,
          r.payload,
          inner.senderId,
          me.deviceId,
        );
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
            // 상대가 새 hello 를 보냈다 = 서버에 다시 있다(더 보낼 수 없음 표시를 끔, S6a).
            if (rid != null) await _s.rooms.setPeerGone(rid, false, ex: txn);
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
              await _s.rooms.setPeerGone(rid, false, ex: txn);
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

  Future<_Result> _normal(
    FetchedEnvelope e,
    Inner inner,
    IdentityKeys me,
  ) async {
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
        return await _saveInSession(
          e,
          st,
          r.session,
          r.payload,
          inner.senderId,
          me.deviceId,
        );
      }
      return const _Result(_Outcome.ack);
    } finally {
      for (final st in sessions) {
        st.session.ratchet.destroy();
      }
    }
  }

  /// 있는 세션으로 연 봉투 저장(S6a). `text` 는 메시지 행, `delete` 는 보낸 사람 자신의 메시지 지우기.
  /// 그 밖 종류는 세션 상태와 처리한 봉투 ID 만 저장한다(S7~S11 이 넓힘). 차단한 상대면 내용·지우기 없이
  /// 세션 상태·처리한 ID 만(`saveReceivedEnvelope` 가 막음).
  Future<_Result> _saveInSession(
    FetchedEnvelope e,
    StoredSession read,
    Session newState,
    Payload payload,
    List<int> senderId,
    List<int> myDeviceId,
  ) async {
    try {
      MessageDraft Function(String roomId)? message;
      ReceiveExtra? deleteTargets;
      ReceiveExtra? rename;
      var deleted = false;
      var renamed = false;
      var revived = false;
      var timerChanged = false;
      String? lostReq;
      final photoBlobs =
          <String, String>{}; // 행 ID → 서버 blob ID(아직 내려받지 않은 받은 사진)
      final deletedIds = <String>[];
      final now = _s.nowMs();
      // 시간 바꾸기 신호(S8, PROTOCOL 10장): 같은 트랜잭션에서 방을 읽어 상태 기계 한 걸음.
      TimerStep Function(TimerRoom r)? timerStep;
      if (payload is TimerRequestPayload) {
        // 요청 줄 만료 = 메시지와 같음: min(server_ts − offset + ttl, 처리한 때 + ttl).
        final ttlMs = payload.ttl * 1000;
        var exp = _localMs(e) + ttlMs;
        if (exp > now + ttlMs) exp = now + ttlMs;
        final peerWins = compareBytes(senderId, myDeviceId) < 0;
        timerStep = (r) => receiveRequest(
          r,
          req: payload.req,
          to: payload.to,
          expiresAt: exp,
          peerWins: peerWins,
          nowMs: now,
        );
      } else if (payload is TimerAcceptPayload) {
        timerStep = (r) => receiveAccept(
          r,
          req: payload.req,
          to: payload.to,
          ep: payload.ep,
          nowMs: now,
        );
      } else if (payload is TimerDeclinePayload) {
        timerStep = (r) => receiveDecline(r, req: payload.req, nowMs: now);
      } else if (payload is TimerCancelPayload) {
        timerStep = (r) => receiveCancel(r, req: payload.req, nowMs: now);
      }
      if (payload is TextPayload ||
          payload is PhotoPayload ||
          payload is ScreenshotPayload) {
        final ttlMs = payload.ttl * 1000;
        // 만료 = min(server_ts − offset + ttl, 처리한 때 + ttl). 보낸 쪽 시계(`at`)는 쓰지 않는다.
        final local = _localMs(e);
        var exp = local + ttlMs;
        if (exp > now + ttlMs) exp = now + ttlMs;
        // 화면 순서 = 서버가 받은 때(내 시계로), 단 처리한 때보다 늦지 않게.
        final sortAt = local < now ? local : now;
        final room = await _s.rooms.byContact(read.contactId);
        final dup =
            room != null &&
            await _s.messages.idByMsgId(room.id, payload.id, fromMe: false) !=
                null;
        if (exp > now && !dup) {
          message = payload is ScreenshotPayload
              // 캡처 알림(S9b): 내용 없는 표시 줄(body·photo_key 없음 → 칸 열쇠 없음, 만료 때 sweep 이 지움).
              ? (roomId) => MessageDraft(
                  roomId: roomId,
                  msgId: payload.id,
                  fromMe: false,
                  kind: 'screenshot',
                  expiresAt: exp,
                  status: 'received',
                  serverTs: e.serverTs,
                  ttl: payload.ttl,
                  sortAt: sortAt,
                )
              : payload is PhotoPayload
              // 사진(S7): 메타는 body, 열쇠는 photo_key, 파일 이름만 정해 둔다(파일은 내려받은 뒤 생김).
              ? (roomId) => MessageDraft(
                  roomId: roomId,
                  msgId: payload.id,
                  fromMe: false,
                  kind: 'photo',
                  expiresAt: exp,
                  status: 'received',
                  body: PhotoMeta.of(payload).encode(),
                  photoKey: b64uDecode(payload.key, length: 32),
                  photoName: _s.newMediaName(),
                  serverTs: e.serverTs,
                  ttl: payload.ttl,
                  sortAt: sortAt,
                )
              : (roomId) => MessageDraft(
                  roomId: roomId,
                  msgId: payload.id,
                  fromMe: false,
                  kind: 'text',
                  expiresAt: exp,
                  status: 'received',
                  body: utf8.encode((payload as TextPayload).body),
                  serverTs: e.serverTs,
                  ttl: payload.ttl,
                  sortAt: sortAt,
                );
        }
      } else if (payload is ProfilePayload) {
        // 상대 이름 바꿈(S11a, PROTOCOL 8장): 같은 트랜잭션에서. 차단한 상대면 extra 가 불리지 않아 바뀌지
        // 않는다. 이름 규칙은 payload 해석이 이미 검사했다.
        // 이름이 실제로 바뀌었으면 방에 작은 회색 한 줄 "○○ 님이 이름을 △△(으)로 바꿨어요"를 남긴다((제안), S11a 넓은
        // 검정 6번 — 소리 없이 다른 친구 이름으로 바꿔 흉내 내지 못하게). 이 줄은 방의 지금 사라지는 시간이 지나면
        // 다른 메시지처럼 지워진다(옛 이름도 함께 사라짐).
        final local = _localMs(e);
        final sortAt = local < now ? local : now;
        rename = (txn, ctx) async {
          final before = await _s.contacts.get(ctx.contactId, ex: txn);
          final t = before?.deliveryToken;
          if (t != null) wipe(t);
          await _s.contacts.setName(ctx.contactId, payload.name, ex: txn);
          renamed = true;
          final old = before?.name;
          final rid = ctx.roomId;
          if (old == null || old == payload.name || rid == null) return;
          final room = await _s.rooms.get(rid, ex: txn);
          if (room == null) return;
          final dup =
              await _s.messages.idByMsgId(
                rid,
                payload.id,
                fromMe: false,
                ex: txn,
              ) !=
              null;
          if (dup) return;
          await _s.messages.insert(
            MessageDraft(
              roomId: rid,
              msgId: payload.id,
              fromMe: false,
              kind: renamedKind,
              expiresAt: now + room.ttl * 1000,
              status: 'received',
              body: encodeRenamed(old, payload.name),
              serverTs: e.serverTs,
              ttl: room.ttl,
              sortAt: sortAt,
            ),
            ex: txn,
          );
        };
      } else if (payload is DeletePayload) {
        // 아직 내려받지 않은 받은 사진이면 서버 blob ID 를 미리 읽어 둔다(트랜잭션 밖 — 내용 열쇠를 푸는 읽기).
        // 실제로 지운 행의 것만 커밋 뒤 사진 쪽에 넘긴다(S7 넓은 검정 9번).
        final room = await _s.rooms.byContact(read.contactId);
        if (room != null && _onPhotoBlobsDropped != null) {
          for (final t in payload.targets.toSet()) {
            final id = await _s.messages.idByMsgId(room.id, t, fromMe: false);
            if (id == null) continue;
            final blob = await _undownloadedBlob(id);
            if (blob != null) photoBlobs[id] = blob;
          }
        }
        // 보낸 사람 자신의 메시지(그 방에서 from_me = 0)만. 남의 메시지·없는 ID 는 무시(묘비 없음).
        deleteTargets = (txn, ctx) async {
          final rid = ctx.roomId;
          if (rid == null) return;
          final ids = <String>[];
          for (final t in payload.targets.toSet()) {
            // 글·사진만 지운다. 이름 바뀜 줄(S11a)은 상대가 지울 수 없다(바꾼 흔적을 감추지 못하게).
            final id = await _s.messages.idByMsgId(
              rid,
              t,
              fromMe: false,
              kinds: deletableKinds,
              ex: txn,
            );
            if (id != null) ids.add(id);
          }
          if (ids.isEmpty) return;
          await _s.messages.deleteByIds(ids, ex: txn);
          deletedIds.addAll(ids);
          deleted = true;
        };
      }
      // 상대 세션에서 온 봉투를 저장하면(차단이 아닐 때) 그 방의 "더 보낼 수 없음"을 푼다. 서버에서 지워졌던
      // 상대가 같은 열쇠·토큰으로 다시 등록했을 수 있고(PROTOCOL 3.1), 같은 신분끼리는 hello 가 다시 오지 않기
      // 때문이다(S6a 넓은 검정 2번). 아직 없으면 다음 보내기가 다시 404 를 받아 다시 켠다.
      Future<void> extra(Transaction txn, ReceiveContext ctx) async {
        final rid = ctx.roomId;
        if (rid != null && await _s.rooms.clearPeerGone(rid, ex: txn)) {
          revived = true;
        }
        final d = deleteTargets;
        if (d != null) await d(txn, ctx);
        final rn = rename;
        if (rn != null) await rn(txn, ctx);
        final ts = timerStep;
        if (ts != null && rid != null) {
          final room = await _s.rooms.get(rid, ex: txn);
          if (room != null) {
            final before = timerRoomOf(room);
            final st = ts(before);
            if (st.room != before) {
              await writeTimerRoom(_s, txn, rid, before, st.room);
            }
            timerChanged = st.changed;
            final out = st.out;
            if (out != null && out.signal == TimerSignal.cancel) {
              lostReq = out.req;
            }
          }
        }
      }

      final saved = await _store.saveReceivedEnvelope(
        envelopeId: e.id,
        envelopeExpiresAt: _localMs(e) + _envTtl(e) * 1000,
        read: read,
        newState: newState,
        message: message,
        extra: extra,
      );
      if (saved.blocked && payload is PhotoPayload) {
        // 차단한 상대의 사진(S11a 넓은 검정 4번): 메시지는 남기지 않았다. 서버의 사진 blob 도 바로 지우게 부탁한다
        // — 남겨 두면 만료(최대 7일)까지 내 받는 공간(200MiB)을 차지해 다른 친구의 사진이 못 오게 할 수 있다.
        _onPhotoBlobsDropped?.call([payload.blob]);
      }
      if (deleted) {
        // 지운 메시지의 사진 파일(S7)은 커밋 뒤에 지운다. 실패하면 다음 sweep 이 다시.
        try {
          await _s.fileTrash.retry();
        } catch (_) {}
        final blobs = [for (final id in deletedIds) ?photoBlobs[id]];
        if (blobs.isNotEmpty) _onPhotoBlobsDropped?.call(blobs);
      }
      final rid = saved.roomId;
      final changed =
          saved.messageId != null ||
          deleted ||
          renamed ||
          revived ||
          timerChanged;
      return _Result(
        _Outcome.saved,
        rid == null || !changed
            ? null
            : RoomChange(roomId: rid, lostTimerReq: lostReq),
      );
    } finally {
      newState.ratchet.destroy();
    }
  }

  // 받은 사진 행 [id] 가 아직 내려받지 않은 것이면(상태 received·파일 없음) 그 서버 blob ID. 아니면 null.
  Future<String?> _undownloadedBlob(String id) async {
    final m = await _s.messages.get(id);
    if (m == null) return null;
    try {
      if (m.kind != 'photo' || m.fromMe || m.status != 'received') return null;
      final name = m.photoName;
      final f = name == null ? null : _s.mediaFile(name);
      if (f != null && await f.exists()) return null; // 이미 받음(받을 때 서버에서 지웠음).
      return PhotoMeta.decode(m.body)?.blob;
    } finally {
      final b = m.body;
      if (b != null) wipe(b);
      final k = m.photoKey;
      if (k != null) wipe(k);
    }
  }
}
