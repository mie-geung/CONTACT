// 평문 패딩 (PROTOCOL 7장).
//
// `pt = JSON바이트 || 0x80 || 0x00…`. 0x00 의 개수는 **inner 전체 길이**(type 0x01·0x02 모두)가
// 256의 배수가 되도록 정한다. pt 만 맞추면 type 0x02 가 176바이트 더 길어 서버가 봉투 크기로
// "새 연결"을 알아채기 때문이다. 그래서 패딩 길이를 정할 때 inner 의 나머지 길이([overhead])를
// 함께 받는다(session.dart 가 계산해 넘김).
//
// 패딩(0x80 과 뒤의 0x00 들)은 1~256바이트. 풀 때는 끝의 0x00 을 최대 255개까지만 보고,
// 그다음이 0x80 이 아니면 거부한다.

import 'dart:typed_data';

import 'crypto_failure.dart';

/// inner 길이 단위.
const int paddingBlock = 256;

/// [json] 뒤에 패딩을 붙인다. [overhead] = inner 에서 평문을 뺀 나머지 바이트 수
/// (머리·헤더·태그). 결과 평문 길이 + [overhead] 가 256의 배수가 된다.
Uint8List padPlaintext(List<int> json, int overhead) {
  if (overhead < 0) {
    throw ArgumentError.value(overhead, 'overhead');
  }
  final padLen = paddingBlock - ((overhead + json.length) % paddingBlock);
  // padLen 은 항상 1..256.
  final out = Uint8List(json.length + padLen);
  out.setAll(0, json);
  out[json.length] = 0x80;
  return out;
}

/// 패딩을 떼어 JSON 바이트를 돌려준다. 틀리면 [CryptoFailure]('bad_padding').
Uint8List unpadPlaintext(List<int> pt) {
  var i = pt.length - 1;
  var zeros = 0;
  while (i >= 0 && pt[i] == 0x00 && zeros < paddingBlock - 1) {
    i--;
    zeros++;
  }
  if (i < 0 || pt[i] != 0x80) {
    throw const CryptoFailure('bad_padding');
  }
  return Uint8List.fromList(pt.sublist(0, i));
}
