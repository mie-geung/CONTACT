// sessions 표: 상대와의 암호 세션 상태(`db_key` 로 암호화, PROTOCOL 7·13장).
//
// 한 상대에 세션이 여럿일 수 있다(동시 연결·재연결). 기본 키는 세션 id 다.
// - send_candidate = 1: 보내기 후보. 같은 상대·같은 시작자의 후보는 하나뿐(DB 고유 색인이 막음).
// - send_candidate = 0: 받기 전용. receive_only_since + 7일에 sweep 이 지운다.
//
// 세션 상태 쓰기 규칙(PROTOCOL 13장, mk 재사용 막기):
// 1. 한 상대의 "읽기 → 바꾸기 → 쓰기"는 `Storage.peerLocks` 로 한 줄로 세운다(envelope_store.dart).
// 2. 쓸 때 `WHERE id = ? AND ver = ?` 로 읽을 때의 판이 그대로인지 확인하고, 아니면
//    [StaleSessionException] 으로 트랜잭션 전체를 되돌린다.
// DB 에서 읽을 때는 `restoreSession`(시작자 ID·DHs 공개 열쇠까지 확인)을 쓰고, 실패하면 그 세션을
// 쓰지 않는다(지우지 않고 settings 의 개수만 셈, 내용은 로그에 남기지 않음).

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../crypto/bytes.dart';
import '../../crypto/crypto_failure.dart';
import '../../crypto/session.dart';
import '../field_cipher.dart';
import '../storage.dart';
import 'settings_repo.dart';

/// 읽은 뒤 다른 쪽이 먼저 바꾼 세션을 쓰려 했다(뒤늦은 쓰기). 저장은 되돌려졌다.
class StaleSessionException implements Exception {
  const StaleSessionException();

  @override
  String toString() => 'StaleSessionException';
}

/// 받기 전용 세션을 남겨 두는 기간(7일, PROTOCOL 7장).
const int receiveOnlyKeepMs = 7 * 24 * 3600 * 1000;

/// DB 에서 읽은 세션과 그 판.
class StoredSession {
  const StoredSession({
    required this.id,
    required this.contactId,
    required this.session,
    required this.ver,
    required this.sendCandidate,
    required this.receiveOnlySince,
  });

  final String id;
  final String contactId;
  final Session session;

  /// 읽었을 때의 판 번호. 쓸 때 이 값이 그대로여야 한다.
  final int ver;
  final bool sendCandidate;
  final int? receiveOnlySince;

  @override
  String toString() => 'StoredSession($id, ver: $ver, …)';
}

class SessionRepo {
  SessionRepo(this._s);

  final Storage _s;

  Future<StoredSession?> _row(
    Map<String, Object?> r,
    DatabaseExecutor? ex,
  ) async {
    final id = r['id'] as String;
    Uint8List? plain;
    try {
      plain = await _s.openLong(
        'sessions',
        'state',
        id,
        r['state'] as Uint8List,
      );
      final session = await restoreSession(plain);
      return StoredSession(
        id: id,
        contactId: r['contact_id'] as String,
        session: session,
        ver: r['ver'] as int,
        sendCandidate: r['send_candidate'] == 1,
        receiveOnlySince: r['receive_only_since'] as int?,
      );
    } on CryptoFailure {
      // 되살리지 못한 세션은 쓰지 않는다. 지우지는 않고 개수만 센다.
      await _s.settings.increment(SettingKeys.sessionRestoreFailures, ex: ex);
      return null;
    } finally {
      if (plain != null) wipe(plain);
    }
  }

  /// 세션 하나. 없거나 되살리지 못하면 null.
  Future<StoredSession?> load(String id, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'sessions',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _row(rows.first, ex);
  }

  /// 상대의 세션들(되살린 것만). [candidatesOnly] 면 보내기 후보만.
  Future<List<StoredSession>> listForContact(
    String contactId, {
    bool candidatesOnly = false,
    DatabaseExecutor? ex,
  }) async {
    final rows = await (ex ?? _s.db).query(
      'sessions',
      where: candidatesOnly
          ? 'contact_id = ? AND send_candidate = 1'
          : 'contact_id = ?',
      whereArgs: [contactId],
      orderBy: 'created, id',
    );
    return [for (final r in rows) ?await _row(r, ex)];
  }

  /// 보낼 세션을 고른다(보내기 후보만 모아 S2 `chooseSendSession`). 없으면 null.
  Future<StoredSession?> chooseForSend(
    String contactId, {
    DatabaseExecutor? ex,
  }) async {
    final c = await listForContact(contactId, candidatesOnly: true, ex: ex);
    if (c.isEmpty) return null;
    final chosen = chooseSendSession([for (final s in c) s.session]);
    final out = c.firstWhere((s) => identical(s.session, chosen));
    for (final s in c) {
      if (!identical(s, out)) s.session.ratchet.destroy();
    }
    return out;
  }

  /// 모든 세션 id 와 상대 잠금 이름(sweep 의 건너뛴 열쇠 정리용).
  Future<List<({String id, String lockKey})>> allWithLockKeys() async {
    final rows = await _s.db.rawQuery(
      'SELECT s.id AS id, c.device_id AS device_id '
      'FROM sessions s JOIN contacts c ON c.id = s.contact_id',
    );
    return [
      for (final r in rows)
        (
          id: r['id'] as String,
          lockKey: peerLockKey(r['device_id'] as Uint8List),
        ),
    ];
  }

  /// 새 세션을 넣는다(트랜잭션 [txn] 안에서). 같은 상대·같은 시작자의 보내기 후보가 있으면
  /// 그것을 받기 전용으로 돌린다. [retireOthers] 면(재연결, PROTOCOL 7장) 그 상대의 다른 후보도
  /// 모두 받기 전용으로 돌린다 — 같은 트랜잭션이므로 후보가 둘인 순간이 없다.
  Future<String> insert(
    DatabaseExecutor txn, {
    required String contactId,
    required Session session,
    bool retireOthers = false,
  }) async {
    final now = _s.nowMs();
    final initiator = Uint8List.fromList(session.initiatorDeviceId);
    await txn.update(
      'sessions',
      {'send_candidate': 0, 'receive_only_since': now},
      where: retireOthers
          ? 'contact_id = ? AND send_candidate = 1'
          : 'contact_id = ? AND send_candidate = 1 AND initiator_device_id = ?',
      whereArgs: retireOthers ? [contactId] : [contactId, initiator],
    );
    final id = newRowId();
    await txn.insert('sessions', {
      'id': id,
      'contact_id': contactId,
      'initiator_device_id': initiator,
      'state': await _seal(id, session),
      'send_candidate': 1,
      'receive_only_since': null,
      'ver': 1,
      'created': now,
    });
    return id;
  }

  Future<Uint8List> _seal(String id, Session session) async {
    final plain = session.toBytes();
    try {
      return await _s.sealLong('sessions', 'state', id, plain);
    } finally {
      wipe(plain);
    }
  }

  /// 세션 상태를 쓴다. 판이 [expectedVer] 가 아니면 [StaleSessionException]. 새 판을 돌려준다.
  Future<int> updateState(
    DatabaseExecutor txn, {
    required String id,
    required int expectedVer,
    required Session session,
  }) async {
    final box = await _seal(id, session);
    final n = await txn.rawUpdate(
      'UPDATE sessions SET state = ?, ver = ver + 1 WHERE id = ? AND ver = ?',
      [box, id, expectedVer],
    );
    if (n != 1) throw const StaleSessionException();
    return expectedVer + 1;
  }

  /// 받기 전용으로 돌린다(판도 올림: 이 세션을 읽어 둔 다른 일이 보내기 후보로 착각해 쓰지 않게).
  Future<void> markReceiveOnly(DatabaseExecutor txn, String id) async {
    await txn.rawUpdate(
      'UPDATE sessions SET send_candidate = 0, receive_only_since = ?, '
      'ver = ver + 1 WHERE id = ? AND send_candidate = 1',
      [_s.nowMs(), id],
    );
  }

  Future<void> delete(String id, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).delete('sessions', where: 'id = ?', whereArgs: [id]);
  }
}

/// 상대 device_id → 잠금 이름.
String peerLockKey(List<int> deviceId) =>
    deviceId.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
