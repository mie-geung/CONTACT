// 받은 사진 머리 확인(jpegSize, S7 넓은 검정 문제 3): JPEG 의 가로·세로만 읽고, JPEG 가 아니거나 모양이 틀리면 null.

import 'dart:typed_data';

import 'package:contact/src/features/photo/jpeg_header.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'photo_test_helpers.dart';

void main() {
  test('준비한 JPEG 의 크기를 읽는다(EXIF·ICC 가 앞에 있어도)', () {
    final p = preparePhotoSync(testJpeg(120, 70, gps: true));
    expect(jpegSize(p.jpeg), (120, 70));
    expect(isJpegOfSize(p.jpeg, 120, 70), isTrue);
    expect(isJpegOfSize(p.jpeg, 121, 70), isFalse);
    // 메타가 든 원본(APP1·APP2 조각을 건너뛰어 SOF 를 찾음).
    expect(jpegSize(testJpeg(33, 44, gps: true, icc: true)), (33, 44));
  });

  test('JPEG 가 아니면 null(PNG·GIF·빈 것·잘린 것)', () {
    final im = img.Image(width: 10, height: 10);
    expect(jpegSize(Uint8List.fromList(img.encodePng(im))), isNull);
    expect(jpegSize(Uint8List.fromList(img.encodeGif(im))), isNull);
    expect(jpegSize(Uint8List(0)), isNull);
    expect(jpegSize(Uint8List.fromList([0xFF, 0xD8])), isNull);
    final j = testJpeg(10, 10);
    expect(jpegSize(Uint8List.sublistView(j, 0, 30)), isNull);
  });

  test('SOF 전에 스캔이 시작되거나 길이가 틀리면 null', () {
    expect(
      jpegSize(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02])),
      isNull,
    );
    expect(
      jpegSize(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x01, 0x00])),
      isNull,
    );
    // 가로 0.
    expect(
      jpegSize(
        Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xC0,
          0x00,
          0x0B,
          8,
          0x00,
          0x10,
          0x00,
          0x00,
          1,
          1,
          0x11,
          0,
        ]),
      ),
      isNull,
    );
  });

  test('드문 JPEG 종류(무손실 SOF3)는 받지 않음', () {
    final b = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xC3,
      0x00,
      0x0B,
      8,
      0x00,
      0x10,
      0x00,
      0x10,
      1,
      1,
      0x11,
      0,
    ]);
    expect(jpegSize(b), isNull);
    b[3] = 0xC2; // 점진 JPEG 는 받음
    expect(jpegSize(b), (16, 16));
  });
}
