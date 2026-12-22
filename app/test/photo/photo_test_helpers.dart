// 사진(S7) 시험 도우미: 메타가 든 테스트 JPEG 만들기, JPEG 조각(marker) 훑기.

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// [w]×[h] 테스트 JPEG. [gps] 면 GPS·기기 이름을, [orientation] 이 있으면 EXIF 방향을 넣는다.
/// 왼쪽 위 칸은 빨강, 나머지는 파랑(방향 굽기 확인용).
Uint8List testJpeg(
  int w,
  int h, {
  bool gps = false,
  int? orientation,
  bool icc = false,
}) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(0, 0, 255));
  img.fillRect(
    im,
    x1: 0,
    y1: 0,
    x2: (w ~/ 4).clamp(1, w),
    y2: (h ~/ 4).clamp(1, h),
    color: img.ColorRgb8(255, 0, 0),
  );
  if (gps) {
    im.exif.imageIfd.make = 'TestPhoneMaker';
    im.exif.gpsIfd.gpsLatitudeRef = 'N';
    im.exif.gpsIfd.gpsLatitude = 37.5665;
    im.exif.gpsIfd.gpsLongitudeRef = 'E';
    im.exif.gpsIfd.gpsLongitude = 126.978;
  }
  if (orientation != null) im.exif.imageIfd.orientation = orientation;
  if (icc) {
    im.iccProfile = img.IccProfile(
      'test',
      img.IccProfileCompression.none,
      Uint8List.fromList(List<int>.filled(200, 7)),
    );
  }
  return img.encodeJpg(im, quality: 90);
}

/// JPEG 의 머리 조각 표식들(SOS 전까지): 0xFFE0(APP0), 0xFFE1(APP1: Exif·XMP), 0xFFE2(APP2: ICC), 0xFFFE(COM) …
List<int> jpegMarkers(Uint8List jpeg) {
  final out = <int>[];
  var i = 2; // FFD8 다음
  while (i + 4 <= jpeg.length) {
    if (jpeg[i] != 0xFF) break;
    final marker = 0xFF00 | jpeg[i + 1];
    out.add(marker);
    if (marker == 0xFFDA) break; // SOS: 여기부터 그림 데이터
    final len = (jpeg[i + 2] << 8) | jpeg[i + 3];
    i += 2 + len;
  }
  return out;
}

/// [bytes] 안에 [needle] 글자(ASCII)가 있는지.
bool containsAscii(Uint8List bytes, String needle) {
  final n = needle.codeUnits;
  outer:
  for (var i = 0; i + n.length <= bytes.length; i++) {
    for (var j = 0; j < n.length; j++) {
      if (bytes[i + j] != n[j]) continue outer;
    }
    return true;
  }
  return false;
}
