// 사진 준비(S7): EXIF·GPS·ICC 제거, 방향 굽기, 긴 변 2000, 읽을 수 없는 사진·너무 큰 그림 거부.

import 'dart:typed_data';

import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'photo_test_helpers.dart';

void main() {
  test('prepare_strips_exif_gps (GPS·기기 이름·ICC 가 결과에 없음)', () {
    final input = testJpeg(64, 48, gps: true, icc: true);
    // 입력에는 정말 메타가 있다(시험이 헛돌지 않게).
    expect(jpegMarkers(input), contains(0xFFE1));
    expect(jpegMarkers(input), contains(0xFFE2));
    expect(containsAscii(input, 'TestPhoneMaker'), isTrue);

    final out = preparePhotoSync(input);
    final markers = jpegMarkers(out.jpeg);
    expect(markers, isNot(contains(0xFFE1)), reason: 'APP1(Exif·XMP) 없음');
    expect(markers, isNot(contains(0xFFE2)), reason: 'APP2(ICC) 없음');
    expect(markers, isNot(contains(0xFFFE)), reason: 'COM 없음');
    expect(containsAscii(out.jpeg, 'Exif'), isFalse);
    expect(containsAscii(out.jpeg, 'TestPhoneMaker'), isFalse);
    final decoded = img.decodeJpg(out.jpeg)!;
    expect(decoded.exif.isEmpty, isTrue);
    expect(decoded.exif.gpsIfd.gpsLatitude, isNull);
    expect(decoded.iccProfile, isNull);
    expect((out.width, out.height), (64, 48));
  });

  test('prepare_bakes_orientation (EXIF 방향 6 → 픽셀이 돌아가고 방향 표시는 없음)', () {
    // 40×20 그림 + 방향 6(시계 방향 90도로 돌려 보여야 함) → 결과는 20×40.
    final out = preparePhotoSync(testJpeg(40, 20, orientation: 6));
    expect((out.width, out.height), (20, 40));
    final d = img.decodeJpg(out.jpeg)!;
    expect((d.width, d.height), (20, 40));
    expect(d.exif.imageIfd.hasOrientation, isFalse);
    // 원래 왼쪽 위(빨강)는 90도 시계 방향으로 돌면 오른쪽 위로 간다.
    final tr = d.getPixel(d.width - 2, 1);
    final tl = d.getPixel(1, 1);
    expect(tr.r > 150 && tr.b < 100, isTrue, reason: '오른쪽 위가 빨강');
    expect(tl.b > 150 && tl.r < 100, isTrue, reason: '왼쪽 위가 파랑');
  });

  test('prepare_resizes_long_edge_2000 (3000×1200 → 2000×800, 작은 것은 그대로)', () {
    final big = preparePhotoSync(testJpeg(3000, 1200));
    expect((big.width, big.height), (2000, 800));
    final tall = preparePhotoSync(testJpeg(900, 2400));
    expect((tall.width, tall.height), (750, 2000));
    final small = preparePhotoSync(testJpeg(300, 200));
    expect((small.width, small.height), (300, 200));
    expect(big.jpeg.length, lessThanOrEqualTo(maxPhotoJpegBytes));
  });

  test('prepare_rejects_undecodable (아무 바이트·빈 바이트·잘린 JPEG)', () {
    expect(
      () => preparePhotoSync(Uint8List.fromList(List.filled(500, 0x42))),
      throwsA(isA<PhotoPrepareException>()),
    );
    expect(
      () => preparePhotoSync(Uint8List(0)),
      throwsA(isA<PhotoPrepareException>()),
    );
    final j = testJpeg(50, 50);
    expect(
      () => preparePhotoSync(Uint8List.sublistView(j, 0, 30)),
      throwsA(isA<PhotoPrepareException>()),
    );
  });

  test('prepare_rejects_huge_dimensions (머리만 보고 40MP 넘는 그림 거부)', () {
    // 픽셀 데이터는 작지만 머리(SOF0)에 아주 큰 크기를 적은 JPEG(디코드하지 않고 거부해야 함).
    final b = Uint8List.fromList(testJpeg(8, 8));
    var i = 2;
    while (!(b[i] == 0xFF && b[i + 1] == 0xC0)) {
      i += 2 + ((b[i + 2] << 8) | b[i + 3]);
    }
    final bd = ByteData.sublistView(b);
    bd.setUint16(i + 5, 20000); // 세로
    bd.setUint16(i + 7, 20000); // 가로
    expect(
      () => preparePhotoSync(b),
      throwsA(
        isA<PhotoPrepareException>().having(
          (e) => e.kind,
          'kind',
          'dimensions',
        ),
      ),
    );
  });

  test('16비트 PNG 는 메모리 예산으로 더 작게 묶음(25MP 거부, S7 고침 6)', () {
    // 작은 16비트 PNG 의 머리(IHDR)만 5000×5000 으로 고친다 — 8비트면 통과할 크기지만 16비트는 한 점에 8바이트.
    Uint8List withSize(int bits, int w, int h) {
      final small = img.Image(
        width: 4,
        height: 4,
        format: bits == 16 ? img.Format.uint16 : img.Format.uint8,
      );
      final b = Uint8List.fromList(img.encodePng(small));
      expect(b[24], bits); // IHDR 의 비트 깊이
      final bd = ByteData.sublistView(b);
      bd.setUint32(16, w);
      bd.setUint32(20, h);
      // IHDR 조각의 검사 합(CRC-32, 종류 4바이트 + 내용 13바이트)도 다시 계산한다.
      bd.setUint32(29, _crc32(b.sublist(12, 29)));
      return b;
    }

    expect(
      () => preparePhotoSync(withSize(16, 5000, 5000)),
      throwsA(
        isA<PhotoPrepareException>().having(
          (e) => e.kind,
          'kind',
          'dimensions',
        ),
      ),
    );
    // 8비트 같은 크기는 크기 검사를 지나 디코드로 간다(픽셀이 모자라 format 실패).
    expect(
      () => preparePhotoSync(withSize(8, 5000, 5000)),
      throwsA(
        isA<PhotoPrepareException>().having(
          (e) => e.kind,
          'kind',
          isNot('dimensions'),
        ),
      ),
    );
  });

  test('흔한 형식만 받음: TIFF·EXR·PSD 류는 거부, GIF·BMP·WebP 는 받음 (④ 최종 검정)', () {
    final im = img.Image(width: 8, height: 6);
    img.fill(im, color: img.ColorRgb8(10, 200, 30));
    // 실수 TIFF(한 점에 16바이트로 풀림) — 머리의 가로·세로만으로는 메모리를 가늠할 수 없다.
    final f = img.Image(
      width: 8,
      height: 6,
      format: img.Format.float32,
      numChannels: 4,
    );
    for (final input in [
      img.encodeTiff(im),
      img.encodeTiff(f),
      img.encodeTga(im),
    ]) {
      expect(
        () => preparePhotoSync(input),
        throwsA(isA<PhotoPrepareException>()),
      );
    }
    for (final input in [img.encodeGif(im), img.encodeBmp(im)]) {
      final out = preparePhotoSync(input);
      expect((out.width, out.height), (8, 6));
    }
  });

  test('투명 PNG 는 흰 바탕 JPEG 로', () {
    final im = img.Image(width: 10, height: 10, numChannels: 4);
    img.fill(im, color: img.ColorRgba8(0, 0, 0, 0));
    final out = preparePhotoSync(img.encodePng(im));
    final d = img.decodeJpg(out.jpeg)!;
    final px = d.getPixel(5, 5);
    expect(px.r > 240 && px.g > 240 && px.b > 240, isTrue);
  });

  test('preparePhoto 는 다른 isolate 에서 같은 결과', () async {
    final out = await preparePhoto(testJpeg(30, 20, gps: true));
    expect((out.width, out.height), (30, 20));
    expect(jpegMarkers(out.jpeg), isNot(contains(0xFFE1)));
  });
}

// PNG 조각 검사 합(CRC-32, 시험에서 머리를 고칠 때만 씀 — 암호가 아님).
int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final x in data) {
    c ^= x;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}
