// 사진 blob 형식(S7, PROTOCOL 13장): 왕복, 해시·크기·열쇠 틀림 거부, 10MiB 한도.

import 'dart:typed_data';

import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/payload.dart' show maxPhotoBytes;
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/features/photo/photo_blob.dart';
import 'package:contact/src/features/photo/photo_meta.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:flutter_test/flutter_test.dart';

import 'photo_test_helpers.dart';

Matcher failsWith(String kind) =>
    throwsA(isA<CryptoFailure>().having((f) => f.code, 'code', kind));

void main() {
  test(
    'blob_format_roundtrip (0x01 ‖ nonce24 ‖ 암호문+태그, 같은 바이트를 열면 원래 JPEG)',
    () async {
      final jpeg = testJpeg(20, 10);
      final key = randomBytes(32);
      final s = await sealPhoto(key, jpeg);
      expect(s.blob[0], 0x01);
      expect(s.blob.length, jpeg.length + photoBlobOverhead);
      expect(s.sha256, await sha256(s.blob));
      // 평문 JPEG 표식(FFD8)으로 시작하지 않음.
      expect(s.blob[0] == 0xFF && s.blob[1] == 0xD8, isFalse);
      final back = await openReceivedPhoto(
        blob: s.blob,
        size: s.blob.length,
        sha256Expected: s.sha256,
        key: key,
      );
      expect(back, jpeg);
      expect(await openPhotoFile(s.blob, key), jpeg);
      // 같은 사진을 두 번 봉해도 nonce 가 달라 바이트가 다르다.
      final s2 = await sealPhoto(key, jpeg);
      expect(s2.blob, isNot(s.blob));
    },
  );

  test('blob_sha_mismatch_rejected (해시·크기·열쇠·aad 틀림)', () async {
    final jpeg = testJpeg(20, 10);
    final key = randomBytes(32);
    final s = await sealPhoto(key, jpeg);
    final bad = Uint8List.fromList(s.blob)..[40] ^= 1;
    await expectLater(
      openReceivedPhoto(
        blob: bad,
        size: bad.length,
        sha256Expected: s.sha256,
        key: key,
      ),
      failsWith('bad_hash'),
    );
    await expectLater(
      openReceivedPhoto(
        blob: s.blob,
        size: s.blob.length + 1,
        sha256Expected: s.sha256,
        key: key,
      ),
      failsWith('bad_size'),
    );
    await expectLater(
      openReceivedPhoto(
        blob: s.blob,
        size: s.blob.length,
        sha256Expected: s.sha256,
        key: randomBytes(32),
      ),
      failsWith('bad_tag'),
    );
    // 해시가 맞아도(보낸 쪽이 해시를 함께 바꿈) 태그가 틀리면 거부.
    await expectLater(
      openReceivedPhoto(
        blob: bad,
        size: bad.length,
        sha256Expected: await sha256(bad),
        key: key,
      ),
      failsWith('bad_tag'),
    );
  });

  test('blob_size_limit (봉한 뒤 10MiB 초과 거부, 0바이트 거부)', () async {
    final key = randomBytes(32);
    final tooBig = Uint8List(maxPhotoJpegBytes + 1);
    await expectLater(sealPhoto(key, tooBig), failsWith('too_large'));
    final fits = await sealPhoto(key, Uint8List(maxPhotoJpegBytes));
    expect(fits.blob.length, maxPhotoBytes);
    await expectLater(
      openReceivedPhoto(
        blob: Uint8List(0),
        size: 0,
        sha256Expected: fits.sha256,
        key: key,
      ),
      failsWith('bad_size'),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('PhotoMeta 왕복과 모양 검사', () {
    const m = PhotoMeta(
      blob: 'AAAAAAAAAAAAAAAAAAAAAA',
      sha256: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      size: 1234,
      width: 300,
      height: 200,
    );
    final back = PhotoMeta.decode(m.encode())!;
    expect(
      (back.blob, back.sha256, back.size, back.width, back.height),
      (m.blob, m.sha256, 1234, 300, 200),
    );
    expect(PhotoMeta.decode(null), isNull);
    expect(PhotoMeta.decode([1, 2, 3]), isNull);
    expect(PhotoMeta.decode('{"b":"x"}'.codeUnits), isNull);
  });
}
