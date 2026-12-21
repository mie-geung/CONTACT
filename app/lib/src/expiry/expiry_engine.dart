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

import 'dart:async';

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

  Future<bool> _bucketEmpty(int bucket) async {
    final rows = await _s.db.rawQuery(
      'SELECT 1 FROM messages WHERE exp_bucket = ? '
      'UNION ALL SELECT 1 FROM outbox WHERE exp_bucket = ? LIMIT 1',
      [bucket, bucket],
    );
    return rows.isEmpty;
  }

  // 끝난 칸(now ≥ (칸+1)×1시간)의 열쇠를, 그 칸의 행이 없을 때 지운다. 행 삭제는 이미 커밋됨.
  Future<int> _deleteFinishedBucketKeys(int now) async {
    final Set<int> buckets;
    try {
      buckets = await _s.expiryKeys.storedBuckets();
    } on SecretStoreException {
      return 0; // 다음 sweep 에서 다시.
    }
    var n = 0;
    for (final b in buckets) {
      if (now < expiryBucketEndMs(b)) continue;
      if (await _s.expiryKeys.deleteKey(b, stillEmpty: () => _bucketEmpty(b))) {
        n++;
      }
    }
    return n;
  }

  /// 앱 시작 때 칸 열쇠와 DB 를 맞춘다(아직 아무것도 쓰기 전에 부른다).
  /// 1. 짝 행이 없는 칸 열쇠는 지운다(미래 칸도 — 시작 때는 아직 쓰는 일이 없으므로).
  /// 2. 열쇠가 **없는** 칸의 행은 읽을 수 없으므로 지운다. 열쇠 읽기 오류인 칸은 그대로 둔다.
  Future<({int keys, int rows})> reconcileKeys() => _serial(() async {
    final Set<int> stored;
    try {
      stored = await _s.expiryKeys.storedBuckets();
    } on SecretStoreException {
      return (keys: 0, rows: 0);
    }
    final rowBuckets = {
      for (final r in await _s.db.rawQuery(
        'SELECT exp_bucket AS b FROM messages '
        'UNION SELECT exp_bucket AS b FROM outbox',
      ))
        r['b'] as int,
    };
    var keys = 0;
    for (final b in stored.difference(rowBuckets)) {
      if (await _s.expiryKeys.deleteKey(b, stillEmpty: () => _bucketEmpty(b))) {
        keys++;
      }
    }
    var rows = 0;
    for (final b in rowBuckets) {
      try {
        if (await _s.expiryKeys.keyForRead(b) != null) continue;
      } on SecretStoreException {
        continue; // 읽기 오류는 "없음"이 아니다: 지우지 않는다.
      }
      await _s.db.transaction((txn) async {
        await moveMessagePhotosToTrash(txn, 'exp_bucket = ?', [b]);
        rows += await txn.delete(
          'messages',
          where: 'exp_bucket = ?',
          whereArgs: [b],
        );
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
  /// 가장 이른 메시지·outbox·처리한 봉투 만료, 요청 만료, opk·받기 전용 세션 기한, 열쇠가 남은
  /// 칸의 끝.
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
      ')',
      [opkKeepAfterValidMs, receiveOnlyKeepMs],
    );
    var next = r.first['t'] as int?;
    try {
      for (final b in await _s.expiryKeys.storedBuckets()) {
        final end = expiryBucketEndMs(b);
        if (next == null || end < next) next = end;
      }
    } on SecretStoreException {
      // 열쇠 목록을 못 읽으면 행 기준 시각만 쓴다(최대 한 시간 뒤 다시 깸).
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
    try {
      await sweep();
    } finally {
      await scheduleNext();
    }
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
