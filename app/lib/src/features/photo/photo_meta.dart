// 사진 메시지 행에 두는 메타(S7, PROTOCOL 13장): blob ID·sha256·size·w·h.
//
// 메시지 `body` 열(만료 칸 열쇠로 암호화, ‡)에 작은 JSON 으로 둔다 — 새 열·DB 판 올림 없이. 사진 열쇠는 `photo_key`
// 열(‡)에 따로. 보낸 쪽은 다시 보내기(같은 blob·열쇠로 새로 암호화)에, 받은 쪽은 내려받기·검증에 쓴다.

import 'dart:convert';
import 'dart:typed_data';

import '../../crypto/b64u.dart';
import '../../crypto/payload.dart';

class PhotoMeta {
  const PhotoMeta({
    required this.blob,
    required this.sha256,
    required this.size,
    required this.width,
    required this.height,
  });

  /// 서버 blob ID(b64u 16바이트).
  final String blob;

  /// blob 전체의 SHA-256(b64u 32바이트).
  final String sha256;

  /// blob 바이트 수.
  final int size;
  final int width;
  final int height;

  /// 받은 payload 에서.
  factory PhotoMeta.of(PhotoPayload p) => PhotoMeta(
    blob: p.blob,
    sha256: p.sha256,
    size: p.size,
    width: p.w,
    height: p.h,
  );

  /// `body` 열에 넣을 바이트.
  Uint8List encode() => Uint8List.fromList(
    utf8.encode(
      jsonEncode({'b': blob, 's': sha256, 'n': size, 'w': width, 'h': height}),
    ),
  );

  /// `body` 열에서 읽는다. 모양이 틀리면 null.
  static PhotoMeta? decode(List<int>? bytes) {
    if (bytes == null) return null;
    try {
      final m = jsonDecode(utf8.decode(bytes));
      if (m is! Map) return null;
      final b = m['b'];
      final s = m['s'];
      final n = m['n'];
      final w = m['w'];
      final h = m['h'];
      if (b is! String ||
          !isB64u(b, 16) ||
          s is! String ||
          !isB64u(s, 32) ||
          n is! int ||
          n < 1 ||
          n > maxPhotoBytes ||
          w is! int ||
          w < 1 ||
          w > maxPhotoSide ||
          h is! int ||
          h < 1 ||
          h > maxPhotoSide) {
        return null;
      }
      return PhotoMeta(blob: b, sha256: s, size: n, width: w, height: h);
    } on FormatException {
      return null;
    }
  }

  /// 이 메타와 [key](32바이트)로 photo payload 를 만든다(처음 보내기·다시 보내기).
  PhotoPayload payload({
    required String id,
    required int at,
    required int ttl,
    required int ep,
    required List<int> key,
  }) => PhotoPayload(
    id: id,
    at: at,
    ttl: ttl,
    ep: ep,
    blob: blob,
    key: b64uEncode(key),
    sha256: sha256,
    size: size,
    w: width,
    h: height,
  );

  @override
  String toString() => 'PhotoMeta($width×$height)';
}
