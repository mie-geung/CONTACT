// 요청 서명(PROTOCOL 4장).
//
// 서버는 "누가 보낸 요청인지"를 이름·전화번호 없이 기기의 서명 열쇠로만 안다. 요청마다
// 아래 바이트에 Ed25519 로 서명해 헤더 네 개(기기 ID·시각·nonce·서명)로 붙인다.
//
//   "CONTACT-v1-auth" \n METHOD \n 경로+쿼리 \n TS \n NONCE \n hex(SHA-256(본문))
//
// - 경로+쿼리는 **실제로 보내는 문자열 그대로**(api_client.dart 가 같은 문자열로 보냄).
// - 본문 해시도 **실제로 보내는 바이트** 로 만든다(본문을 문자열로 넘기면 http 패키지가 바이트를
//   바꿀 수 있어서 바이트를 직접 보낸다).
// - nonce 는 요청마다(다시 보낼 때도) 새 무작위 16바이트. 같은 nonce 를 다시 쓰면 서버가
//   `replay` 로 거절한다.
// 서명·열쇠·헤더 값은 로그에 찍지 않는다.

import 'dart:convert';
import 'dart:typed_data';

import '../crypto/b64u.dart';
import '../crypto/identity.dart';
import '../crypto/primitives.dart';

/// 서명 헤더 이름(PROTOCOL 4.1).
abstract final class SigHeaders {
  static const String device = 'X-Contact-Device';
  static const String ts = 'X-Contact-Ts';
  static const String nonce = 'X-Contact-Nonce';
  static const String sig = 'X-Contact-Sig';
}

/// nonce 길이(바이트).
const int nonceLength = 16;

/// 서명할 바이트(PROTOCOL 4.2). 줄바꿈은 0x0A 한 바이트.
Future<Uint8List> signingBytes({
  required String method,
  required String requestUri,
  required String ts,
  required String nonce,
  required List<int> body,
}) async {
  final hash = await sha256(body);
  final hex = StringBuffer();
  for (final b in hash) {
    hex.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return Uint8List.fromList(
    ascii.encode(
      'CONTACT-v1-auth\n$method\n$requestUri\n$ts\n$nonce\n${hex.toString()}',
    ),
  );
}

/// 한 기기의 서명기.
class RequestSigner {
  RequestSigner(this._keys);

  final IdentityKeys _keys;

  /// device_id(b64u 22글자).
  String get deviceId => b64uEncode(_keys.deviceId);

  /// 서명 헤더 네 개를 만든다. [nonce] 는 테스트에서만 정해 넣는다(없으면 새 무작위).
  Future<Map<String, String>> sign({
    required String method,
    required String requestUri,
    required int tsMs,
    required List<int> body,
    List<int>? nonce,
  }) async {
    final n = b64uEncode(nonce ?? randomBytes(nonceLength));
    final ts = tsMs.toString();
    final msg = await signingBytes(
      method: method,
      requestUri: requestUri,
      ts: ts,
      nonce: n,
      body: body,
    );
    final sig = await ed25519Sign(_keys.sign, msg);
    return {
      SigHeaders.device: deviceId,
      SigHeaders.ts: ts,
      SigHeaders.nonce: n,
      SigHeaders.sig: b64uEncode(sig),
    };
  }
}
