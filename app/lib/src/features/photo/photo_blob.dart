// 사진 blob 형식(PROTOCOL 13장, S7): `0x01 || nonce(24) || XChaCha20-Poly1305(photo_key, nonce, jpeg,
// aad = "CONTACT-v1 blob")`. 서버에 올리는 바이트와 기기에 저장하는 파일이 **같은 바이트**다(받은 쪽은 검증한 blob 을
// 그대로 파일로 둔다 — 평문을 디스크에 쓰지 않음).
//
// 받은 blob 확인 순서: 길이 == payload `size`(1~10MiB) → SHA-256 == payload `sha256`(일정 시간 비교) → 복호화.

import 'dart:convert';
import 'dart:typed_data';

import '../../crypto/bytes.dart';
import '../../crypto/crypto_failure.dart';
import '../../crypto/payload.dart' show maxPhotoBytes;
import '../../crypto/primitives.dart';

/// 사진 blob aad(PROTOCOL 6.1).
final Uint8List photoBlobAad = Uint8List.fromList(
  ascii.encode('CONTACT-v1 blob'),
);

/// 봉한 사진.
class SealedPhoto {
  SealedPhoto({required this.blob, required this.sha256});

  /// 올릴(그리고 저장할) 바이트.
  final Uint8List blob;

  /// blob 전체의 SHA-256(payload `sha256`).
  final Uint8List sha256;
}

/// [jpeg] 을 [key](32바이트)로 봉한다. 결과가 10MiB 를 넘으면 [CryptoFailure]('too_large').
Future<SealedPhoto> sealPhoto(List<int> key, List<int> jpeg) async {
  final blob = await sealWithRandomNonce(
    key: key,
    plaintext: jpeg,
    aad: photoBlobAad,
  );
  if (blob.length > maxPhotoBytes) {
    throw const CryptoFailure('too_large');
  }
  return SealedPhoto(blob: blob, sha256: await sha256(blob));
}

/// 받은 [blob] 이 payload 의 [size]·[sha256Expected] 와 맞는지 보고 [key] 로 연다. 평문 JPEG 를 돌려준다
/// (부르는 쪽이 다 쓰면 0으로 덮음). 틀리면 [CryptoFailure]('bad_size'·'bad_hash'·'bad_tag'·'bad_format').
Future<Uint8List> openReceivedPhoto({
  required Uint8List blob,
  required int size,
  required List<int> sha256Expected,
  required List<int> key,
}) async {
  if (size < 1 || size > maxPhotoBytes || blob.length != size) {
    throw const CryptoFailure('bad_size');
  }
  final h = await sha256(blob);
  if (sha256Expected.length != 32 || !constantTimeEquals(h, sha256Expected)) {
    throw const CryptoFailure('bad_hash');
  }
  return openPhotoFile(blob, key);
}

/// 저장된 사진 파일(또는 검증한 blob)을 연다. 틀리면 [CryptoFailure].
Future<Uint8List> openPhotoFile(List<int> blob, List<int> key) =>
    openWithRandomNonce(key: key, box: blob, aad: photoBlobAad);
