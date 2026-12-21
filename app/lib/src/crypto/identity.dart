// 신분 열쇠와 기기 ID (PROTOCOL 2장).
//
// 한 기기는 신분 열쇠 두 쌍을 가진다:
// - Ed25519 서명 열쇠(`sign_pub`/`sign_priv`): 카드·hello·요청에 서명.
// - X25519 교환 열쇠(`dh_pub`/`dh_priv`): X3DH 와 봉인.
// `device_id = SHA-256(sign_pub)[0:16]`. JSON 에서는 b64u 22글자, 바이너리 안에서는 16바이트.
//
// 저장은 S3 가 SecretStore(`id_sign`, `id_dh`, PROTOCOL 13장)에 각 32바이트로 한다.

import 'dart:typed_data';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'primitives.dart';

/// device_id 길이(바이트).
const int deviceIdLength = 16;

/// `device_id = SHA-256(sign_pub)[0:16]` (PROTOCOL 2장).
Future<Uint8List> deviceIdOf(List<int> signPub) async {
  if (signPub.length != 32) {
    throw const CryptoFailure('bad_key');
  }
  final h = await sha256(signPub);
  return Uint8List.fromList(h.sublist(0, deviceIdLength));
}

/// 남에게 보여 줘도 되는 신분(공개 열쇠 두 개와 기기 ID).
final class PublicIdentity {
  PublicIdentity._(List<int> signPub, List<int> dhPub, List<int> deviceId)
    : signPub = Uint8List.fromList(signPub).asUnmodifiableView(),
      dhPub = Uint8List.fromList(dhPub).asUnmodifiableView(),
      deviceId = Uint8List.fromList(deviceId).asUnmodifiableView();

  /// 공개 열쇠 두 개로 만든다(device_id 는 계산).
  static Future<PublicIdentity> of(List<int> signPub, List<int> dhPub) async {
    if (dhPub.length != 32) {
      throw const CryptoFailure('bad_key');
    }
    return PublicIdentity._(signPub, dhPub, await deviceIdOf(signPub));
  }

  final Uint8List signPub;
  final Uint8List dhPub;
  final Uint8List deviceId;
}

/// 내 신분 열쇠 두 쌍.
final class IdentityKeys {
  IdentityKeys._(this.sign, this.dh, this.public);

  /// 서명 열쇠쌍(Ed25519).
  final SignKeyPair sign;

  /// 교환 열쇠쌍(X25519).
  final DhKeyPair dh;

  /// 공개 부분과 device_id.
  final PublicIdentity public;

  /// device_id 16바이트.
  Uint8List get deviceId => public.deviceId;

  /// 새 신분을 만든다(앱 처음 실행 때 한 번).
  static Future<IdentityKeys> generate() async {
    final sign = await ed25519NewKeyPair();
    final dh = await x25519NewKeyPair();
    return IdentityKeys._(
      sign,
      dh,
      await PublicIdentity.of(sign.publicKey, dh.publicKey),
    );
  }

  /// 저장해 둔 비밀 열쇠(각 32바이트)로 되살린다. 공개 열쇠는 다시 계산한다.
  static Future<IdentityKeys> restore({
    required List<int> signSeed,
    required List<int> dhPrivate,
  }) async {
    final sign = await ed25519KeyPairFromSeed(signSeed);
    final dh = await x25519KeyPairFromPrivate(dhPrivate);
    return IdentityKeys._(
      sign,
      dh,
      await PublicIdentity.of(sign.publicKey, dh.publicKey),
    );
  }

  /// 저장용: 서명 seed 32바이트(SecretStore `id_sign`).
  SecretBytes get signSeed => sign.seed.copy();

  /// 저장용: 교환 비밀 열쇠 32바이트(SecretStore `id_dh`).
  SecretBytes get dhPrivate => dh.privateKey.copy();

  /// 비밀 열쇠를 0으로 덮는다(최선 노력).
  void destroy() {
    sign.destroy();
    dh.destroy();
  }

  @override
  String toString() => 'IdentityKeys(…)';
}
