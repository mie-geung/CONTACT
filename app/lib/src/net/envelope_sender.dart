// outbox 보내기(PROTOCOL 11장 보내기 2~4·6, S5·S6a).
//
// - outbox 에 **저장된 바이트를 그대로** `POST /v1/envelopes` 로 보낸다(다시 암호화하지 않음 — 같은 mk 로
//   다른 내용을 암호화하지 않게, PROTOCOL 6.3). 배달 토큰·받는 기기 ID 는 방 → 친구에서 찾는다.
// - 성공: 한 트랜잭션에서 outbox 행을 지우고, 그 메시지(같은 방·같은 msg_id·내가 보낸 것)를 `sent` 로 바꾸고
//   만료를 min(지금 만료, server_ts − offset + ttl)로 줄인다(칸 번호는 그대로, PROTOCOL 9·13장).
//   server_ts 가 상식 범위 밖이면 줄이지 않는다.
//   메시지 행이 없는 시간 바꾸기 요청 봉투(payload id = 요청 ID, S8)는 내 요청 만료를
//   max(지금 만료, min(server_ts − offset + ttl, 지금 + ttl))로 **늘린다** — 받는 쪽 요청 줄 만료와 같은 규칙이라,
//   요청이 늦게 올라가도 두 기기의 요청이 같은 때 사라진다(S8 넓은 검정 1번).
// - 404 `unknown_recipient`(상대 기기가 서버에 없음): 그 방의 outbox 를 모두 빼고(보내도 같은 404), 그 방의
//   `sending` 메시지를 모두 `gone`, 방 `peer_gone = 1`(그 상대의 새 hello·그 상대에게서 온 봉투를 받으면 받기 쪽이 끔).
// - 다시 해도 같은 실패(507 `mailbox_full`·`server_full`, 400, 그 밖의 4xx — 413 `too_large` 등): outbox 에서
//   빼고 메시지 `failed`(다시 보내지 않음 — 사용자가 다시 보내기를 누르면 새로 암호화).
//   단 hello·delete 처럼 **메시지 행이 없는 항목**은 사용자가 다시 보낼 수 없으므로 507(편지함·서버가 가득 참 —
//   비워지면 들어감)이면 빼지 않고 간격을 두고 다시 보낸다. 그동안 같은 방의 뒤 글도 기다린다(hello 없이 뒤 글만
//   가면 받는 쪽이 10분 뒤 버려 "보냄"인데 상대에게는 없는 조용한 손실이 되므로, S6a 넓은 검정 8번).
// - 다시 해 볼 만한 실패(연결 실패·시간 초과·408·429·5xx·3xx(중간 장비의 리디렉트)): 같은 바이트로 다시.
//   1·2·4 … 최대 60초 간격, 429 면 `Retry-After` 보다 일찍 다시 하지 않음(최대 1시간), 봉투 만료 전까지.
//   메시지는 `sending` 그대로. 다시 보내기는 앱이 앞에 있을 때만 돈다(뒤로 가면 [stop]).
// - 다시 보내기 예약은 **지금 실제로 보낼 수 있는 항목**(방마다 맨 앞 항목)의 차례로만 건다. 뒤 항목은 앞 항목이
//   나가야 보낼 수 있으므로, 뒤 항목의 시각으로 예약하면 아무것도 못 보내고 0ms 마다 도는 헛바퀴가 된다(S6a 넓은
//   검정 1번).
// - 상태가 바뀌면 [EnvelopeSender.onChange] 로 그 방을 알린다(화면 다시 그리기).
// - 같은 방 안에서는 넣은 순서(outbox `seq`)대로만 보낸다: 앞의 것이 아직 안 나갔으면(다시 보내기 기다림·실패) 그 방의 뒤의
//   것은 이번 차례에 보내지 않는다. hello 보다 뒷 메시지가 먼저 서버에 닿으면 받는 쪽은 잠깐만(10분) 기다려
//   주기 때문이다(PROTOCOL 7장 2, S5 넓은 검정 2번).
// - 예상하지 못한 오류(저장소 오류 등)가 나도 그 항목만 다음으로 미루고 나머지를 계속 보내며, 다시 보내기
//   예약은 항상 건다(S5 넓은 검정 9번).
// - 봉투·토큰·ID 는 로그에 찍지 않는다.

import 'dart:async';

import 'package:meta/meta.dart';

import '../crypto/b64u.dart';
import '../data/repos/outbox_repo.dart';
import '../data/storage.dart';
import 'api_client.dart';
import 'envelope_receiver.dart' show RoomChange;
import 'server_time.dart' show isPlausibleServerNow;
import 'sync_service.dart' show OutboxFlusher;

/// 429 `Retry-After` 를 따를 때의 최대 기다림.
const Duration maxRetryAfterWait = Duration(hours: 1);

/// 다시 보내기 간격: 1초부터 두 배씩, 최대 60초.
Duration retryDelay(int attempts) {
  final s = attempts >= 6 ? 60 : (1 << attempts);
  return Duration(seconds: s > 60 ? 60 : s);
}

class EnvelopeSender implements OutboxFlusher {
  EnvelopeSender({
    required Storage storage,
    required ApiClient api,
    int Function()? offsetMs,
    this.onChange,
  }) : _s = storage,
       _api = api,
       _offsetMs = offsetMs ?? _zero;

  final Storage _s;
  final ApiClient _api;
  final int Function() _offsetMs;

  /// 메시지 상태가 바뀐 방(보냄·실패·더 보낼 수 없음).
  final void Function(RoomChange change)? onChange;

  static int _zero() => 0;

  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  bool _active = false;

  /// 다시 보내기가 예약돼 있는지(시험용).
  @visibleForTesting
  bool get retryScheduled => _timer != null;

  /// outbox 를 훑은 횟수(시험용: 헛바퀴가 돌지 않는지 센다).
  @visibleForTesting
  int flushRounds = 0;

  /// 앱이 앞에 있음: 지금 보내고, 다음 다시 보내기를 예약한다.
  @override
  void start() {
    _active = true;
    unawaited(_safeFlush());
  }

  /// 앱이 뒤로 감: 예약을 멈춘다(지금 보내는 중인 것은 끝까지).
  @override
  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  /// 보낼 차례인 outbox 를 모두 한 번씩 보낸다. 이미 도는 중이면 끝난 뒤 한 번 더 돌고, 돌려주는 Future 는
  /// 그 "한 번 더"까지 끝나면 끝난다(기다리는 쪽이 방금 넣은 것이 처리됐음을 믿을 수 있게).
  @override
  Future<void> flush() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final f = _loop();
    _running = f;
    return f;
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        await _flushOnce();
      } while (_again);
    } finally {
      _running = null;
      // 예외로 빠져나가도 다시 보내기 예약은 건다(예약 자체의 저장소 오류는 다음 시작에 다시).
      try {
        await _schedule();
      } catch (_) {}
    }
  }

  Future<void> _flushOnce() async {
    flushRounds++;
    final now = _s.nowMs();
    // 앞의 것이 아직 안 나가 이번 차례에 보내지 않을 방.
    final blocked = <String>{};
    for (final item in await _s.outbox.all()) {
      if (blocked.contains(item.roomId)) continue;
      if (item.nextTry > now) {
        blocked.add(item.roomId);
        continue;
      }
      bool sent;
      try {
        sent = await _sendOne(item);
      } catch (_) {
        // 예상하지 못한 오류: 이 항목만 다음으로 미루고 계속(내용은 남기지 않음).
        sent = false;
        try {
          await _s.outbox.markAttempt(
            item.id,
            _s.nowMs() + retryDelay(item.attempts).inMilliseconds,
          );
        } catch (_) {}
      }
      if (!sent) blocked.add(item.roomId);
    }
  }

  /// 항목 하나를 보낸다. 나갔거나 outbox 에서 뺐으면 true, 다시 보내야 하면 false.
  Future<bool> _sendOne(OutboxItem item) async {
    final body = await _s.outbox.envelope(item.id);
    if (body == null) {
      await _s.outbox.delete(item.id);
      return true;
    }
    final room = await _s.rooms.get(item.roomId);
    final contact = room == null ? null : await _s.contacts.get(room.contactId);
    final token = contact?.deliveryToken;
    if (contact == null || token == null || token.length != 32) {
      if (token != null) token.fillRange(0, token.length, 0);
      await _onFailed(item);
      return true;
    }
    try {
      final info = await _api.sendEnvelope(
        token: token,
        to: b64uEncode(contact.deviceId),
        ttl: item.ttl,
        body: body,
      );
      await _onSent(item, info);
      return true;
    } on ApiException catch (e) {
      if (e.kind == ApiErrorKind.unknownRecipient) {
        await _onRecipientGone(item);
        return true;
      }
      if (!_isTransient(e)) {
        // 메시지 행이 없는 항목(hello·delete)은 가득 참(507)이면 버리지 않고 다시(비워지면 들어감).
        if (_isFull(e) &&
            await _s.messages.sentByMsgId(item.roomId, item.msgId) == null) {
          await _s.outbox.markAttempt(item.id, _nextTry(item, e));
          return false;
        }
        await _onFailed(item);
        return true;
      }
      await _s.outbox.markAttempt(item.id, _nextTry(item, e));
      return false;
    } finally {
      token.fillRange(0, token.length, 0);
    }
  }

  // 성공: outbox 지우기 + 메시지 sent + 서버 시각으로 만료 줄이기(한 트랜잭션).
  Future<void> _onSent(OutboxItem item, SentEnvelopeInfo info) async {
    var changed = false;
    await _s.db.transaction((txn) async {
      await _s.outbox.delete(item.id, ex: txn);
      final m = await _s.messages.sentByMsgId(item.roomId, item.msgId, ex: txn);
      if (m == null) {
        // 시간 바꾸기 요청이면 서버가 받은 때로 내 요청 만료를 늘린다(받는 쪽과 같은 규칙, S8 넓은 검정 1번).
        if (isPlausibleServerNow(info.serverTs)) {
          final ttlMs = item.ttl * 1000;
          final now = _s.nowMs();
          var exp = info.serverTs - _offsetMs() + ttlMs;
          if (exp > now + ttlMs) exp = now + ttlMs;
          if (await _s.rooms.extendMyPending(
            item.roomId,
            item.msgId,
            exp,
            ex: txn,
          )) {
            changed = true;
          }
        }
        return;
      }
      // 서버가 받았으면 실제로 간 것이다. 보내는 중에 차단해 "보내지 못함"(failed)으로 바뀐 글도 "보냄"으로 고친다
      // (S11a 넓은 검정 11번 — 실제로는 배달됐는데 안 갔다고 믿지 않게).
      if (m.status == 'sending' || m.status == 'failed') {
        await _s.messages.setStatus(m.id, 'sent', ex: txn);
        changed = true;
      }
      if (isPlausibleServerNow(info.serverTs)) {
        final exp = info.serverTs - _offsetMs() + item.ttl * 1000;
        if (exp < m.expiresAt) {
          await _s.messages.shortenExpiry(m.id, exp, ex: txn);
          changed = true;
        }
      }
    });
    if (changed) _notify(item.roomId);
  }

  // 404: 그 방은 더 보낼 수 없다(outbox 모두 빼기, sending → gone, peer_gone).
  Future<void> _onRecipientGone(OutboxItem item) async {
    await _s.db.transaction((txn) async {
      await _s.outbox.deleteByRoom(item.roomId, ex: txn);
      await _s.messages.setRoomSendingTo(item.roomId, 'gone', ex: txn);
      await _s.rooms.setPeerGone(item.roomId, true, ex: txn);
    });
    _notify(item.roomId);
  }

  // 507·400: 이 항목만 빼고 메시지는 failed(다시 보내지 않음).
  Future<void> _onFailed(OutboxItem item) async {
    var changed = false;
    await _s.db.transaction((txn) async {
      await _s.outbox.delete(item.id, ex: txn);
      final m = await _s.messages.sentByMsgId(item.roomId, item.msgId, ex: txn);
      if (m != null && m.status == 'sending') {
        await _s.messages.setStatus(m.id, 'failed', ex: txn);
        changed = true;
      }
    });
    if (changed) _notify(item.roomId);
  }

  void _notify(String roomId) {
    final f = onChange;
    if (f == null) return;
    try {
      f(RoomChange(roomId: roomId));
    } catch (_) {}
  }

  // 예약·시작에서 부를 때: 저장소 오류 등은 다음 차례에 다시(내용은 남기지 않음).
  Future<void> _safeFlush() async {
    try {
      await flush();
    } catch (_) {}
  }

  // 다시 해 볼 만한 실패인지: 연결 실패·시간 초과(상태 없음), 408, 429, 5xx, 3xx(와이파이 로그인 화면 같은
  // 중간 장비의 리디렉트). 그 밖의 4xx(400·413·415 …)는 같은 바이트로 다시 해도 같으므로 마지막 실패.
  static bool _isTransient(ApiException e) {
    switch (e.kind) {
      case ApiErrorKind.network ||
          ApiErrorKind.rateLimited ||
          ApiErrorKind.internal:
        return true;
      case ApiErrorKind.unknownRecipient ||
          ApiErrorKind.mailboxFull ||
          ApiErrorKind.serverFull ||
          ApiErrorKind.badRequest:
        return false;
      default:
        final st = e.status;
        if (st == null) return true;
        return st == 408 || st == 429 || st >= 500 || (st >= 300 && st < 400);
    }
  }

  static bool _isFull(ApiException e) =>
      e.kind == ApiErrorKind.mailboxFull || e.kind == ApiErrorKind.serverFull;

  // 다음 시도 시각: 1·2·4 … 60초 간격, 429 면 Retry-After(최대 1시간)보다 일찍 하지 않음.
  int _nextTry(OutboxItem item, ApiException e) {
    var wait = retryDelay(item.attempts);
    final ra = e.retryAfter;
    if (ra != null) {
      final capped = ra > maxRetryAfterWait ? maxRetryAfterWait : ra;
      if (capped > wait) wait = capped;
    }
    return _s.nowMs() + wait.inMilliseconds;
  }

  Future<void> _schedule() async {
    _timer?.cancel();
    _timer = null;
    if (!_active) return;
    final items = await _s.outbox.all();
    if (items.isEmpty || !_active) return;
    // 방마다 맨 앞(seq 가 가장 작은) 항목만 본다: 뒤 항목은 앞 항목이 나가야 보낼 수 있다. all() 은 seq 순.
    final heads = <String>{};
    int? next;
    for (final i in items) {
      if (!heads.add(i.roomId)) continue;
      if (next == null || i.nextTry < next) next = i.nextTry;
    }
    var wait = next! - _s.nowMs();
    if (wait < 0) wait = 0;
    _timer = Timer(Duration(milliseconds: wait), () {
      _timer = null;
      if (_active) unawaited(_safeFlush());
    });
  }
}
