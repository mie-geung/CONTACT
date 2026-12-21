// contacts 표: 친구(상대 기기). 이름·배달 토큰은 `db_key` 로 암호화한다.
//
// 공개 열쇠(sign_pub·dh_pub)와 device_id 는 비밀이 아니므로 그대로 둔다(찾기에 씀).

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../field_cipher.dart';
import '../storage.dart';
import 'message_repo.dart';
import 'session_repo.dart';

/// 새 친구.
class ContactDraft {
  const ContactDraft({
    required this.deviceId,
    required this.signPub,
    required this.dhPub,
    required this.name,
    this.deliveryToken,
  });

  final Uint8List deviceId;
  final Uint8List signPub;
  final Uint8List dhPub;
  final String name;
  final Uint8List? deliveryToken;
}

/// 저장된 친구.
class Contact {
  const Contact({
    required this.id,
    required this.deviceId,
    required this.signPub,
    required this.dhPub,
    required this.name,
    required this.deliveryToken,
    required this.blocked,
    required this.created,
  });

  final String id;
  final Uint8List deviceId;
  final Uint8List signPub;
  final Uint8List dhPub;
  final String name;
  final Uint8List? deliveryToken;
  final bool blocked;
  final int created;

  /// 잠금(상대마다 한 줄) 이름.
  String get lockKey => peerLockKey(deviceId);

  @override
  String toString() => 'Contact($id, blocked: $blocked, …)';
}

class ContactRepo {
  ContactRepo(this._s);

  final Storage _s;

  /// 새 친구를 넣고 행 ID 를 돌려준다.
  Future<String> insert(ContactDraft d, {DatabaseExecutor? ex}) async {
    final id = newRowId();
    await (ex ?? _s.db).insert('contacts', {
      'id': id,
      'device_id': d.deviceId,
      'sign_pub': d.signPub,
      'dh_pub': d.dhPub,
      'name': await _s.sealLong('contacts', 'name', id, utf8.encode(d.name)),
      'delivery_token': d.deliveryToken == null
          ? null
          : await _s.sealLong(
              'contacts',
              'delivery_token',
              id,
              d.deliveryToken!,
            ),
      'blocked': 0,
      'created': _s.nowMs(),
    });
    return id;
  }

  Future<Contact> _row(Map<String, Object?> r) async {
    final id = r['id'] as String;
    final token = r['delivery_token'] as Uint8List?;
    return Contact(
      id: id,
      deviceId: r['device_id'] as Uint8List,
      signPub: r['sign_pub'] as Uint8List,
      dhPub: r['dh_pub'] as Uint8List,
      name: utf8.decode(
        await _s.openLong('contacts', 'name', id, r['name'] as Uint8List),
      ),
      deliveryToken: token == null
          ? null
          : await _s.openLong('contacts', 'delivery_token', id, token),
      blocked: r['blocked'] == 1,
      created: r['created'] as int,
    );
  }

  Future<Contact?> get(String id, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'contacts',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _row(rows.first);
  }

  Future<Contact?> byDeviceId(
    List<int> deviceId, {
    DatabaseExecutor? ex,
  }) async {
    final rows = await (ex ?? _s.db).query(
      'contacts',
      where: 'device_id = ?',
      whereArgs: [Uint8List.fromList(deviceId)],
    );
    return rows.isEmpty ? null : _row(rows.first);
  }

  /// 차단했는지(이름을 풀지 않고 빨리 본다). 없으면 false.
  Future<bool> isBlocked(String id, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'contacts',
      columns: ['blocked'],
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isNotEmpty && rows.first['blocked'] == 1;
  }

  Future<List<Contact>> list() async {
    final rows = await _s.db.query('contacts', orderBy: 'created');
    return [for (final r in rows) await _row(r)];
  }

  Future<void> setBlocked(
    String id,
    bool blocked, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).update(
      'contacts',
      {'blocked': blocked ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setName(String id, String name, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).update(
      'contacts',
      {'name': await _s.sealLong('contacts', 'name', id, utf8.encode(name))},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setDeliveryToken(
    String id,
    Uint8List token, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).update(
      'contacts',
      {
        'delivery_token': await _s.sealLong(
          'contacts',
          'delivery_token',
          id,
          token,
        ),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 친구를 지운다. 방·메시지·outbox·세션은 함께 지워지고(외래 키 CASCADE), 사진 파일은
  /// 같은 트랜잭션에서 file_trash 로 옮긴 뒤 커밋 뒤에 지운다.
  Future<void> delete(String id) async {
    await _s.db.transaction((txn) async {
      await moveMessagePhotosToTrash(
        txn,
        'room_id IN (SELECT id FROM rooms WHERE contact_id = ?)',
        [id],
      );
      await txn.delete('contacts', where: 'id = ?', whereArgs: [id]);
    });
    await _s.fileTrash.retry();
  }
}
