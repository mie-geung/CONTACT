// 배달 토큰 (PROTOCOL 2장).
//
// `delivery_token` 32바이트는 무작위이고 친구에게만 준다(카드·hello 안에). 친구는 봉투를 보낼 때
// 이 토큰을 낸다. 서버는 `delivery_hash = SHA-256(delivery_token)` 만 저장한다.

import 'dart:typed_data';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'primitives.dart';

/// 토큰 길이(바이트).
const int deliveryTokenLength = 32;

/// 새 배달 토큰(보안 난수 32바이트).
SecretBytes newDeliveryToken() =>
    SecretBytes.adopt(randomBytes(deliveryTokenLength));

/// `delivery_hash = SHA-256(delivery_token)`.
Future<Uint8List> deliveryHashOf(SecretBytes token) async {
  if (token.length != deliveryTokenLength) {
    throw const CryptoFailure('bad_key');
  }
  return sha256(token.bytes);
}
