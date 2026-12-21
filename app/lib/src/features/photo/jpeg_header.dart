// 받은 사진이 정말 작은 JPEG 인지 머리만 읽어 확인한다(S7 넓은 검정 문제 3).
//
// 왜: 상대가 고친 앱으로 준비(다시 인코드)를 건너뛰면 작은 파일 안에 아주 큰 그림(예: 168KB PNG 가 12000×12000 —
// 풀면 수백 MB)을 넣어 보낼 수 있다. 그 사진을 화면이 풀려고 하면 앱이 메모리 부족으로 꺼진다. 그래서 받는 쪽은
// 1) 첫 두 바이트가 JPEG 시작(FF D8)이고 2) 그림 크기 조각(SOF)의 가로·세로가 사진 메타의 w·h(최대 4,000)와 같은지
// 본다. 픽셀은 풀지 않는다(순수 함수, 빠름). 암호 연산이 아니라 파일 모양 읽기다.

import 'dart:typed_data';

/// JPEG 의 (가로, 세로). JPEG 가 아니거나 모양이 틀리면 null.
///
/// 받아들이는 그림 종류는 기본·확장·점진(SOF0·SOF1·SOF2, 휴대폰이 푸는 보통 JPEG)뿐. 산술 부호·무손실 등 드문
/// 종류는 null.
(int, int)? jpegSize(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i < b.length) {
    if (b[i] != 0xFF) return null;
    // 채움 바이트(FF 여러 개)는 건너뛴다.
    while (i < b.length && b[i] == 0xFF) {
      i++;
    }
    if (i >= b.length) return null;
    final marker = b[i++];
    // 길이 없는 표시.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
    // 그림 크기를 알기 전에 끝·스캔 시작이 오면 틀린 모양.
    if (marker == 0xD9 || marker == 0xDA || marker == 0xD8) return null;
    if (i + 2 > b.length) return null;
    final len = (b[i] << 8) | b[i + 1];
    if (len < 2 || i + len > b.length) return null;
    if (marker >= 0xC0 && marker <= 0xCF) {
      // C4(허프만 표)·C8(예약)·CC(산술 표)는 SOF 가 아니다.
      if (marker == 0xC4 || marker == 0xC8 || marker == 0xCC) {
        i += len;
        continue;
      }
      if (marker > 0xC2) return null; // 드문 종류는 받지 않음.
      if (len < 8) return null;
      final h = (b[i + 3] << 8) | b[i + 4];
      final w = (b[i + 5] << 8) | b[i + 6];
      if (w < 1 || h < 1) return null;
      return (w, h);
    }
    i += len;
  }
  return null;
}

/// [plain] 이 가로 [width]·세로 [height] 인 JPEG 인지.
bool isJpegOfSize(Uint8List plain, int width, int height) {
  final s = jpegSize(plain);
  return s != null && s.$1 == width && s.$2 == height;
}
