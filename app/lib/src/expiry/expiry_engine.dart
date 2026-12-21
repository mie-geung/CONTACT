// 만료 엔진: 시간이 지난 것을 기기에서 지운다(PLAN 2.5, PROTOCOL 7·9·13장).
//
// `sweep()` 이 지우는 것:
// - 만료된 메시지(+ 사진 파일), outbox, 처리한 봉투 ID, 지난 시간 바꾸기 요청(rooms 의 pending 열)
// - opk 기록(valid_until + 7일), 받기 전용 세션(receive_only_since + 7일)
// - 세션 안 7일 지난 건너뛴 열쇠(S2 `pruneSkipped`, 세션 쓰기 규칙을 따름)
// - 끝난 만료 칸의 열쇠(그 칸의 행이 모두 지워진 뒤) + file_trash 다시 지우기
// 부르는 때: 앱 시작·앱이 앞으로 올 때(resume)·다음 만료 타이머. 백그라운드 청소는 v1 에 없다.
// 지운 것이 있으면 [ExpiryEngine.changes] 로 알린다(화면이 다시 그림).
//
// 화면은 이것과 별개로 그리기 직전에 `expires_at <= now` 인 것을 거른다([isVisible]).
//
// 타이머가 헛돌지 않게(S3 넓은 검정 1번): 칸 열쇠 지우기에 실패한 칸은 다시 시도할 때까지 기다리는
// 시간을 1분부터 두 배씩(최대 1시간) 늘리고, 그 전에는 마감 시각으로 치지 않는다. sweep 자체가
// 실패하거나 sweep 뒤에도 마감이 이미 지나 있으면(지우지 못한 것이 남음) 같은 방식으로 1초부터
// 늘린다. 그래서 무엇이 계속 실패해도 1초에 수백 번 sweep 하는 일이 없다.

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:sqflite/sqflite.dart';

import '../core/clock.dart';
import '../data/envelope_store.dart';
import '../data/expiry_keys.dart';
import '../data/repos/message_repo.dart';
import '../data/repos/opk_repo.dart';
import '../data/repos/session_repo.dart';
import '../data/repos/settings_repo.dart';
import '../data/secret_store.dart';
import '../data/storage.dart';

/// 하루(ms).
const int dayMs = 24 * 3600 * 1000;

/// 칸 열쇠 지우기 실패 뒤 처음 기다리는 시간(ms). 실패가 이어지면 두 배씩.
const int keyRetryBaseMs = 60 * 1000;

/// sweep 실패·지난 마감이 남았을 때 처음 기다리는 시간(ms). 이어지면 두 배씩.
const int overdueRetryBaseMs = 1000;

/// 다시 시도 간격의 최대(ms) = 1시간.
const int maxRetryMs = 3600 * 1000;

/// [base] 에서 시작해 [streak] 번째(1부터) 실패의 기다림(최대 [maxRetryMs]).
int backoffMs(int base, int streak) {
  var wait = base;
  for (var i = 1; i < streak && wait < maxRetryMs; i++) {
    wait *= 2;
  }
  return wait > maxRetryMs ? maxRetryMs : wait;
}

/// 화면에 그려도 되는지: `expires_at > now` 일 때만(경계 `==` 는 숨김, PROTOCOL 9장).
bool isVisible(int expiresAtMs, int nowMs) => expiresAtMs > nowMs;

/// [items] 중 아직 살아 있는 것만(그리기 직전 거름).
List<T> visibleOnly<T>(
  Iterable<T> items,
  int Function(T) expiresAtOf,
  Clock clock,
) {
  final now = clock.now().millisecondsSinceEpoch;
  return [
    for (final i in items)
      if (isVisible(expiresAtOf(i), now)) i,
  ];
}

/// sweep 한 번의 결과(개수만).
class SweepReport {
  SweepReport();

  int messages = 0;
  int outbox = 0;
  int processed = 0;
  int pendings = 0;
  int opks = 0;
  int sessions = 0;
  int prunedSessions = 0;
  int keys = 0;
  int files = 0;

  /// 화면에 보이는 것이 바뀌었는지.
  bool get visibleChanged =>
      messages > 0 || pendings > 0 || sessions > 0 || outbox > 0;
}

/// 정한 시각에 한 번 부르는 타이머(시계와 실제 타이머를 나눠 테스트하기 쉽게).
class DeadlineTimer {
  DeadlineTimer(this._clock);

  final Clock _clock;
  Timer? _timer;
  int? _deadline;

  /// 걸려 있는 시각(ms). 없으면 null.
  int? get deadline => _deadline;

  /// 기기 시계가 바뀌어도 너무 오래 놓치지 않도록 최대 한 시간마다 깬다.
  static const int maxWaitMs = 3600000;

  /// [deadlineMs] 에 [fire] 를 부른다(앞 타이머는 취소).
  void arm(int deadlineMs, void Function() fire) {
    cancel();
    final now = _clock.now().millisecondsSinceEpoch;
    var wait = deadlineMs - now;
    if (wait < 0) wait = 0;
    if (wait > maxWaitMs) wait = maxWaitMs;
    _deadline = deadlineMs;
    _timer = Timer(Duration(milliseconds: wait), () {
      _timer = null;
      _deadline = null;
      fire();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _deadline = null;
  }
}

/// 만료 엔진.
class ExpiryEngine {
  ExpiryEngine(this._s, {EnvelopeStore? envelopes})
    : _envelopes = envelopes ?? EnvelopeStore(_s),
      timer = DeadlineTimer(_s.clock);

  final Storage _s;
  final EnvelopeStore _envelopes;

  /// 다음 만료 타이머.
  final DeadlineTimer timer;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;

  // 지우기에 실패한 칸: 다음 시도 시각과 이어진 실패 횟수(메모리에만).
  final Map<int, ({int at, int streak})> _keyRetry = {};

  // 타이머로 깬 sweep 이 실패했거나 지난 마감이 남은 횟수(이어질 때만).
  int _overdueStreak = 0;

  int _sweeps = 0;

  /// 지금까지 sweep 한 횟수(타이머가 헛도는지 확인하는 테스트용).
  @visibleForTesting
  int get sweepCount => _sweeps;

  /// 지운 것이 있을 때마다 신호.
  Stream<void> get changes => _changes.stream;

  // sweep 끼리 겹치지 않게 한 줄로.
  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// 시간이 지난 것을 지운다.
  Future<SweepReport> sweep() => _serial(_sweep);

  Future<SweepReport> _sweep() async {
    _sweeps++;
    final now = _s.nowMs();
    final r = SweepReport();
    await _s.db.transaction((txn) async {
      await moveMessagePhotosToTrash(txn, 'expires_at <= ?', [now]);
      r.messages = await txn.delete(
        'messages',
        where: 'expires_at <= ?',
        whereArgs: [now],
      );
      r.outbox = await txn.delete(
        'outbox',
        where: 'expires_at <= ?',
        whereArgs: [now],
      );
      r.processed = await txn.delete(
        'processed',
        where: 'expires_at <= ?',
        whereArgs: [now],
      );
      r.pendings = await txn.rawUpdate(
        'UPDATE rooms SET pending_req = NULL, pending_to = NULL, '
        'pending_from_me = NULL, pending_expires_at = NULL '
        'WHERE pending_expires_at IS NOT NULL AND pending_expires_at <= ?',
        [now],
      );
      r.opks = await txn.delete(
        'opks',
        where: 'valid_until + ? <= ?',
        whereArgs: [opkKeepAfterValidMs, now],
      );
      r.sessions = await txn.delete(
        'sessions',
        where: 'send_candidate = 0 AND receive_only_since + ? <= ?',
        whereArgs: [receiveOnlyKeepMs, now],
      );
    });
    // 파일 지우기는 커밋 뒤에.
    r.files = await _s.fileTrash.retry();
    r.prunedSessions = await _envelopes.pruneSkippedKeys(now);
    r.keys = await _deleteFinishedBucketKeys(now);
    if (r.visibleChanged && !_changes.isClosed) _changes.add(null);
    return r;
  }

  // 칸 [bucket] 에 열쇠가 필요한 행(암호화한 열이 있는 행)이 하나도 없는가.
  // 내용 없는 표시 줄(body·photo_key 가 둘 다 NULL)은 열쇠가 필요 없으므로 세지 않는다(S3 최종 검정 F1).
  Future<bool> _bucketEmpty(DatabaseExecutor? ex, int bucket) async {
    final rows = await (ex ?? _s.db).rawQuery(
      'SELECT 1 FROM messages WHERE exp_bucket = ? AND $messageNeedsKeySql '
      'UNION ALL SELECT 1 FROM outbox WHERE exp_bucket = ? LIMIT 1',
      [bucket, bucket],
    );
    return rows.isEmpty;
  }

  // 끝난 칸(now ≥ (칸+1)×1시간)의 열쇠를, 그 칸의 행이 없을 때 지운다. 행 삭제는 이미 커밋됨.
  // 칸 목록은 DB 표에서 얻는다(보관함 값을 읽지 않음). 실패한 칸은 [_keyRetry] 에 적어 둔다.
  Future<int> _deleteFinishedBucketKeys(int now) async {
    var n = 0;
    for (final b in await _s.expiryKeys.knownBuckets()) {
      if (now < expiryBucketEndMs(b)) continue;
      final retry = _keyRetry[b];
      if (retry != null && now < retry.at) continue;
      final deleted = await _s.expiryKeys.deleteKey(
        b,
        stillEmpty: (ex) => _bucketEmpty(ex, b),
      );
      if (deleted) {
        _keyRetry.remove(b);
        n++;
      } else {
        final streak = (retry?.streak ?? 0) + 1;
        _keyRetry[b] = (
          at: now + backoffMs(keyRetryBaseMs, streak),
          streak: streak,
        );
      }
    }
    return n;
  }

  /// 앱 시작 때 칸 열쇠와 DB 를 맞춘다(아직 아무것도 쓰기 전에 부른다).
  /// 1. 칸 목록 표에 있는데 짝 행이 없는 칸의 열쇠는 지운다(미래 칸도 — 시작 때는 아직 쓰는
  ///    일이 없으므로).
  /// 2. 열쇠가 **없는** 칸의 행 중 암호화한 열이 있는 행(내용·사진 열쇠가 있는 메시지, 모든
  ///    outbox 봉투)은 읽을 수 없으므로 지운다. 내용 없는 표시 줄은 열쇠가 필요 없어 남긴다
  ///    (S3 최종 검정 F1). 열쇠 읽기 오류인 칸은 그대로 둔다.
  /// 3. 행과 열쇠가 다 있는데 목록 표에 빠진 칸은 표에 채운다.
  /// 보관함 전체 목록은 읽지 않는다(비밀 값이 모두 풀리므로, S3 넓은 검정 2번).
  Future<({int keys, int rows})> reconcileKeys() => _serial(() async {
    final known = await _s.expiryKeys.knownBuckets();
    final rowBuckets = {
      for (final r in await _s.db.rawQuery(
        'SELECT exp_bucket AS b FROM messages WHERE $messageNeedsKeySql '
        'UNION SELECT exp_bucket AS b FROM outbox',
      ))
        r['b'] as int,
    };
    var keys = 0;
    for (final b in known.difference(rowBuckets)) {
      if (await _s.expiryKeys.deleteKey(
        b,
        stillEmpty: (ex) => _bucketEmpty(ex, b),
      )) {
        keys++;
      }
    }
    var rows = 0;
    for (final b in rowBuckets) {
      try {
        if (await _s.expiryKeys.keyForRead(b) != null) {
          if (!known.contains(b)) await _s.expiryKeys.register(b);
          continue;
        }
      } on SecretStoreException {
        if (!known.contains(b)) await _s.expiryKeys.register(b);
        continue; // 읽기 오류는 "없음"이 아니다: 지우지 않는다.
      }
      await _s.db.transaction((txn) async {
        // 열쇠가 필요한 행만 지운다. 내용 없는 표시 줄은 열쇠 없이도 온전하므로 남긴다(F1).
        const where = 'exp_bucket = ? AND $messageNeedsKeySql';
        await moveMessagePhotosToTrash(txn, where, [b]);
        rows += await txn.delete('messages', where: where, whereArgs: [b]);
        rows += await txn.delete(
          'outbox',
          where: 'exp_bucket = ?',
          whereArgs: [b],
        );
      });
    }
    if (rows > 0) await _s.fileTrash.retry();
    if (rows > 0 && !_changes.isClosed) _changes.add(null);
    return (keys: keys, rows: rows);
  });

  /// 다음에 무엇인가 사라질 시각(ms). 없으면 null.
  /// 가장 이른 메시지·outbox·처리한 봉투 만료, 요청 만료, opk·받기 전용 세션 기한, 건너뛴 열쇠
  /// 정리 때, 열쇠가 남은 칸의 끝(지우기에 실패한 칸은 다음 시도 시각).
  Future<int?> nextDeadline() async {
    final r = await _s.db.rawQuery(
      'SELECT MIN(t) AS t FROM ('
      ' SELECT MIN(expires_at) AS t FROM messages'
      ' UNION ALL SELECT MIN(expires_at) FROM outbox'
      ' UNION ALL SELECT MIN(expires_at) FROM processed'
      ' UNION ALL SELECT MIN(pending_expires_at) FROM rooms'
      ' UNION ALL SELECT MIN(valid_until) + ? FROM opks'
      ' UNION ALL SELECT MIN(receive_only_since) + ? FROM sessions'
      '   WHERE send_candidate = 0'
      ' UNION ALL SELECT MIN(prune_at) FROM sessions'
      ')',
      [opkKeepAfterValidMs, receiveOnlyKeepMs],
    );
    var next = r.first['t'] as int?;
    for (final b in await _s.expiryKeys.knownBuckets()) {
      var at = expiryBucketEndMs(b);
      final retry = _keyRetry[b];
      if (retry != null && retry.at > at) at = retry.at;
      if (next == null || at < next) next = at;
    }
    return next;
  }

  /// 다음 만료에 타이머를 건다. 깨면 sweep 하고 다시 건다.
  Future<void> scheduleNext() async {
    if (_disposed) return;
    final next = await nextDeadline();
    if (_disposed) return;
    if (next == null) {
      timer.cancel();
      return;
    }
    timer.arm(next, () {
      unawaited(_onTimer());
    });
  }

  Future<void> _onTimer() async {
    if (_disposed) return;
    var ok = false;
    try {
      await sweep();
      ok = true;
    } catch (_) {
      // 아래에서 기다렸다가 다시(오류 내용은 남기지 않음).
    }
    if (_disposed) return;
    final int? next;
    try {
      next = await nextDeadline();
    } catch (_) {
      _armBackoff();
      return;
    }
    if (_disposed) return;
    if (!ok || (next != null && next <= _s.nowMs())) {
      // 방금 sweep 했는데도 지난 마감이 남았다(지우지 못한 것) → 바로 다시 깨지 않는다.
      _armBackoff();
      return;
    }
    _overdueStreak = 0;
    if (next == null) {
      timer.cancel();
    } else {
      timer.arm(next, () {
        unawaited(_onTimer());
      });
    }
  }

  void _armBackoff() {
    _overdueStreak++;
    timer.arm(_s.nowMs() + backoffMs(overdueRetryBaseMs, _overdueStreak), () {
      unawaited(_onTimer());
    });
  }

  /// 앱이 앞으로 왔을 때(resume): sweep → (하루 한 번) VACUUM → 타이머.
  Future<void> onResume() async {
    await sweep();
    await maybeVacuum();
    await scheduleNext();
  }

  /// 마지막 VACUUM 에서 하루가 지났으면 VACUUM(트랜잭션 밖, 앱이 앞에 있을 때 부른다).
  /// 했으면 true.
  Future<bool> maybeVacuum() => _serial(() async {
    final now = _s.nowMs();
    final last = await _s.settings.getInt(SettingKeys.lastVacuum);
    if (last != null && now - last < dayMs && now >= last) return false;
    await _s.db.execute('VACUUM');
    await _s.settings.setInt(SettingKeys.lastVacuum, now);
    return true;
  });

  /// 타이머·스트림을 닫는다.
  Future<void> dispose() async {
    _disposed = true;
    timer.cancel();
    await _changes.close();
  }
}
