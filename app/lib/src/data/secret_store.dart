// 비밀 보관(SecretStore): 기기의 열쇠 보관함(iOS Keychain, Android Keystore)에 비밀을 둔다.
//
// 여기에 두는 것(PROTOCOL 13장): 신분 비밀 열쇠 `id_sign`·`id_dh`, DB 필드 열쇠 `db_key`,
// 만료 칸 열쇠 `exp_<칸 번호>`, 첫 실행 짝 확인 값 `first_run_marker`.
//
// 아주 중요한 구분: "없음"과 "읽기 오류"는 다르다.
// - 없음(null): 정말로 저장된 것이 없다 → 새로 만들거나, 그 열쇠로 잠근 행을 지워도 된다.
// - 읽기 오류([SecretStoreException]): 잠긴 기기 등 잠깐의 문제일 수 있다 → 아무것도 지우지 않는다.
//   이것을 "없음"으로 착각하면 사용자의 데이터를 통째로 날리게 된다.
//
// 플러그인은 이 인터페이스 뒤에 두고, 테스트는 [MemorySecretStore] 를 쓴다(CLAUDE.md).
// 값·이름을 로그에 찍지 않는다.

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../crypto/b64u.dart';
import '../crypto/crypto_failure.dart';

/// 비밀 보관함을 읽거나 쓰지 못했다(없음이 아님). [kind] 는 종류만 담는다(내용·이름 없음).
class SecretStoreException implements Exception {
  const SecretStoreException(this.kind);

  /// 'read', 'write', 'delete', 'list', 'delete_all', 'bad_value' 중 하나.
  final String kind;

  @override
  String toString() => 'SecretStoreException($kind)';
}

/// 비밀 보관함.
abstract interface class SecretStore {
  /// [name] 의 값. 없으면 null, 읽지 못하면 [SecretStoreException].
  Future<Uint8List?> read(String name);

  /// [name] 에 [value] 를 쓴다. 실패하면 [SecretStoreException].
  Future<void> write(String name, List<int> value);

  /// [name] 을 지운다(없어도 성공). 실패하면 [SecretStoreException].
  Future<void> delete(String name);

  /// 저장된 이름 목록. 실패하면 [SecretStoreException].
  Future<Set<String>> readAllKeys();

  /// 모두 지운다(첫 실행). 실패하면 [SecretStoreException].
  Future<void> deleteAll();
}

/// 진짜 기기 보관함(flutter_secure_storage). 값은 b64u 글자로 바꿔 넣는다.
///
/// - iOS: `first_unlock_this_device`(기기를 처음 잠금 해제한 뒤부터 읽힘, 다른 기기로 옮겨지지
///   않음), `synchronizable` 끔(iCloud 키체인으로 올라가지 않음).
/// - Android: `resetOnError` 끔. 켜 두면 플러그인이 읽기 오류 때 **모든 값을 스스로 지운다** —
///   "읽기 오류면 아무것도 지우지 않는다"(PROTOCOL 13장)와 어긋난다.
class SecureSecretStore implements SecretStore {
  SecureSecretStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
              synchronizable: false,
            ),
            aOptions: AndroidOptions(resetOnError: false),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<Uint8List?> read(String name) async {
    final String? text;
    try {
      text = await _storage.read(key: name);
    } on PlatformException {
      throw const SecretStoreException('read');
    }
    if (text == null) return null;
    try {
      return b64uDecode(text);
    } on CryptoFailure {
      // 형식이 깨진 값: 없음으로 보지 않는다(지우지 않음).
      throw const SecretStoreException('bad_value');
    }
  }

  @override
  Future<void> write(String name, List<int> value) async {
    try {
      await _storage.write(key: name, value: b64uEncode(value));
    } on PlatformException {
      throw const SecretStoreException('write');
    }
  }

  @override
  Future<void> delete(String name) async {
    try {
      await _storage.delete(key: name);
    } on PlatformException {
      throw const SecretStoreException('delete');
    }
  }

  @override
  Future<Set<String>> readAllKeys() async {
    try {
      final all = await _storage.readAll();
      return all.keys.toSet();
    } on PlatformException {
      throw const SecretStoreException('list');
    }
  }

  @override
  Future<void> deleteAll() async {
    try {
      await _storage.deleteAll();
    } on PlatformException {
      throw const SecretStoreException('delete_all');
    }
  }
}

/// 테스트용 메모리 보관함. 오류를 일부러 흉내 낼 수 있다.
class MemorySecretStore implements SecretStore {
  final Map<String, Uint8List> _values = {};

  /// 이 이름들은 읽을 때 오류를 낸다.
  final Set<String> failReadsOf = {};

  /// true 면 모든 읽기(목록 포함)가 오류.
  bool failAllReads = false;

  /// true 면 쓰기가 오류.
  bool failWrites = false;

  /// true 면 지우기(하나·전부)가 오류.
  bool failDeletes = false;

  /// 지금 들어 있는 이름(테스트 확인용).
  Set<String> get names => _values.keys.toSet();

  /// 들어 있는 값 그대로(테스트 확인용).
  Uint8List? peek(String name) => _values[name];

  @override
  Future<Uint8List?> read(String name) async {
    if (failAllReads || failReadsOf.contains(name)) {
      throw const SecretStoreException('read');
    }
    final v = _values[name];
    return v == null ? null : Uint8List.fromList(v);
  }

  @override
  Future<void> write(String name, List<int> value) async {
    if (failWrites) throw const SecretStoreException('write');
    _values[name] = Uint8List.fromList(value);
  }

  @override
  Future<void> delete(String name) async {
    if (failDeletes) throw const SecretStoreException('delete');
    _values.remove(name);
  }

  @override
  Future<Set<String>> readAllKeys() async {
    if (failAllReads) throw const SecretStoreException('list');
    return _values.keys.toSet();
  }

  @override
  Future<void> deleteAll() async {
    if (failDeletes) throw const SecretStoreException('delete_all');
    _values.clear();
  }
}
