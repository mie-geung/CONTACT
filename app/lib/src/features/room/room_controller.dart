// 대화방 화면 상태(S6b). [ChatService] 를 감싸 화면이 그릴 것(메시지·링·흐림·실패 한 줄·입력 가능)을 만든다.
//
// 지키는 것
// - 다시 읽기: `changes` 를 받으면 그 방(또는 전체)을 다시 읽는다. 읽는 중에 또 오면 버리지 않고 끝난 뒤 한 번 더
//   (동시에 두 번 읽지 않음, [SerialReload]). 화면이 사라진 뒤 도착한 결과는 버린다.
// - 다시 계산 타이머: ① 1분 뒤(링·흐림) ② 다음 만료(그 순간 말풍선을 뺌) ③ 보내는 중인 글의 시작 + 30초(실패
//   한 줄) ④ 흐림 구간에 들어가는 시각 — 가운데 가장 이른 때 화면 상태를 다시 만든다. 타이머는 만료 엔진의
//   [DeadlineTimer] 를 다시 쓰고, 시계는 엔진과 같은 [ChatService.clock] 이다. ⑤ 시간 바꾸기 요청 줄이 사라지는
//   때(S8)도 넣어, 다른 사건 없이 그 순간 줄이 사라진다.
// - 만료된 메시지(`expiresAt <= 지금`)는 그리기 전에 거르고, 글을 이 객체에 남기지 않는다(목록에서 빼고 참조를 버림).
// - 글은 로그·toString 에 넣지 않는다.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/clock.dart';
import '../../expiry/expiry_engine.dart' show DeadlineTimer;
import '../../data/renamed.dart';
import 'chat_service.dart';

/// 방에 보이는 종류(글, S7 사진 — 말풍선. S9b 캡처 알림 한 줄. S11a 상대 이름 바뀜 — 가운데 작은 한 줄 (제안)).
const Set<String> _shown = {'text', 'photo', 'screenshot', renamedKind};

/// 이어진 캡처 알림 줄 가운데 가리는 것(가장 최근 하나만 보임)의 행 ID.
///
/// (제안, S9b 넓은 검정 1번) 받는 쪽 도배 막기: 캡처 알림 줄이 다른 보이는 메시지 없이 잇달아 있으면 가장 최근
/// 하나만 그린다. 고친 앱이 캡처 알림을 쏟아 보내도 방에는 한 줄뿐이다. [shown] 은 보이는 종류만, 오래된 것 → 최신.
Set<String> collapsedScreenshotIds(List<ChatMessage> shown) {
  final hidden = <String>{};
  for (var i = 0; i + 1 < shown.length; i++) {
    if (shown[i].kind == 'screenshot' && shown[i + 1].kind == 'screenshot') {
      hidden.add(shown[i].id);
    }
  }
  return hidden;
}

/// 1분마다 링·흐림을 다시 그린다.
const int redrawEveryMs = 60 * 1000;

/// 보내는 중(`sending`)이 이만큼 이어지면 실패 한 줄을 보여 준다(제안).
const int sendingFailAfterMs = 30 * 1000;

/// 남은 비율이 이보다 작아지면 말풍선을 흐리게 한다(제안).
const double fadeStartFraction = 0.1;

/// 흐림의 가장 낮은 불투명도(남은 비율 0일 때). 디자인의 흐린 말풍선(약 0.35)에 맞춤(S6b 넓은 검정 7번).
const double fadeMinOpacity = 0.35;

/// 방 시간을 모를 때 쓰는 값(24시간).
const int fallbackTtlSeconds = 86400;

/// 남은 비율 0~1(남은 ms ÷ ttl). ttl 이 0 이하면 0.
double remainingFraction(int expiresAt, int ttlSeconds, int nowMs) {
  if (ttlSeconds <= 0) return 0;
  final r = (expiresAt - nowMs) / (ttlSeconds * 1000);
  if (r.isNaN) return 0;
  return r.clamp(0.0, 1.0);
}

/// 말풍선 불투명도: 남은 비율 r 이 0.1 이상이면 1.0, 그 아래는 0.35 + 0.65 × (r / 0.1) (직선, 제안).
double fadeOpacity(double r) {
  if (r >= fadeStartFraction) return 1.0;
  final v = fadeMinOpacity + (1 - fadeMinOpacity) * (r / fadeStartFraction);
  return v.clamp(fadeMinOpacity, 1.0);
}

/// 내 말풍선 아래 "보내지 못했어요. 눌러서 다시" 한 줄을 보여 주는지.
bool showsFailLine(ChatMessage m, int nowMs) {
  if (!m.fromMe) return false;
  if (m.status == MessageStatus.failed) return true;
  if (m.status != MessageStatus.sending) return false;
  final since = m.sendingSince ?? m.createdAt;
  return nowMs - since >= sendingFailAfterMs;
}

/// 다시 읽기를 한 번에 하나만 돌리고, 도는 동안 들어온 요청은 끝난 뒤 한 번 더 돌린다.
class SerialReload {
  SerialReload(this._task);

  final Future<void> Function() _task;
  bool _running = false;
  bool _again = false;
  bool _closed = false;

  /// 다시 읽기 요청.
  Future<void> run() async {
    if (_closed) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        try {
          await _task();
        } catch (_) {
          // 읽기 실패는 화면을 그대로 둔다(다음 변화·타이머에 다시).
        }
      } while (_again && !_closed);
    } finally {
      _running = false;
    }
  }

  void close() => _closed = true;
}

/// 대화방 화면 상태.
class RoomController extends ChangeNotifier {
  RoomController({required this.roomId, required this.chat})
    : _timer = DeadlineTimer(chat.clock) {
    _reload = SerialReload(_load);
  }

  final String roomId;
  final ChatService chat;
  final DeadlineTimer _timer;
  late final SerialReload _reload;
  StreamSubscription<ChatChange>? _sub;
  bool _disposed = false;

  Clock get clock => chat.clock;

  ChatSummary? _room;
  bool _loaded = false;
  List<ChatMessage> _alive = const [];
  int _nowMs = 0;
  bool _sending = false;

  /// 방 요약(이름·방 시간·더 보낼 수 없음). 아직 못 읽었거나 방이 없으면 null.
  ChatSummary? get room => _room;

  /// 처음 읽기가 끝났는지.
  bool get loaded => _loaded;

  /// 마지막으로 다시 계산한 시각(화면의 "지금").
  int get nowMs => _nowMs;

  /// 화면에 그릴 메시지(살아 있는 글, 오래된 것 → 최신).
  ///
  /// 그리기 직전에도 **지금 시계**로 한 번 더 거른다: 기기 시계가 앞으로 바뀌었거나 타이머가 늦어 마지막
  /// 다시 계산 뒤에 만료된 글이 그 사이 다른 이유(입력·스크롤)로 다시 그려질 때 보이지 않게(S6b 넓은 검정
  /// 3번). 참조는 [hasStale] 를 본 화면이 그린 뒤 [recompute] 로 버린다.
  List<ChatMessage> get messages {
    final now = clock.now().millisecondsSinceEpoch;
    final shown = [
      for (final m in _alive)
        if (_shown.contains(m.kind) && m.expiresAt > now) m,
    ];
    // 이어진 캡처 알림 줄은 가장 최근 하나만(제안).
    final hidden = collapsedScreenshotIds(shown);
    if (hidden.isEmpty) return shown;
    return [
      for (final m in shown)
        if (!hidden.contains(m.id)) m,
    ];
  }

  /// 마지막 다시 계산 뒤 지금 시계로 이미 만료된 글이 남아 있는지(화면이 그린 뒤 [recompute] 를 부름).
  bool get hasStale {
    if (_disposed) return false;
    final now = clock.now().millisecondsSinceEpoch;
    return _alive.any((m) => m.expiresAt <= now);
  }

  /// 방 시간(초).
  int get roomTtl => _room?.roomTtl ?? fallbackTtlSeconds;

  /// 더 보낼 수 없는 방인지.
  bool get peerGone => _room?.peerGone ?? false;

  /// 보이는 시간 바꾸기 요청(S8): 바꾸려는 시간(초). 없거나 이미 사라졌으면 null.
  int? get pendingTo {
    final r = _room;
    final exp = r?.pendingExpiresAt;
    if (r == null || exp == null || exp <= clock.now().millisecondsSinceEpoch) {
      return null;
    }
    return r.pendingTo;
  }

  /// 그 요청이 내가 보낸 것인지.
  bool get pendingFromMe => _room?.pendingFromMe ?? false;

  /// 시간 바꾸기(S8): 요청·수락·거절·취소. 끝나면 방을 다시 읽는다.
  Future<TimerResult> requestTimer(int to) =>
      _timerAction(() => chat.requestTimer(roomId, to));
  Future<TimerResult> acceptTimer() =>
      _timerAction(() => chat.acceptTimer(roomId));
  Future<TimerResult> declineTimer() =>
      _timerAction(() => chat.declineTimer(roomId));
  Future<TimerResult> cancelTimer() =>
      _timerAction(() => chat.cancelTimer(roomId));

  Future<TimerResult> _timerAction(Future<TimerResult> Function() f) async {
    if (_disposed) return TimerResult.unavailable;
    TimerResult r;
    try {
      r = await f();
    } catch (_) {
      r = TimerResult.unavailable;
    }
    await reload();
    return r;
  }

  /// 보내기를 기다리는 중인지(두 번 보내지 않게).
  bool get sending => _sending;

  /// 메시지 [id] 가 아직 살아 있는지(길게 누르기 메뉴가 닫힐 때를 앎).
  bool contains(String id) => _alive.any((m) => m.id == id);

  int _ttlOf(ChatMessage m) => m.ttl ?? roomTtl;

  /// 메시지의 남은 비율.
  double fractionOf(ChatMessage m) =>
      remainingFraction(m.expiresAt, _ttlOf(m), _nowMs);

  /// 메시지의 불투명도(흐림).
  double opacityOf(ChatMessage m) => fadeOpacity(fractionOf(m));

  /// 실패 한 줄을 보여 주는지.
  bool failLineFor(ChatMessage m) => showsFailLine(m, _nowMs);

  // 가장 먼저 사라질 살아 있는 메시지(머리 링).
  // 화면에 그리지 않는(이어진 캡처 줄 가운데 가린) 것은 빼고 본다.
  ChatMessage? get _earliest {
    final hidden = collapsedScreenshotIds([
      for (final m in _alive)
        if (_shown.contains(m.kind)) m,
    ]);
    ChatMessage? e;
    for (final m in _alive) {
      if (hidden.contains(m.id)) continue;
      if (e == null || m.expiresAt < e.expiresAt) e = m;
    }
    return e;
  }

  /// 머리 링 비율(메시지가 없으면 0).
  double get ringFraction {
    final e = _earliest;
    return e == null ? 0 : fractionOf(e);
  }

  /// 머리 링이 읽어 줄 남은 ms(메시지가 없으면 null — 읽지 않음).
  int? get ringRemainingMs {
    final e = _earliest;
    return e == null ? null : e.expiresAt - _nowMs;
  }

  /// 시험용: 걸려 있는 다시 계산 시각.
  @visibleForTesting
  int? get nextRecomputeAt => _timer.deadline;

  /// 듣기 시작 + 처음 읽기.
  void start() {
    _sub = chat.changes.listen((c) {
      if (c.roomId == null || c.roomId == roomId) unawaited(reload());
    });
    unawaited(reload());
  }

  /// 방을 다시 읽는다.
  Future<void> reload() => _reload.run();

  Future<void> _load() async {
    final r = await chat.chat(roomId);
    final ms = await chat.messages(roomId);
    if (_disposed) return;
    _room = r;
    _alive = ms;
    _loaded = true;
    recompute();
  }

  /// 지금 시각으로 화면 상태를 다시 만들고 다음 다시 계산 타이머를 건다.
  void recompute() {
    if (_disposed) return;
    final now = _nowMs = clock.now().millisecondsSinceEpoch;
    // 만료된 것은 빼고 참조를 버린다(글을 남기지 않음).
    _alive = [
      for (final m in _alive)
        if (m.expiresAt > now) m,
    ];
    var next = now + redrawEveryMs;
    final pExp = _room?.pendingExpiresAt;
    if (pExp != null && pExp > now && pExp < next) next = pExp;
    for (final m in _alive) {
      if (m.expiresAt < next) next = m.expiresAt;
      final fadeAt =
          m.expiresAt - (fadeStartFraction * _ttlOf(m) * 1000).round();
      if (fadeAt > now && fadeAt < next) next = fadeAt;
      if (m.fromMe && m.status == MessageStatus.sending) {
        final failAt = (m.sendingSince ?? m.createdAt) + sendingFailAfterMs;
        if (failAt > now && failAt < next) next = failAt;
      }
    }
    _timer.arm(next, recompute);
    notifyListeners();
  }

  /// 글 보내기. 이미 보내기를 기다리는 중이면 null(두 번 보내지 않음).
  Future<SendResult?> send(String text) async {
    if (_sending || _disposed) return null;
    _sending = true;
    try {
      final r = await chat.sendText(roomId, text);
      if (r == SendResult.queued || r == SendResult.recipientGone) {
        unawaited(reload());
      }
      return r;
    } catch (_) {
      return SendResult.unavailable;
    } finally {
      _sending = false;
    }
  }

  /// 다시 보내기(실패 한 줄을 누름).
  Future<void> retry(String messageId) async {
    try {
      await chat.retry(messageId);
    } catch (_) {}
    await reload();
  }

  /// 모두에게서 지우기. `failed` 면 아무것도 바꾸지 않는다.
  Future<DeleteResult> delete(String messageId) async {
    DeleteResult r;
    try {
      r = await chat.deleteForEveryone(messageId);
    } catch (_) {
      r = DeleteResult.failed;
    }
    if (r != DeleteResult.failed) await reload();
    return r;
  }

  @override
  void dispose() {
    _disposed = true;
    _reload.close();
    _timer.cancel();
    unawaited(_sub?.cancel());
    _alive = const [];
    _room = null;
    super.dispose();
  }

  @override
  String toString() => 'RoomController(…)';
}
