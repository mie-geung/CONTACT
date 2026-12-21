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

  Future<void> add(
    String envelopeId,
    int expiresAt, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).insert('processed', {
      'envelope_id': envelopeId,
      'expires_at': expiresAt,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int> count() async {
    final r = await _s.db.rawQuery('SELECT COUNT(*) AS n FROM processed');
    return r.first['n'] as int;
  }
}
