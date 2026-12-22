// 사진 준비(S7, PLAN 2.6): 고른 사진을 보낼 수 있는 JPEG 로 다시 만든다.
//
// 순서(별도 isolate 에서 — 화면이 멈추지 않게):
//   0. 형식은 JPEG·PNG·GIF·WebP·BMP 만(그 밖은 "보낼 수 없어요").
//   1. 머리만 읽어 가로·세로를 안다. 픽셀 수가 [maxPhotoPixels] 를 넘거나, 풀었을 때 메모리가 [maxDecodeBytes] 를
//      넘으면(16비트 PNG 는 한 점에 8바이트) 거부(디코드하다 메모리가 터지지 않게). `image` 안쪽 디코더의 한도도
//      같은 픽셀 수로 묶는다.
//   2. 디코드(움직이는 그림은 첫 장) → EXIF 방향을 픽셀에 굽기(bakeOrientation).
//   3. 긴 변이 [sendPhotoMaxSide] 보다 길면 줄인다.
//   4. **새 흰 바탕 그림**에 픽셀만 옮긴다. 새 그림에는 EXIF(GPS·기기 정보·찍은 시각)·ICC·글 메타가 없고, 투명한
//      부분은 흰색이 된다(JPEG 는 투명을 모름).
//   5. JPEG 품질 80. 봉한 blob 이 10MiB 를 넘을 크기면 품질 60으로 한 번 더, 그래도 크면 거부.
// 결과 바이트는 메모리에만 둔다(디스크에 평문을 쓰지 않음, 부르는 쪽이 다 쓰면 0으로 덮음).

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../crypto/payload.dart' show maxPhotoBytes;
import '../../crypto/primitives.dart' show aeadNonceLength, aeadTagLength;

/// 보낼 때 긴 변의 최대(px, PROTOCOL 14장).
const int sendPhotoMaxSide = 2000;

/// 디코드해 볼 가장 큰 그림(가로×세로, 40MP, 제안). image_picker 가 이미 2000 으로 줄이지만, 줄이지 못한
/// 형식이 오면 이것으로 막는다.
const int maxPhotoPixels = 40 * 1000 * 1000;

/// 푼 그림 하나가 쓸 메모리의 최대(바이트, 제안 — S7 넓은 검정 문제 6). 8비트 그림은 한 점에 4바이트라 40MP 와 같고,
/// 16비트 PNG 는 한 점에 8바이트라 20MP 까지.
const int maxDecodeBytes = maxPhotoPixels * 4;

/// JPEG 품질(제안: 80, 너무 크면 [fallbackJpegQuality]).
const int photoJpegQuality = 80;
const int fallbackJpegQuality = 60;

/// 봉하면 붙는 바이트(판 1 + nonce 24 + 태그 16).
const int photoBlobOverhead = 1 + aeadNonceLength + aeadTagLength;

/// JPEG 가 이보다 크면 봉한 blob 이 10MiB 를 넘는다.
const int maxPhotoJpegBytes = maxPhotoBytes - photoBlobOverhead;

/// 고른 사진을 읽은 바이트가 이보다 크면 보지 않고 거부(제안, 줄인 뒤의 사진은 보통 몇 MB 이하).
const int maxPickedBytes = 50 * 1024 * 1024;

/// 준비가 끝난 사진(메모리의 JPEG).
class PreparedPhoto {
  PreparedPhoto({
    required this.jpeg,
    required this.width,
    required this.height,
  });

  final Uint8List jpeg;
  final int width;
  final int height;

  @override
  String toString() => 'PreparedPhoto($width×$height)';
}

/// 보낼 수 없는 사진(읽을 수 없는 형식·너무 큼). [kind] 만 담는다.
class PhotoPrepareException implements Exception {
  const PhotoPrepareException(this.kind);

  final String kind;

  @override
  String toString() => 'PhotoPrepareException($kind)';
}

/// [input] 을 별도 isolate 에서 준비한다. 실패는 [PhotoPrepareException].
Future<PreparedPhoto> preparePhoto(Uint8List input) =>
    Isolate.run(() => preparePhotoSync(input));

/// [preparePhoto] 의 본체(같은 isolate, 시험용으로도 씀). 예상 못 한 오류도 [PhotoPrepareException] 으로 바꾼다.
PreparedPhoto preparePhotoSync(Uint8List input) {
  try {
    return _prepare(input);
  } on PhotoPrepareException {
    rethrow;
  } catch (_) {
    // 이상한 그림에서 디코더·굽기·줄이기·인코드가 던지는 오류(메모리 부족 포함).
    throw const PhotoPrepareException('format');
  }
}

PreparedPhoto _prepare(Uint8List input) {
  if (input.isEmpty || input.length > maxPickedBytes) {
    throw const PhotoPrepareException('size');
  }
  // 안쪽 디코더(움직이는 그림의 모든 장 포함)도 같은 픽셀 수로 묶는다. 디코더를 만들 때 읽는 값이라 먼저.
  img.Decoder.defaultMaxPixels = maxPhotoPixels;
  final decoder = img.findDecoderForData(input);
  // 사진 보관함에 흔한 형식만(④ 최종 검정, 제안). TIFF·EXR(한 점에 16바이트 실수)·PSD(층마다 그림)·PVR·TGA·PNM·
  // ICO 는 머리의 가로·세로만으로 푼 메모리를 가늠할 수 없어 받지 않는다(HEIC 는 고르기가 JPEG 로 바꿔 줌).
  if (decoder == null ||
      decoder is! img.JpegDecoder &&
          decoder is! img.PngDecoder &&
          decoder is! img.GifDecoder &&
          decoder is! img.WebPDecoder &&
          decoder is! img.BmpDecoder) {
    throw const PhotoPrepareException('format');
  }
  final img.DecodeInfo? info;
  try {
    info = decoder.startDecode(input);
  } catch (_) {
    throw const PhotoPrepareException('format');
  }
  if (info == null || info.width < 1 || info.height < 1) {
    throw const PhotoPrepareException('format');
  }
  final pixels = info.width * info.height;
  final bytesPerPixel = (info is img.PngInfo && info.bits > 8) ? 8 : 4;
  if (pixels > maxPhotoPixels || pixels * bytesPerPixel > maxDecodeBytes) {
    throw const PhotoPrepareException('dimensions');
  }
  img.Image? decoded;
  try {
    decoded = decoder.decode(input, frame: 0);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) throw const PhotoPrepareException('format');

  var pic = img.bakeOrientation(decoded);
  final long = pic.width > pic.height ? pic.width : pic.height;
  if (long > sendPhotoMaxSide) {
    pic = pic.width >= pic.height
        ? img.copyResize(
            pic,
            width: sendPhotoMaxSide,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            pic,
            height: sendPhotoMaxSide,
            interpolation: img.Interpolation.average,
          );
  }

  // 새 그림(메타 없음) + 흰 바탕에 픽셀만 얹는다.
  final clean = img.Image(width: pic.width, height: pic.height);
  img.fill(clean, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(clean, pic);

  var jpeg = img.encodeJpg(clean, quality: photoJpegQuality);
  if (jpeg.length > maxPhotoJpegBytes) {
    jpeg = img.encodeJpg(clean, quality: fallbackJpegQuality);
  }
  if (jpeg.length > maxPhotoJpegBytes) {
    throw const PhotoPrepareException('too_large');
  }
  return PreparedPhoto(jpeg: jpeg, width: clean.width, height: clean.height);
}
