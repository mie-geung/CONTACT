// identity 표(내 정보 1행)와 신분 비밀 열쇠(SecretStore `id_sign`·`id_dh`).
//
// 비밀 열쇠는 DB 에 두지 않는다(PROTOCOL 13장). 이름·배달 토큰은 `db_key` 로 암호화한다.

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../crypto/identity.dart';
import '../storage.dart';

const String _rowId = 'me';

/// 내 정보.
class MyProfile {
  const MyProfile({
    required this.name,
    required this.deliveryToken,
    required this.registered,
  });

  final String name;
  final Uint8List? deliveryToken;
  final bool registered;

  @override
  String toString() => 'MyProfile(registered: $registered, …)';
}

class IdentityRepo {
  IdentityRepo(this._s);

  final Storage _s;

  /// SecretStore 이름.
  static const String signKeyName = 'id_sign';
  static const String dhKeyName = 'id_dh';

  /// 신분 비밀 열쇠를 SecretStore 에 저장한다.
  Future<void> saveKeys(IdentityKeys keys) async {
    final sign = keys.signSeed;
    final dh = keys.dhPrivate;
    try {
      await _s.secrets.write(signKeyName, sign.bytes);
      await _s.secrets.write(dhKeyName, dh.bytes);
    } finally {
      sign.destroy();
      dh.destroy();
    }
  }

  /// 신분 비밀 열쇠를 되살린다. 둘 중 하나라도 없으면 null(아직 만들지 않음).
  /// 읽기 오류는 `SecretStoreException` 그대로.
  Future<IdentityKeys?> loadKeys() async {
    final sign = await _s.secrets.read(signKeyName);
    final dh = await _s.secrets.read(dhKeyName);
    if (sign == null || dh == null) return null;
    try {
      return await IdentityKeys.restore(signSeed: sign, dhPrivate: dh);
    } finally {
      sign.fillRange(0, sign.length, 0);
      dh.fillRange(0, dh.length, 0);
    }
  }

  /// 내 정보를 저장(있으면 바꿈)한다.
  Future<void> save(MyProfile p, {DatabaseExecutor? ex}) async {
    final name = await _s.sealLong(
      'identity',
      'name',
      _rowId,
      utf8.encode(p.name),
    );
    final token = p.deliveryToken == null
        ? null
        : await _s.sealLong(
            'identity',
            'delivery_token',
            _rowId,
            p.deliveryToken!,
          );
    await (ex ?? _s.db).insert('identity', {
      'id': _rowId,
      'name': name,
      'delivery_token': token,
      'registered': p.registered ? 1 : 0,
      'created': _s.nowMs(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 내 정보. 없으면 null.
  Future<MyProfile?> load() async {
    final rows = await _s.db.query(
      'identity',
      where: 'id = ?',
      whereArgs: [_rowId],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final name = await _s.openLong(
      'identity',
      'name',
      _rowId,
      r['name'] as Uint8List,
    );
    final tokenBox = r['delivery_token'] as Uint8List?;
    return MyProfile(
      name: utf8.decode(name),
      deliveryToken: tokenBox == null
          ? null
          : await _s.openLong('identity', 'delivery_token', _rowId, tokenBox),
      registered: r['registered'] == 1,
    );
  }
}
