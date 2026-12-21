// outbox 보내기(PROTOCOL 11장 보내기 2~3, S5). S6 이 글·사진 보내기로 넓힌다.
//
// - outbox 에 **저장된 바이트를 그대로** `POST /v1/envelopes` 로 보낸다(다시 암호화하지 않음 — 같은 mk 로
//   다른 내용을 암호화하지 않게, PROTOCOL 6.3). 배달 토큰·받는 기기 ID 는 방 → 친구에서 찾는다.
// - 성공: outbox 에서 지운다.
// - 다시 해도 소용없는 실패(404 `unknown_recipient`, 507 `mailbox_full`·`server_full`, 400): outbox 에서
//   빼고 끝(화면 표시는 S6).
// - 그 밖(연결 실패·5xx·429 등): 같은 바이트로 다시. 1·2·4 … 최대 60초 간격, 봉투 만료 전까지.
//   다시 보내기는 앱이 앞에 있을 때만 돈다(뒤로 가면 [stop]).
// - 같은 방 안에서는 넣은 순서대로만 보낸다: 앞의 것이 아직 안 나갔으면(다시 보내기 기다림·실패) 그 방의 뒤의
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

/// 다시 보내기 간격: 1초부터 두 배씩, 최대 60초.
Duration retryDelay(int attempts) {
  final s = attempts >= 6 ? 60 : (1 << attempts);
  return Duration(seconds: s > 60 ? 60 : s);
}

class EnvelopeSender {
  EnvelopeSender({required Storage storage, required ApiClient api})
    : _s = storage,
      _api = api;

  final Storage _s;
  final ApiClient _api;

  Timer? _timer;
  bool _running = false;
  bool _again = false;
  bool _active = false;

  /// 다시 보내기가 예약돼 있는지(시험용).
  @visibleForTesting
  bool get retryScheduled => _timer != null;

  /// 앱이 앞에 있음: 지금 보내고, 다음 다시 보내기를 예약한다.
  void start() {
    _active = true;
    unawaited(_safeFlush());
  }

  /// 앱이 뒤로 감: 예약을 멈춘다(지금 보내는 중인 것은 끝까지).
  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  /// 보낼 차례인 outbox 를 모두 한 번씩 보낸다. 동시에 부르면 하나가 끝난 뒤 한 번 더 돈다.
  Future<void> flush() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _flushOnce();
      } while (_again);
    } finally {
      _running = false;
      // 예외로 빠져나가도 다시 보내기 예약은 건다(예약 자체의 저장소 오류는 다음 시작에 다시).
      try {
        await _schedule();
      } catch (_) {}
    }
  }

  Future<void> _flushOnce() async {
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
      await _s.outbox.delete(item.id);
      return true;
    }
    try {
      await _api.sendEnvelope(
        token: token,
        to: b64uEncode(contact.deviceId),
        ttl: item.ttl,
        body: body,
      );
      await _s.outbox.delete(item.id);
      return true;
    } on ApiException catch (e) {
      if (_isFinal(e)) {
        await _s.outbox.delete(item.id);
        return true;
      }
      final next = _s.nowMs() + retryDelay(item.attempts).inMilliseconds;
      await _s.outbox.markAttempt(item.id, next);
      return false;
    } finally {
      token.fillRange(0, token.length, 0);
    }
  }

  // 예약·시작에서 부를 때: 저장소 오류 등은 다음 차례에 다시(내용은 남기지 않음).
  Future<void> _safeFlush() async {
    try {
      await flush();
    } catch (_) {}
  }

  static bool _isFinal(ApiException e) => switch (e.kind) {
    ApiErrorKind.unknownRecipient ||
    ApiErrorKind.mailboxFull ||
    ApiErrorKind.serverFull ||
    ApiErrorKind.badRequest => true,
    _ => false,
  };

  Future<void> _schedule() async {
    _timer?.cancel();
    _timer = null;
    if (!_active) return;
    final items = await _s.outbox.all();
    if (items.isEmpty || !_active) return;
    var next = items.first.nextTry;
    for (final i in items) {
      if (i.nextTry < next) next = i.nextTry;
    }
    var wait = next - _s.nowMs();
    if (wait < 0) wait = 0;
    _timer = Timer(Duration(milliseconds: wait), () {
      _timer = null;
      if (_active) unawaited(_safeFlush());
    });
  }
}
