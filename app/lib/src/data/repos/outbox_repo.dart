// outbox 표: 아직 서버에 보내지 못한 봉투 바이트(PROTOCOL 11장 보내기).
//
// 봉투 바이트는 만료 칸 열쇠로 암호화해 둔다. 다시 보낼 때는 **저장한 바이트를 그대로** 쓰고
// 다시 암호화하지 않는다(같은 mk 로 다른 내용을 암호화하지 않게, 6.3).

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
  });

  final String id;
  final String roomId;
  final String msgId;
  final int ttl;
  final int expiresAt;
  final int attempts;
  final int nextTry;
}

class OutboxRepo {
  OutboxRepo(this._s);

  final Storage _s;

  Future<String> insert(OutboxDraft d, {DatabaseExecutor? ex}) async {
    final now = _s.nowMs();
    if (d.expiresAt <= now) throw const StorageException('already_expired');
    if (!allowedTtls.contains(d.ttl)) throw const StorageException('bad_ttl');
    final id = newRowId();
    final bucket = expiryBucketOf(d.expiresAt);
    await (ex ?? _s.db).insert('outbox', {
      'id': id,
      'room_id': d.roomId,
      'msg_id': d.msgId,
      'envelope': await _s.sealExpiring(
        bucket,
        'outbox',
        'envelope',
        id,
        d.envelope,
      ),
      'ttl': d.ttl,
      'expires_at': d.expiresAt,
      'exp_bucket': bucket,
      'attempts': 0,
      'next_try': d.nextTry ?? now,
      'created': now,
    });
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
  );

  /// 지금 보낼 차례인 살아 있는 행(먼저 넣은 것 먼저).
  Future<List<OutboxItem>> due() async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'outbox',
      where: 'expires_at > ? AND next_try <= ?',
      whereArgs: [now, now],
      orderBy: 'created, id',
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
      orderBy: 'created, id',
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
}
