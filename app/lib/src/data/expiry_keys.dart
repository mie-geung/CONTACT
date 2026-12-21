// 만료 칸 열쇠(PLAN 2.5, PROTOCOL 13장).
//
// 메시지 내용·outbox 봉투·사진 열쇠는 "만료 칸"마다 다른 열쇠로 암호화한다.
// 칸 번호 = floor(expires_at / 3,600,000) — 한 시간에 한 칸. 열쇠 이름은 `exp_<칸 번호>`.
// 칸이 끝나고(now ≥ (칸+1)×3,600,000) 그 칸의 행을 모두 지운 뒤에 열쇠를 지운다.
// 그러면 DB 파일 어딘가에 지운 내용 조각이 남아 있더라도 열쇠가 없어 읽을 수 없다.
//
// - 열쇠는 메모리에 캐시한다(메시지마다 Keychain 을 읽지 않게). 지울 때 캐시도 0으로 덮는다(최선 노력).
// - 같은 칸 열쇠를 동시에 두 번 만들면 두 값이 생겨 앞 행을 못 읽게 된다. 그래서 만들기는
//   칸마다 한 줄로 줄 세운다.
// - "없음"(null)과 "읽기 오류"(SecretStoreException)를 구분한다.
// - 어떤 칸에 열쇠가 있는지는 **DB 표 `expiry_key_buckets`(칸 번호만)** 로 안다. 보관함 전체 목록
//   읽기(`FlutterSecureStorage.readAll`)는 이름만이 아니라 모든 비밀 값(신분 열쇠·db_key 포함)을
//   풀어서 메모리에 올리고, Android 에서는 항목 하나만 깨져도 전체가 실패한다(S3 넓은 검정 2번).
//   그래서 목록 읽기를 아예 쓰지 않는다. 칸 번호는 비밀이 아니다(행의 `exp_bucket` 과 같은 값).
//   - 만들 때: 표에 번호를 **먼저** 넣고(행 INSERT 와 같은 트랜잭션) 그다음 보관함에 쓴다.
//   - 지울 때: 보관함에서 지운 **뒤에** 표에서 뺀다(지우기에 실패하면 표에 남아 다음에 다시).
//   - 트랜잭션이 되돌려지면 표의 번호도 사라지므로, 이번 실행에서 만든 칸은 메모리에도 적어 둔다.
//     (한계: 열쇠를 쓰고 그 트랜잭션이 커밋되기 전에 앱이 꺼지면, 그 칸 열쇠는 표에 없이 남는다.
//     그 열쇠로 잠근 행은 함께 되돌려져 없으므로 읽을 것은 없다. PROTOCOL 13장.)

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import 'keyed_lock.dart';
import 'secret_store.dart';

/// 한 칸의 길이(ms) = 1시간.
const int expiryBucketMs = 3600000;

/// SecretStore 이름 앞머리.
const String expiryKeyPrefix = 'exp_';

/// 만료 시각(ms)의 칸 번호.
int expiryBucketOf(int expiresAtMs) => expiresAtMs ~/ expiryBucketMs;

/// 칸이 끝나는 시각(ms). 이 시각부터 그 칸의 열쇠를 지울 수 있다.
int expiryBucketEndMs(int bucket) => (bucket + 1) * expiryBucketMs;

/// 칸 번호의 SecretStore 이름.
String expiryKeyName(int bucket) => '$expiryKeyPrefix$bucket';

/// SecretStore 이름이 칸 열쇠면 칸 번호, 아니면 null.
int? bucketFromKeyName(String name) {
  if (!name.startsWith(expiryKeyPrefix)) return null;
  final rest = name.substring(expiryKeyPrefix.length);
  if (!RegExp(r'^(0|[1-9][0-9]{0,15})$').hasMatch(rest)) return null;
  return int.parse(rest);
}

/// 열쇠가 있는 칸 번호 목록(값은 담지 않음). 실제 앱은 [DbExpiryKeyRegistry].
abstract interface class ExpiryKeyRegistry {
  /// [bucket] 을 넣는다(이미 있으면 그대로). [ex] 를 주면 그 트랜잭션 안에서.
  Future<void> add(int bucket, {DatabaseExecutor? ex});

  /// [bucket] 을 뺀다. [ex] 를 주면 그 트랜잭션 안에서.
  Future<void> remove(int bucket, {DatabaseExecutor? ex});

  /// 들어 있는 칸 번호 모두.
  Future<Set<int>> all();

  /// DB 쓰기 잠금을 잡고 [task] 를 돌린다(칸 열쇠 지우기를 행 쓰기와 겹치지 않게).
  Future<T> exclusive<T>(Future<T> Function(DatabaseExecutor? ex) task);
}

/// DB 표 `expiry_key_buckets` 로 칸 번호를 관리한다.
class DbExpiryKeyRegistry implements ExpiryKeyRegistry {
  DbExpiryKeyRegistry(this._db);

  final Database _db;

  @override
  Future<void> add(int bucket, {DatabaseExecutor? ex}) async {
    await (ex ?? _db).rawInsert(
      'INSERT OR IGNORE INTO expiry_key_buckets(bucket) VALUES (?)',
      [bucket],
    );
  }

  @override
  Future<void> remove(int bucket, {DatabaseExecutor? ex}) async {
    await (ex ?? _db).delete(
      'expiry_key_buckets',
      where: 'bucket = ?',
      whereArgs: [bucket],
    );
  }

  @override
  Future<Set<int>> all() async => {
    for (final r in await _db.query('expiry_key_buckets', columns: ['bucket']))
      r['bucket'] as int,
  };

  @override
  Future<T> exclusive<T>(Future<T> Function(DatabaseExecutor? ex) task) =>
      _db.transaction(task);
}

/// 메모리 칸 번호 목록(DB 없이 칸 열쇠만 시험할 때).
class MemoryExpiryKeyRegistry implements ExpiryKeyRegistry {
  final Set<int> buckets = {};

  @override
  Future<void> add(int bucket, {DatabaseExecutor? ex}) async {
    buckets.add(bucket);
  }

  @override
  Future<void> remove(int bucket, {DatabaseExecutor? ex}) async {
    buckets.remove(bucket);
  }

  @override
  Future<Set<int>> all() async => Set.of(buckets);

  @override
  Future<T> exclusive<T>(Future<T> Function(DatabaseExecutor? ex) task) =>
      task(null);
}

/// 만료 칸 열쇠 관리.
///
/// 잠금 순서는 늘 "DB → 칸"이다(교착 막기): 행을 쓰는 트랜잭션은 DB 를 잡은 채 칸 잠금을
/// 기다리고, 열쇠 지우기도 DB 쓰기 잠금([ExpiryKeyRegistry.exclusive])을 먼저 잡고 칸 잠금을
/// 잡는다. 칸 잠금 안에서는 DB 를 쓰지 않는다.
class ExpiryKeys {
  ExpiryKeys(this._store, this._registry);

  final SecretStore _store;
  final ExpiryKeyRegistry _registry;
  final Map<int, SecretBytes> _cache = {};
  // 이번 실행에서 쓰기용으로 꺼낸 칸(트랜잭션이 되돌려져 표에서 사라져도 지우기 대상으로 남게).
  final Set<int> _touched = {};
  // 칸마다 한 줄로(만들기·지우기가 같은 칸에서 겹치지 않게).
  final KeyedLock _lock = KeyedLock();

  Future<T> _serial<T>(int bucket, Future<T> Function() task) =>
      _lock.run('$bucket', task);

  /// 쓰기용: 칸 열쇠(없으면 만든다). 읽기 오류면 [SecretStoreException](새로 만들지 않음 —
  /// 이미 있는 열쇠를 덮어 앞 행을 못 읽게 만들 수 있으므로).
  ///
  /// 칸 번호는 늘 목록 표에 **먼저** 넣는다([ex] 가 있으면 행을 넣는 그 트랜잭션 안에서). 그래서
  /// 보관함에 열쇠가 생기기 전에 표에 번호가 있다.
  Future<Uint8List> keyForWrite(int bucket, {DatabaseExecutor? ex}) async {
    await _registry.add(bucket, ex: ex);
    return _serial(bucket, () async {
      _touched.add(bucket);
      final cached = _cache[bucket];
      if (cached != null) return cached.copyBytes();
      final stored = await _store.read(expiryKeyName(bucket));
      if (stored != null) {
        if (stored.length != 32) {
          throw const SecretStoreException('bad_value');
        }
        _cache[bucket] = SecretBytes(stored);
        return stored;
      }
      final fresh = randomBytes(32);
      await _store.write(expiryKeyName(bucket), fresh);
      _cache[bucket] = SecretBytes(fresh);
      return fresh;
    });
  }

  /// 읽기용: 칸 열쇠. 없으면 null(그 칸의 행은 읽을 수 없음), 읽기 오류면
  /// [SecretStoreException].
  Future<Uint8List?> keyForRead(int bucket) async {
    final cached = _cache[bucket];
    if (cached != null) return cached.copyBytes();
    return _serial(bucket, () async {
      final again = _cache[bucket];
      if (again != null) return again.copyBytes();
      final stored = await _store.read(expiryKeyName(bucket));
      if (stored == null) return null;
      if (stored.length != 32) throw const SecretStoreException('bad_value');
      _cache[bucket] = SecretBytes(stored);
      return stored;
    });
  }

  /// 칸 열쇠를 지운다(캐시도 0으로 덮음). 성공하면 true, 보관함 오류면 false(다음 sweep 에서
  /// 다시). [stillEmpty] 는 DB 쓰기 잠금 안에서(같은 칸에 행이 새로 들어오지 않게) 그 칸의 행이
  /// 없는지 다시 확인한다. false 를 돌려주면 지우지 않는다.
  /// 보관함에서 지운 **뒤에** 목록 표에서 뺀다.
  Future<bool> deleteKey(
    int bucket, {
    Future<bool> Function(DatabaseExecutor? ex)? stillEmpty,
  }) => _registry.exclusive((ex) async {
    if (stillEmpty != null && !await stillEmpty(ex)) return false;
    final deleted = await _serial(bucket, () async {
      _cache.remove(bucket)?.destroy();
      try {
        await _store.delete(expiryKeyName(bucket));
      } on SecretStoreException {
        return false;
      }
      _touched.remove(bucket);
      return true;
    });
    if (deleted) await _registry.remove(bucket, ex: ex);
    return deleted;
  });

  /// 열쇠가 있을 수 있는 칸 번호들(목록 표 + 이번 실행에서 만든 칸). 보관함 값은 읽지 않는다.
  Future<Set<int>> knownBuckets() async => {
    ...await _registry.all(),
    ..._touched,
  };

  /// 행이 있는데 목록 표에 빠진 칸을 채운다(시작 때 맞추기).
  Future<void> register(int bucket) => _registry.add(bucket);

  /// 캐시를 모두 0으로 덮고 비운다(앱 종료·테스트).
  void clearCache() {
    for (final k in _cache.values) {
      k.destroy();
    }
    _cache.clear();
  }
}
