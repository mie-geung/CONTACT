// 암호 원시 연산 감싸기. 앱에서 `package:cryptography` 를 import 하는 유일한 파일이다
// (테스트 `only_primitives_imports_cryptography` 가 지킨다).
//
// 원시 연산(X25519, Ed25519, SHA-256, HKDF, HMAC, XChaCha20-Poly1305)은 직접 만들지 않고
// 모두 `cryptography` 패키지를 쓴다(CLAUDE.md). 앱에서는 `cryptography_flutter` 플러그인이
// 스스로 등록되어(따로 부르는 코드 없음) iOS 는 X25519·Ed25519 에 CryptoKit 을 쓰고,
// Android 는 대부분 순수 Dart 구현으로 돈다. 테스트도 순수 Dart 구현으로 돈다(PROTOCOL 6.5).
//
// 여기서 하는 일은 "올바르게 쓰기" 뿐이다:
// - X25519 결과가 32바이트 모두 0이면 [CryptoFailure]('zero_dh') (PROTOCOL 6.1, 작은 부분군 방어).
// - Ed25519 공개 열쇠가 작은 위수 점(8개)이거나 정규형이 아니면 검증하지 않고 실패로 본다
//   (그런 열쇠로는 비밀 열쇠 없이도 아무 메시지에나 맞는 서명을 만들 수 있음, PROTOCOL 6.1).
// - 서명·태그 실패는 [CryptoFailure] 하나로 알린다(내용·열쇠를 메시지에 넣지 않음).
// - 길이가 틀린 열쇠·nonce 는 받지 않는다.
// - 다 쓴 중간 비밀 값은 0으로 덮는다(최선 노력: Dart GC 가 만든 복사본까지는 못 지움).

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'bytes.dart';
import 'crypto_failure.dart';

/// X25519 열쇠쌍(비밀 32 + 공개 32).
final class DhKeyPair {
  DhKeyPair._(this.privateKey, Uint8List publicKey)
    : publicKey = Uint8List.fromList(publicKey).asUnmodifiableView();

  /// 저장해 두었던 비밀·공개 열쇠를 그대로 묶는다(공개 열쇠를 다시 계산하지 않음).
  /// 저장소(S3)가 위조를 막아 준다는 전제로, 상태 직렬화를 해석할 때만 쓴다.
  DhKeyPair.unchecked(SecretBytes privateKey, List<int> publicKey)
    : this._(privateKey.copy(), Uint8List.fromList(publicKey));

  /// 비밀 열쇠 32바이트.
  final SecretBytes privateKey;

  /// 공개 열쇠 32바이트(읽기 전용).
  final Uint8List publicKey;

  /// 비밀·공개를 모두 새로 복사한 열쇠쌍.
  DhKeyPair copy() => DhKeyPair._(privateKey.copy(), publicKey);

  /// 비밀 열쇠를 0으로 덮는다(최선 노력).
  void destroy() => privateKey.destroy();

  @override
  String toString() => 'DhKeyPair(…)';
}

/// Ed25519 열쇠쌍(비밀 seed 32 + 공개 32).
final class SignKeyPair {
  SignKeyPair._(this.seed, Uint8List publicKey)
    : publicKey = Uint8List.fromList(publicKey).asUnmodifiableView();

  /// 비밀 seed 32바이트(RFC 8032 의 비밀 열쇠).
  final SecretBytes seed;

  /// 공개 열쇠 32바이트(읽기 전용).
  final Uint8List publicKey;

  /// 비밀 seed 를 0으로 덮는다(최선 노력).
  void destroy() => seed.destroy();

  @override
  String toString() => 'SignKeyPair(…)';
}

final Random _secureRandom = Random.secure();

/// OS 보안 난수 [n] 바이트(PROTOCOL 1장).
Uint8List randomBytes(int n) {
  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    out[i] = _secureRandom.nextInt(256);
  }
  return out;
}

void _check32(List<int> bytes) {
  if (bytes.length != 32) {
    throw const CryptoFailure('bad_key');
  }
}

// ---------------------------------------------------------------- X25519

/// 새 X25519 열쇠쌍(보안 난수).
Future<DhKeyPair> x25519NewKeyPair() async {
  final seed = randomBytes(32);
  try {
    return await x25519KeyPairFromPrivate(seed);
  } finally {
    wipe(seed);
  }
}

/// 비밀 열쇠 32바이트로 X25519 열쇠쌍을 만든다(저장해 둔 열쇠를 되살릴 때).
Future<DhKeyPair> x25519KeyPairFromPrivate(List<int> privateKey) async {
  _check32(privateKey);
  final priv = Uint8List.fromList(privateKey);
  final kp = await X25519().newKeyPairFromSeed(priv);
  final pub = await kp.extractPublicKey();
  return DhKeyPair._(SecretBytes.adopt(priv), Uint8List.fromList(pub.bytes));
}

/// X25519(나의 비밀, 상대 공개). 결과가 모두 0이면 [CryptoFailure]('zero_dh') (PROTOCOL 6.1).
Future<SecretBytes> x25519(SecretBytes privateKey, List<int> publicKey) async {
  _check32(publicKey);
  if (privateKey.length != 32) {
    throw const CryptoFailure('bad_key');
  }
  final priv = privateKey.copyBytes();
  try {
    final kp = await X25519().newKeyPairFromSeed(priv);
    final shared = await X25519().sharedSecretKey(
      keyPair: kp,
      remotePublicKey: SimplePublicKey(
        Uint8List.fromList(publicKey),
        type: KeyPairType.x25519,
      ),
    );
    final out = Uint8List.fromList(await shared.extractBytes());
    if (shared is SecretKeyData) {
      shared.destroy();
    }
    if (isAllZero(out)) {
      throw const CryptoFailure('zero_dh');
    }
    return SecretBytes.adopt(out);
  } on CryptoFailure {
    rethrow;
  } catch (_) {
    throw const CryptoFailure('bad_key');
  } finally {
    wipe(priv);
  }
}

// ---------------------------------------------------------------- Ed25519

/// 새 Ed25519 열쇠쌍(보안 난수 seed).
Future<SignKeyPair> ed25519NewKeyPair() async {
  final seed = randomBytes(32);
  try {
    return await ed25519KeyPairFromSeed(seed);
  } finally {
    wipe(seed);
  }
}

/// seed 32바이트로 Ed25519 열쇠쌍을 만든다(RFC 8032 비밀 열쇠 = seed).
Future<SignKeyPair> ed25519KeyPairFromSeed(List<int> seed) async {
  _check32(seed);
  final s = Uint8List.fromList(seed);
  final kp = await Ed25519().newKeyPairFromSeed(s);
  final pub = await kp.extractPublicKey();
  return SignKeyPair._(SecretBytes.adopt(s), Uint8List.fromList(pub.bytes));
}

/// Ed25519 서명(64바이트).
Future<Uint8List> ed25519Sign(SignKeyPair keyPair, List<int> message) async {
  final s = keyPair.seed.copyBytes();
  try {
    final kp = await Ed25519().newKeyPairFromSeed(s);
    final sig = await Ed25519().sign(message, keyPair: kp);
    return Uint8List.fromList(sig.bytes);
  } finally {
    wipe(s);
  }
}

// 작은 위수 점 8개의 y 좌표(리틀엔디언 32바이트, 맨 위 비트 = x 부호 비트는 뺀 값).
// 8개 점의 y 는 이 5개뿐이다(위수 1: y=1, 위수 2: y=−1, 위수 4: y=0, 위수 8: 아래 두 값).
// Go `filippo.io/edwards25519` 로 [8]P = 항등원인지 확인한 값이다(S2 고침).
const List<String> _smallOrderEd25519Y = [
  '0000000000000000000000000000000000000000000000000000000000000000',
  '0100000000000000000000000000000000000000000000000000000000000000',
  'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
  '26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05',
  'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a',
];

final List<Uint8List> _smallOrderY = [
  for (final h in _smallOrderEd25519Y)
    Uint8List.fromList([
      for (var i = 0; i < 64; i += 2)
        int.parse(h.substring(i, i + 2), radix: 16),
    ]),
];

/// Ed25519 공개 열쇠(32바이트)가 서명 확인에 쓰면 안 되는 값인지(PROTOCOL 6.1, (제안)).
///
/// - 작은 위수 점(8개, 부호 비트 두 가지 모두): 이런 "열쇠"는 비밀 열쇠 없이도 아무 메시지에나
///   맞는 서명을 만들 수 있다(예: 항등원 열쇠 + 서명 `01 00…00 ‖ 0…0`).
/// - y 가 p = 2^255 − 19 이상인 정규형 아닌 인코딩: 같은 점을 다른 바이트로 쓴 것이라 거부.
/// 공개 값만 보므로 일정 시간 비교가 필요 없다.
bool isWeakEd25519PublicKey(List<int> publicKey) {
  if (publicKey.length != 32) return true;
  final y = Uint8List.fromList(publicKey);
  y[31] &= 0x7F;
  // y ≥ p ? p = ed ff … ff 7f (리틀엔디언). 그보다 크거나 같으려면 가운데가 모두 ff,
  // 마지막이 7f, 첫 바이트가 0xed 이상이어야 한다.
  var middleAllFf = true;
  for (var i = 1; i < 31; i++) {
    if (y[i] != 0xFF) {
      middleAllFf = false;
      break;
    }
  }
  if (middleAllFf && y[31] == 0x7F && y[0] >= 0xED) return true;
  for (final s in _smallOrderY) {
    var same = true;
    for (var i = 0; i < 32; i++) {
      if (s[i] != y[i]) {
        same = false;
        break;
      }
    }
    if (same) return true;
  }
  return false;
}

/// Ed25519 서명 검증. 길이가 틀리거나, 공개 열쇠가 약한 값([isWeakEd25519PublicKey])이거나,
/// 검증에 실패하면 false.
Future<bool> ed25519Verify(
  List<int> publicKey,
  List<int> message,
  List<int> signature,
) async {
  if (publicKey.length != 32 || signature.length != 64) {
    return false;
  }
  if (isWeakEd25519PublicKey(publicKey)) {
    return false;
  }
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(
        Uint8List.fromList(signature),
        publicKey: SimplePublicKey(
          Uint8List.fromList(publicKey),
          type: KeyPairType.ed25519,
        ),
      ),
    );
  } catch (_) {
    // 공개 열쇠가 곡선 위의 점이 아닌 경우 등. 무엇이든 "검증 실패".
    return false;
  }
}

/// 서명 검증에 실패하면 [CryptoFailure]('bad_signature').
Future<void> ed25519VerifyOrThrow(
  List<int> publicKey,
  List<int> message,
  List<int> signature,
) async {
  if (!await ed25519Verify(publicKey, message, signature)) {
    throw const CryptoFailure('bad_signature');
  }
}

// ---------------------------------------------------------------- 해시·HKDF·HMAC

/// SHA-256(32바이트).
Future<Uint8List> sha256(List<int> data) async {
  final h = await Sha256().hash(data);
  return Uint8List.fromList(h.bytes);
}

/// HKDF-SHA256 (RFC 5869). salt 가 비면 RFC 대로 0 바이트 32개와 같다.
Future<SecretBytes> hkdfSha256({
  required List<int> ikm,
  required List<int> salt,
  required List<int> info,
  required int length,
}) async {
  if (length < 1 || length > 255 * 32) {
    throw ArgumentError.value(length, 'length');
  }
  final key = SecretKeyData(
    Uint8List.fromList(ikm),
    overwriteWhenDestroyed: true,
  );
  try {
    final out = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: length,
    ).deriveKey(secretKey: key, nonce: salt, info: info);
    final bytes = Uint8List.fromList(await out.extractBytes());
    out.destroy();
    return SecretBytes.adopt(bytes);
  } finally {
    key.destroy();
  }
}

/// HMAC-SHA256 (RFC 2104/4231).
Future<Uint8List> hmacSha256(List<int> key, List<int> data) async {
  final k = SecretKeyData(
    Uint8List.fromList(key),
    overwriteWhenDestroyed: true,
  );
  try {
    final mac = await Hmac.sha256().calculateMac(data, secretKey: k);
    return Uint8List.fromList(mac.bytes);
  } finally {
    k.destroy();
  }
}

// ---------------------------------------------------------------- XChaCha20-Poly1305

/// 태그 길이(바이트).
const int aeadTagLength = 16;

/// nonce 길이(바이트).
const int aeadNonceLength = 24;

/// XChaCha20-Poly1305 암호화. 결과 = 암호문 || 태그16.
/// nonce 를 바깥에서 받는 판(ratchet 처럼 nonce 를 열쇠에서 유도할 때, PROTOCOL 6.3).
Future<Uint8List> xchachaEncrypt({
  required List<int> key,
  required List<int> nonce,
  required List<int> plaintext,
  required List<int> aad,
}) async {
  _check32(key);
  if (nonce.length != aeadNonceLength) {
    throw const CryptoFailure('bad_nonce');
  }
  final k = SecretKeyData(
    Uint8List.fromList(key),
    overwriteWhenDestroyed: true,
  );
  try {
    final box = await Xchacha20.poly1305Aead().encrypt(
      plaintext,
      secretKey: k,
      nonce: nonce,
      aad: aad,
    );
    return concatBytes([box.cipherText, box.mac.bytes]);
  } finally {
    k.destroy();
  }
}

/// XChaCha20-Poly1305 복호화. [ciphertext] = 암호문 || 태그16.
/// 태그가 틀리면 [CryptoFailure]('bad_tag').
Future<Uint8List> xchachaDecrypt({
  required List<int> key,
  required List<int> nonce,
  required List<int> ciphertext,
  required List<int> aad,
}) async {
  _check32(key);
  if (nonce.length != aeadNonceLength) {
    throw const CryptoFailure('bad_nonce');
  }
  if (ciphertext.length < aeadTagLength) {
    throw const CryptoFailure('bad_tag');
  }
  final k = SecretKeyData(
    Uint8List.fromList(key),
    overwriteWhenDestroyed: true,
  );
  final split = ciphertext.length - aeadTagLength;
  try {
    final pt = await Xchacha20.poly1305Aead().decrypt(
      SecretBox(
        Uint8List.fromList(ciphertext.sublist(0, split)),
        nonce: Uint8List.fromList(nonce),
        mac: Mac(Uint8List.fromList(ciphertext.sublist(split))),
      ),
      secretKey: k,
      aad: aad,
    );
    return Uint8List.fromList(pt);
  } catch (_) {
    throw const CryptoFailure('bad_tag');
  } finally {
    k.destroy();
  }
}

/// 무작위 nonce 상자의 판 번호(PROTOCOL 13장·6.4).
const int randomNonceBoxVersion = 0x01;

/// 무작위 nonce 로 암호화한 상자: `0x01 || nonce(24) || 암호문 || 태그16`.
/// S3 DB 필드 암호화·S7 사진이 그대로 쓴다(PROTOCOL 13장). nonce 는 매번 새 보안 난수.
Future<Uint8List> sealWithRandomNonce({
  required List<int> key,
  required List<int> plaintext,
  required List<int> aad,
}) async {
  final nonce = randomBytes(aeadNonceLength);
  final ct = await xchachaEncrypt(
    key: key,
    nonce: nonce,
    plaintext: plaintext,
    aad: aad,
  );
  return concatBytes([
    [randomNonceBoxVersion],
    nonce,
    ct,
  ]);
}

/// [sealWithRandomNonce] 로 만든 상자를 연다. 형식·태그가 틀리면 [CryptoFailure].
Future<Uint8List> openWithRandomNonce({
  required List<int> key,
  required List<int> box,
  required List<int> aad,
}) async {
  if (box.length < 1 + aeadNonceLength + aeadTagLength ||
      box[0] != randomNonceBoxVersion) {
    throw const CryptoFailure('bad_format');
  }
  return xchachaDecrypt(
    key: key,
    nonce: box.sublist(1, 1 + aeadNonceLength),
    ciphertext: box.sublist(1 + aeadNonceLength),
    aad: aad,
  );
}
