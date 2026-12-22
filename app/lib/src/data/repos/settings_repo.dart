// settings 표: 비밀이 아닌 작은 값(최고 시각, 마지막 VACUUM 시각, 세션 복원 실패 개수 등).

import 'package:sqflite/sqflite.dart';

import '../storage.dart';

/// settings 이름들.
abstract final class SettingKeys {
  /// 시계 최고 시각(ms) — 되감기 막기(PROTOCOL 9장).
  static const String clockHighWater = 'clock_high_water';

  /// 지금까지 본 가장 큰 서버 시각(ms) — 최고 시각을 이보다 아래로 낮추지 않는다(PROTOCOL 9장).
  static const String maxServerSeen = 'max_server_seen';

  /// 마지막 VACUUM 시각(ms).
  static const String lastVacuum = 'last_vacuum';

  /// 세션을 DB 에서 되살리지 못한 횟수(내용 없이 개수만).
  static const String sessionRestoreFailures = 'session_restore_failures';

  /// 마지막으로 서버에 넣은 알림 (kind, token) 의 해시 b64u(S10b, 토큰 원문은 저장하지 않음).
  static const String pushLastHash = 'push_last_hash';

  /// 알림 토큰을 마지막으로 넣은 시각(기기 시계 ms, S10b).
  static const String pushLastOkMs = 'push_last_ok_ms';

  /// 알림 권한을 OS 창으로 물었는지("1", S10b).
  static const String pushAsked = 'push_asked';

  /// 새 대화 기본 시간(초, 3600·86400·604800 — S8). 내 카드·초대 링크의 ttl.
  static const String defaultTtl = 'default_ttl';

  /// 앱 잠금 켜짐("1", S11b). 꺼지면 행이 없다.
  static const String appLock = 'app_lock';
}

class SettingsRepo {
  SettingsRepo(this._s);

  final Storage _s;

  Future<String?> getString(String key, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setString(
    String key,
    String value, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 정수 값. 없거나 숫자가 아니면 null.
  Future<int?> getInt(String key, {DatabaseExecutor? ex}) async {
    final v = await getString(key, ex: ex);
    return v == null ? null : int.tryParse(v);
  }

  Future<void> setInt(String key, int value, {DatabaseExecutor? ex}) =>
      setString(key, '$value', ex: ex);

  /// 정수 값을 1 올린다(없으면 1).
  Future<void> increment(String key, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).rawInsert(
      "INSERT INTO settings(key, value) VALUES(?, '1') "
      'ON CONFLICT(key) DO UPDATE SET value = CAST(value AS INTEGER) + 1',
      [key],
    );
  }

  Future<void> delete(String key, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).delete('settings', where: 'key = ?', whereArgs: [key]);
  }
}
