// 평문 패딩 (PROTOCOL 7장).
//
// `pt = JSON바이트 || 0x80 || 0x00…`. 0x00 의 개수는 **inner 전체 길이**(type 0x01·0x02 모두)가
// 256의 배수이면서 **512 이상**이 되도록 정한다. pt 만 맞추면 type 0x02 가 176바이트 더 길어 서버가 봉투
// 크기로 "새 연결"을 알아채기 때문에 inner 의 나머지 길이([overhead])를 함께 받는다(session.dart 가 계산해 넘김).
// 가장 작은 inner 를 512 로 두는 까닭(S13): 연결 시작(type 0x02) 봉투는 머리가 커서 256 칸에 들어가지 못하므로,
// 256 을 허용하면 "가장 작은 봉투 = 새 연결이 아님"이 드러난다. 모든 봉투가 512 칸(봉투 585바이트)부터 시작하면
// 크기만으로는 연결 시작과 보통 메시지를 가를 수 없다.
//
// 패딩(0x80 과 뒤의 0x00 들)은 1~512바이트(256을 넘는 것은 가장 작은 칸을 채울 때뿐).
// 풀 때는 끝의 0x00 을 최대 511개까지만 보고, 그다음이 0x80 이 아니면 거부한다.

import 'dart:typed_data';

import 'crypto_failure.dart';

/// inner 길이 단위.
const int paddingBlock = 256;

/// 가장 짧은 inner(512바이트, PROTOCOL 7장 — S13). 모든 봉투가 이 칸부터 시작한다.
const int minInnerLength = 512;

/// 풀 때 볼 수 있는 0x00 의 최대 개수.
const int maxPaddingZeros = minInnerLength - 1;

/// [json] 뒤에 패딩을 붙인다. [overhead] = inner 에서 평문을 뺀 나머지 바이트 수
/// (머리·헤더·태그). 결과 평문 길이 + [overhead] 는 256의 배수이고 [minInnerLength] 이상이다.
Uint8List padPlaintext(List<int> json, int overhead) {
  if (overhead < 0) {
    throw ArgumentError.value(overhead, 'overhead');
  }
  // 0x80 한 바이트는 꼭 들어가야 하므로 +1 한 뒤 256 배수로 올린다.
  final need = overhead + json.length + 1;
  var inner = ((need + paddingBlock - 1) ~/ paddingBlock) * paddingBlock;
  if (inner < minInnerLength) inner = minInnerLength;
  final padLen = inner - overhead - json.length;
  // padLen 은 항상 1..512.
  final out = Uint8List(json.length + padLen);
  out.setAll(0, json);
  out[json.length] = 0x80;
  return out;
}

/// 패딩을 떼어 JSON 바이트를 돌려준다. 틀리면 [CryptoFailure]('bad_padding').
Uint8List unpadPlaintext(List<int> pt) {
  var i = pt.length - 1;
  var zeros = 0;
  while (i >= 0 && pt[i] == 0x00 && zeros < maxPaddingZeros) {
    i--;
    zeros++;
  }
  if (i < 0 || pt[i] != 0x80) {
    throw const CryptoFailure('bad_padding');
  }
  return Uint8List.fromList(pt.sublist(0, i));
}
