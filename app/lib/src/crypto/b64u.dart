// 엄격한 base64url (PROTOCOL 1장).
//
// RFC 4648 §5 base64url, 패딩(`=`) 없음. 받을 때 패딩·공백·다른 알파벳·정규형이 아닌 값
// (마지막 글자의 남는 비트가 0이 아님)은 모두 거부한다. 같은 바이트에 글자가 오직 하나만
// 대응해야 서명·비교가 흔들리지 않는다.

import 'dart:convert';
import 'dart:typed_data';

import 'crypto_failure.dart';

final RegExp _alphabet = RegExp(r'^[A-Za-z0-9_-]*$');

/// 바이트를 패딩 없는 base64url 글자로 바꾼다.
String b64uEncode(List<int> bytes) {
  final s = base64Url.encode(bytes);
  final end = s.indexOf('=');
  return end < 0 ? s : s.substring(0, end);
}

/// 패딩 없는 base64url 글자를 바이트로 바꾼다. 조금이라도 틀리면 [CryptoFailure]('bad_b64u').
///
/// [length] 를 주면 풀어낸 바이트 길이가 정확히 그 값이어야 한다.
Uint8List b64uDecode(String text, {int? length}) {
  if (!_alphabet.hasMatch(text) || text.length % 4 == 1) {
    throw const CryptoFailure('bad_b64u');
  }
  final padded = switch (text.length % 4) {
    2 => '$text==',
    3 => '$text=',
    _ => text,
  };
  final Uint8List out;
  try {
    out = base64Url.decode(padded);
  } on FormatException {
    throw const CryptoFailure('bad_b64u');
  }
  // 정규형 검사: 다시 바꿨을 때 똑같은 글자가 나와야 한다(남는 비트가 0).
  if (b64uEncode(out) != text) {
    throw const CryptoFailure('bad_b64u');
  }
  if (length != null && out.length != length) {
    throw const CryptoFailure('bad_b64u');
  }
  return out;
}

/// [text] 가 정확히 [length] 바이트를 담은 올바른 b64u 인지.
bool isB64u(String text, int length) {
  try {
    b64uDecode(text, length: length);
    return true;
  } on CryptoFailure {
    return false;
  }
}
