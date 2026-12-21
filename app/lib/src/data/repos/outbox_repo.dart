// outbox 표: 아직 서버에 보내지 못한 봉투 바이트(PROTOCOL 11장 보내기).
//
// 봉투 바이트는 만료 칸 열쇠로 암호화해 둔다. 다시 보낼 때는 **저장한 바이트를 그대로** 쓰고
// 다시 암호화하지 않는다(같은 mk 로 다른 내용을 암호화하지 않게, 6.3).
//
// 순서(S6a, S5 최종 검정 F1): 행마다 넣은 순서 번호 `seq` 를 두고 늘 `seq` 순으로 읽는다. 번호는 **같은 INSERT
// 문 안에서** `지금 가장 큰 번호 + 1` 로 정한다(따로 읽고 쓰면 동시에 넣을 때 같은 번호가 될 수 있음).
// 넣은 시각(ms)만으로는 같은 ms 에 들어간 hello 와 글의 순서를 알 수 없었다. outbox 가 비면 1부터 다시
// 시작해도 된다(있는 행 사이의 순서만 뜻이 있음).

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../crypto/crypto_failure.dart';
import '../expiry_keys.dart';
import '../field_cipher.dart';
import '../secret_store.dart';
import '../storage.dart';
import 'room_repo.dart';

/// 새 outbox 행.
class OutboxDraft {
  const OutboxDraft({
    required this.roomId,
    required this.msgId,
    required this.envelope,
    required this.ttl,
    required this.expiresAt,
    this.nextTry,
  });

  final String roomId;
  final String msgId;

  /// 서버에 보낼 봉인 바이트(`body`).
  final Uint8List envelope;
  final int ttl;
  final int expiresAt;

  /// 처음 보낼 시각(없으면 지금).
  final int? nextTry;
}

/// outbox 행의 겉 정보(봉투 바이트는 [OutboxRepo.envelope] 로 따로 읽음).
class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.roomId,
    required this.msgId,
    required this.ttl,
    required this.expiresAt,
    required this.attempts,
    required this.nextTry,
    required this.seq,
  });

  final String id;
  final String roomId;
  final String msgId;
  final int ttl;
  final int expiresAt;
  final int attempts;
  final int nextTry;

  /// 넣은 순서 번호(같은 방 안에서는 이 순서로만 보냄).
  final int seq;
}

class OutboxRepo {
  OutboxRepo(this._s);

  final Storage _s;

  Future<String> insert(OutboxDraft d, {DatabaseExecutor? ex}) async {
    final now = _s.nowMs();
    _s.checkExpiresAt(d.expiresAt);
    if (!allowedTtls.contains(d.ttl)) throw const StorageException('bad_ttl');
    final id = newRowId();
    final bucket = expiryBucketOf(d.expiresAt);
    final sealed = await _s.sealExpiring(
      bucket,
      'outbox',
      'envelope',
      id,
      d.envelope,
      ex: ex,
    );
    // seq 는 같은 문장 안에서 정한다(읽고 따로 쓰지 않음).
    await (ex ?? _s.db).rawInsert(
      'INSERT INTO outbox(id, room_id, msg_id, envelope, ttl, expires_at, '
      'exp_bucket, attempts, next_try, created, seq) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?, '
      '(SELECT COALESCE(MAX(seq), 0) + 1 FROM outbox))',
      [
        id,
        d.roomId,
        d.msgId,
        sealed,
        d.ttl,
        d.expiresAt,
        bucket,
        d.nextTry ?? now,
        now,
      ],
    );
    return id;
  }

  OutboxItem _item(Map<String, Object?> r) => OutboxItem(
    id: r['id'] as String,
    roomId: r['room_id'] as String,
    msgId: r['msg_id'] as String,
    ttl: r['ttl'] as int,
    expiresAt: r['expires_at'] as int,
    attempts: r['attempts'] as int,
    nextTry: r['next_try'] as int,
    seq: r['seq'] as int,
  );

  /// 지금 보낼 차례인 살아 있는 행(먼저 넣은 것 먼저).
  Future<List<OutboxItem>> due() async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'outbox',
      where: 'expires_at > ? AND next_try <= ?',
      whereArgs: [now, now],
      orderBy: 'seq, id',
    );
    return [
      for (final r in rows)
        if ((r['expires_at'] as int) > now) _item(r),
    ];
  }

  /// 살아 있는 모든 행.
  Future<List<OutboxItem>> all() async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'outbox',
      where: 'expires_at > ?',
      whereArgs: [now],
      orderBy: 'seq, id',
    );
    return [
      for (final r in rows)
        if ((r['expires_at'] as int) > now) _item(r),
    ];
  }

  /// 저장한 봉투 바이트(처음과 같은 바이트). 없거나 만료·열쇠 없음·읽기 오류면 null.
  Future<Uint8List?> envelope(String id) async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'outbox',
      where: 'id = ? AND expires_at > ?',
      whereArgs: [id, now],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    if ((r['expires_at'] as int) <= now) return null;
    try {
      return await _s.openExpiring(
        r['exp_bucket'] as int,
        'outbox',
        'envelope',
        id,
        r['envelope'] as Uint8List,
      );
    } on SecretStoreException {
      return null;
    } on CryptoFailure {
      return null;
    }
  }

  /// 한 번 보내 보았다: 횟수 +1, 다음 시도 시각.
  Future<void> markAttempt(String id, int nextTry) async {
    await _s.db.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, next_try = ? WHERE id = ?',
      [nextTry, id],
    );
  }

  /// 보냈거나 다시 보내지 않을 때 지운다.
  Future<void> delete(String id, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).delete('outbox', where: 'id = ?', whereArgs: [id]);
  }

  /// 방의 모든 행을 지운다(상대가 서버에서 사라짐 — 보내도 같은 404). 지운 수.
  Future<int> deleteByRoom(String roomId, {DatabaseExecutor? ex}) =>
      (ex ?? _s.db).delete('outbox', where: 'room_id = ?', whereArgs: [roomId]);

  /// 메시지 하나([msgId])의 행을 지운다(모두에게서 지우기 — 아직 안 나간 것은 보내지 않음). 지운 수.
  Future<int> deleteByMsgId(
    String roomId,
    String msgId, {
    DatabaseExecutor? ex,
  }) => (ex ?? _s.db).delete(
    'outbox',
    where: 'room_id = ? AND msg_id = ?',
    whereArgs: [roomId, msgId],
  );

  /// 메시지 하나([msgId])의 행이 아직 있는지(살아 있는 것만).
  Future<bool> hasMsgId(
    String roomId,
    String msgId, {
    DatabaseExecutor? ex,
  }) async {
    final rows = await (ex ?? _s.db).query(
      'outbox',
      columns: ['id'],
      where: 'room_id = ? AND msg_id = ? AND expires_at > ?',
      whereArgs: [roomId, msgId, _s.nowMs()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 방의 행들을 지금 바로 보낼 차례로 되돌린다(사용자의 "다시 보내기": 기다림 없이, 횟수 0부터).
  Future<void> resetRoom(String roomId) async {
    await _s.db.update(
      'outbox',
      {'next_try': _s.nowMs(), 'attempts': 0},
      where: 'room_id = ?',
      whereArgs: [roomId],
    );
  }
}
