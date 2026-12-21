// opks 표: 내 카드(QR·초대)에 넣은 1회용 열쇠(opk) 기록(PROTOCOL 5.3·6.2·7장).
//
// - 비밀 열쇠(priv)는 `db_key` 로 암호화하고, "사용됨"이 되는 **같은 트랜잭션에서** NULL 로
//   지운다(앞으로의 비밀: 나중에 기기를 뺏겨도 이 opk 로 만든 세션을 되살릴 수 없게).
// - 같은 (sender_sign_pub, ek_pub) 의 다음 type 0x02 를 이미 만든 세션으로 열 수 있도록
//   used_by_sign_pub·used_ek·session_id 는 valid_until + 7일까지 남긴다(그 뒤 sweep 이 지움).

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../crypto/b64u.dart';
import '../../crypto/bytes.dart';
import '../../crypto/primitives.dart';
import '../../crypto/session.dart';
import '../storage.dart';
import 'room_repo.dart';

/// opk 기록을 남겨 두는 기간(유효 기한 뒤 7일).
const int opkKeepAfterValidMs = 7 * 24 * 3600 * 1000;

/// 카드 종류(표의 kind 열).
enum OpkKind { qr, invite }

/// 찾은 opk 와 그것으로 만든 세션 id(사용됨일 때).
class StoredOpk {
  const StoredOpk({required this.record, required this.sessionId});

  /// S2 `receivePrekey` 에 그대로 넘기는 기록.
  final OpkRecord record;
  final String? sessionId;
}

class OpkRepo {
  OpkRepo(this._s);

  final Storage _s;

  static String _id(List<int> opkId) => b64uEncode(opkId);

  /// 새 opk 를 저장한다(카드를 만들 때).
  Future<void> insert({
    required List<int> opkId,
    required DhKeyPair keyPair,
    required OpkKind kind,
    required int cardTtl,
    required int validUntil,
    DatabaseExecutor? ex,
  }) async {
    if (opkId.length != 16) throw const StorageException('bad_opk');
    if (!allowedTtls.contains(cardTtl)) throw const StorageException('bad_ttl');
    final id = _id(opkId);
    final priv = keyPair.privateKey.copyBytes();
    try {
      await (ex ?? _s.db).insert('opks', {
        'opk_id': id,
        'priv': await _s.sealLong('opks', 'priv', id, priv),
        'kind': kind.name,
        'card_ttl': cardTtl,
        'valid_until': validUntil,
        'created': _s.nowMs(),
      });
    } finally {
      wipe(priv);
    }
  }

  /// opk_id 로 찾아 S2 `OpkRecord` 를 만든다. 없거나 남겨 둘 기간이 지났으면 null.
  Future<StoredOpk?> find(List<int> opkId, {DatabaseExecutor? ex}) async {
    if (opkId.length != 16) return null;
    final id = _id(opkId);
    final rows = await (ex ?? _s.db).query(
      'opks',
      where: 'opk_id = ? AND valid_until + ? > ?',
      whereArgs: [id, opkKeepAfterValidMs, _s.nowMs()],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final privBox = r['priv'] as Uint8List?;
    DhKeyPair? pair;
    if (privBox != null) {
      final priv = await _s.openLong('opks', 'priv', id, privBox);
      try {
        pair = await x25519KeyPairFromPrivate(priv);
      } finally {
        wipe(priv);
      }
    }
    return StoredOpk(
      record: OpkRecord(
        opkId: opkId,
        keyPair: pair,
        validUntilMs: r['valid_until'] as int,
        cardTtl: r['card_ttl'] as int,
        usedBySignPub: r['used_by_sign_pub'] as Uint8List?,
        usedEk: r['used_ek'] as Uint8List?,
      ),
      sessionId: r['session_id'] as String?,
    );
  }

  /// "사용됨"으로 표시하고 비밀 열쇠를 지운다(트랜잭션 [txn] 안에서).
  /// 아직 쓰이지 않은 opk 일 때만 바뀐다. 바뀌지 않았으면 [StorageException]('opk_used').
  Future<void> markUsed(
    DatabaseExecutor txn, {
    required List<int> opkId,
    required List<int> usedBySignPub,
    required List<int> usedEk,
    required String sessionId,
  }) async {
    final n = await txn.rawUpdate(
      'UPDATE opks SET priv = NULL, used_by_sign_pub = ?, used_ek = ?, '
      'session_id = ? WHERE opk_id = ? AND used_by_sign_pub IS NULL',
      [
        Uint8List.fromList(usedBySignPub),
        Uint8List.fromList(usedEk),
        sessionId,
        _id(opkId),
      ],
    );
    if (n != 1) throw const StorageException('opk_used');
  }

  /// 저장된 opk 개수(테스트·점검용).
  Future<int> count() async {
    final r = await _s.db.rawQuery('SELECT COUNT(*) AS n FROM opks');
    return r.first['n'] as int;
  }
}
