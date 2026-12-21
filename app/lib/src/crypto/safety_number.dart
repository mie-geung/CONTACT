// 안전 번호 (PROTOCOL 12장).
//
// 각 사람마다 fp = SHA-256("CONTACT-v1 safety" || sign_pub || dh_pub).
// 앞 30바이트를 5바이트씩 6조각으로 나눠 각 조각을 u40 으로 읽고 mod 100000 → 5자리(앞 0 채움)
// 6개 = 30자리. 두 사람의 30자리를 device_id 바이트가 작은 사람 먼저 이어 붙여 60자리.
// 화면에는 5자리씩 12묶음으로 보여 준다. 두 기기에서 같으면 중간에 끼어든 사람이 없다.

import 'dart:convert';

import 'bytes.dart';
import 'identity.dart';
import 'primitives.dart';

Future<String> _half(PublicIdentity p) async {
  final fp = await sha256(
    concatBytes([ascii.encode('CONTACT-v1 safety'), p.signPub, p.dhPub]),
  );
  final out = StringBuffer();
  for (var i = 0; i < 6; i++) {
    var v = 0;
    for (var j = 0; j < 5; j++) {
      v = (v << 8) | fp[i * 5 + j];
    }
    out.write((v % 100000).toString().padLeft(5, '0'));
  }
  return out.toString();
}

/// 두 사람의 안전 번호 60자리(숫자만). 순서와 상관없이 같은 결과.
Future<String> safetyNumber(PublicIdentity a, PublicIdentity b) async {
  final first = compareBytes(a.deviceId, b.deviceId) <= 0 ? a : b;
  final second = identical(first, a) ? b : a;
  return '${await _half(first)}${await _half(second)}';
}

/// 60자리를 5자리씩 12묶음으로 나눈다(화면 표시용).
List<String> safetyNumberGroups(String digits) => [
  for (var i = 0; i + 5 <= digits.length; i += 5) digits.substring(i, i + 5),
];
