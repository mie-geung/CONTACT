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

import 'dart:typed_data';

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

/// 만료 칸 열쇠 관리.
class ExpiryKeys {
  ExpiryKeys(this._store);

  final SecretStore _store;
  final Map<int, SecretBytes> _cache = {};
  // 칸마다 한 줄로(만들기·지우기가 같은 칸에서 겹치지 않게).
  final KeyedLock _lock = KeyedLock();

  Future<T> _serial<T>(int bucket, Future<T> Function() task) =>
      _lock.run('$bucket', task);

  /// 쓰기용: 칸 열쇠(없으면 만든다). 읽기 오류면 [SecretStoreException](새로 만들지 않음 —
  /// 이미 있는 열쇠를 덮어 앞 행을 못 읽게 만들 수 있으므로).
  Future<Uint8List> keyForWrite(int bucket) => _serial(bucket, () async {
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
  /// 다시). [stillEmpty] 는 지우기 직전에(같은 칸의 만들기와 겹치지 않게) 그 칸의 행이 없는지
  /// 다시 확인한다. false 를 돌려주면 지우지 않는다.
  Future<bool> deleteKey(int bucket, {Future<bool> Function()? stillEmpty}) =>
      _serial(bucket, () async {
        if (stillEmpty != null && !await stillEmpty()) return false;
        _cache.remove(bucket)?.destroy();
        try {
          await _store.delete(expiryKeyName(bucket));
          return true;
        } on SecretStoreException {
          return false;
        }
      });

  /// 보관함에 있는 칸 열쇠 번호들. 목록을 읽지 못하면 [SecretStoreException].
  Future<Set<int>> storedBuckets() async {
    final names = await _store.readAllKeys();
    return {for (final n in names) ?bucketFromKeyName(n)};
  }

  /// 캐시를 모두 0으로 덮고 비운다(앱 종료·테스트).
  void clearCache() {
    for (final k in _cache.values) {
      k.destroy();
    }
    _cache.clear();
  }
}
