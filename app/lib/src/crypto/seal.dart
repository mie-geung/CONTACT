// 봉인(seal)·풀기 (PROTOCOL 6.4).
//
// 서버에게서 보낸 사람·ratchet 헤더를 숨긴다. 받는 사람 R 의 신분 `dh_pub` 으로:
//   e      = 새 X25519 열쇠쌍
//   shared = X25519(e.priv, R.dh_pub)
//   key    = HKDF(ikm = shared, salt = e.pub || R.dh_pub, info = "CONTACT-v1 seal", L = 32)
//   nonce  = 무작위 24바이트
//   body   = 0x01 || e.pub(32) || nonce(24) || XChaCha20-Poly1305(key, nonce, inner,
//                                                              aad = 0x01 || e.pub || R.dh_pub)
// 풀 때: 첫 바이트 0x01, 길이 ≥ 1+32+24+16+512(= 585, S13), e.pub 과의 X25519 결과가 0 이면 거부.
// 실패는 모두 같은 하나의 실패([CryptoFailure]('bad_seal'))로 다룬다.

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'padding.dart' show minInnerLength;
import 'primitives.dart';

/// 봉인 판 번호.
const int sealVersion = 0x01;

/// 가장 짧은 봉인 바이트(73 + 가장 짧은 inner 512 = 585, PROTOCOL 7장 — S13).
/// 이보다 짧은 봉투(옛 형식의 329바이트 포함)는 풀지 않는다.
const int minSealedLength =
    1 + 32 + aeadNonceLength + aeadTagLength + minInnerLength;

/// 서버가 받는 봉투 body 최대 길이(PROTOCOL 3.2).
const int maxSealedLength = 65536;

final Uint8List _sealInfo = ascii.encode('CONTACT-v1 seal');

Future<SecretBytes> _sealKey(
  SecretBytes shared,
  List<int> ePub,
  List<int> rDhPub,
) {
  return hkdfSha256(
    ikm: shared.bytes,
    salt: concatBytes([ePub, rDhPub]),
    info: _sealInfo,
    length: 32,
  );
}

/// [inner] 를 받는 사람 [recipientDhPub] 에게 봉인한다. 임시 열쇠 e 는 늘 새로 만든다.
Future<Uint8List> seal(List<int> inner, List<int> recipientDhPub) async {
  if (recipientDhPub.length != 32) {
    throw const CryptoFailure('bad_seal');
  }
  final e = await x25519NewKeyPair();
  SecretBytes? shared;
  SecretBytes? key;
  try {
    shared = await x25519(e.privateKey, recipientDhPub);
    key = await _sealKey(shared, e.publicKey, recipientDhPub);
    final nonce = randomBytes(aeadNonceLength);
    final ct = await xchachaEncrypt(
      key: key.bytes,
      nonce: nonce,
      plaintext: inner,
      aad: concatBytes([
        [sealVersion],
        e.publicKey,
        recipientDhPub,
      ]),
    );
    final body = concatBytes([
      [sealVersion],
      e.publicKey,
      nonce,
      ct,
    ]);
    if (body.length > maxSealedLength) {
      throw const CryptoFailure('too_large');
    }
    return body;
  } finally {
    e.destroy();
    shared?.destroy();
    key?.destroy();
  }
}

/// 봉인을 푼다. 내 신분 교환 열쇠쌍 [me] 로. 실패는 모두 [CryptoFailure]('bad_seal').
Future<Uint8List> unseal(List<int> body, DhKeyPair me) async {
  if (body.length < minSealedLength ||
      body.length > maxSealedLength ||
      body[0] != sealVersion) {
    throw const CryptoFailure('bad_seal');
  }
  final data = Uint8List.fromList(body);
  final ePub = Uint8List.sublistView(data, 1, 33);
  final nonce = Uint8List.sublistView(data, 33, 33 + aeadNonceLength);
  final ct = Uint8List.sublistView(data, 33 + aeadNonceLength);
  SecretBytes? shared;
  SecretBytes? key;
  try {
    shared = await x25519(me.privateKey, ePub);
    key = await _sealKey(shared, ePub, me.publicKey);
    return await xchachaDecrypt(
      key: key.bytes,
      nonce: nonce,
      ciphertext: ct,
      aad: concatBytes([
        [sealVersion],
        ePub,
        me.publicKey,
      ]),
    );
  } on CryptoFailure {
    throw const CryptoFailure('bad_seal');
  } finally {
    shared?.destroy();
    key?.destroy();
  }
}
