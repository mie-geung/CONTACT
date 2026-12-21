// DB 필드 암호화(PROTOCOL 13장).
//
// 형식: `0x01 || nonce(24, 무작위) || XChaCha20-Poly1305(key, nonce, 평문, aad)`.
// aad = "<표>.<열>:<행 ID>". 그래서 암호문을 다른 행·다른 열로 옮겨 붙이면(행 바꿔치기) 열리지 않는다.
// 행 ID 는 앱이 INSERT 전에 만든 무작위 ID 다(자동 증가 번호 아님) — aad 에 들어가야 하므로.
//
// 열쇠는 두 가지다:
// - 메시지 내용·outbox 봉투·사진 열쇠: 그 행의 만료 칸 열쇠 `exp_*`(칸이 끝나면 열쇠째 사라짐).
// - 이름·세션 상태·opk·토큰 등 오래 가는 값: `db_key`.
//
// 원시 연산은 primitives.dart 의 `sealWithRandomNonce`/`openWithRandomNonce` 를 그대로 쓴다
// (`package:cryptography` 를 여기서 import 하지 않는다).

import 'dart:convert';
import 'dart:typed_data';

import '../crypto/b64u.dart';
import '../crypto/primitives.dart';

/// 새 행 ID(16바이트 보안 난수, b64u 22글자).
String newRowId() => b64uEncode(randomBytes(16));

/// aad 바이트: "<표>.<열>:<행 ID>".
Uint8List fieldAad(String table, String column, String rowId) =>
    Uint8List.fromList(utf8.encode('$table.$column:$rowId'));

/// [plaintext] 를 암호화한다.
Future<Uint8List> encryptField({
  required List<int> key,
  required String table,
  required String column,
  required String rowId,
  required List<int> plaintext,
}) => sealWithRandomNonce(
  key: key,
  plaintext: plaintext,
  aad: fieldAad(table, column, rowId),
);

/// [box] 를 푼다. 열쇠·aad·형식이 틀리면 `CryptoFailure`.
Future<Uint8List> decryptField({
  required List<int> key,
  required String table,
  required String column,
  required String rowId,
  required List<int> box,
}) => openWithRandomNonce(
  key: key,
  box: box,
  aad: fieldAad(table, column, rowId),
);
