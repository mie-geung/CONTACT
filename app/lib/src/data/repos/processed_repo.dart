// processed 표: 이미 처리한 봉투 ID(같은 봉투가 다시 오면 ack 만, PROTOCOL 11장 받기 2).
// 봉투 만료(expires_at)가 지나면 sweep 이 지운다(그 뒤에는 서버도 그 봉투를 다시 주지 않음).

import 'package:sqflite/sqflite.dart';

import '../storage.dart';

class ProcessedRepo {
  ProcessedRepo(this._s);

  final Storage _s;

  Future<bool> contains(String envelopeId, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'processed',
      columns: ['envelope_id'],
      where: 'envelope_id = ?',
      whereArgs: [envelopeId],
    );
    return rows.isNotEmpty;
  }

  /// 처리한 봉투 ID 를 둔다. 만료가 [maxExpiryAheadMs] 보다 멀면 그 한계로 줄인다(서버도 그 전에
  /// 봉투를 지우므로 더 오래 둘 까닭이 없다. 받기 트랜잭션을 실패시키지 않으려고 거부 대신 줄임).
  Future<void> add(
    String envelopeId,
    int expiresAt, {
    DatabaseExecutor? ex,
  }) async {
    final limit = _s.nowMs() + maxExpiryAheadMs;
    await (ex ?? _s.db).insert('processed', {
      'envelope_id': envelopeId,
      'expires_at': expiresAt > limit ? limit : expiresAt,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int> count() async {
    final r = await _s.db.rawQuery('SELECT COUNT(*) AS n FROM processed');
    return r.first['n'] as int;
  }
}
