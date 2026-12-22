// 실제 사진 고르기 구현(ImagePickerPhotoPicker)의 임시 파일 정리 시험(S7 넓은 검정 문제 1·2·13).
//
// image_picker 가 실제로 쓰는 배치를 흉내 낸다(플러그인 소스로 확인):
// - Android: 원본을 `cache/<UUID>/<이름>` 에 복사(지우지 않음) + 줄인 사본 `cache/scaled_<이름>` 만 돌려줌.
// - iOS: `tmp/image_picker_<GUID>.jpg`(path_provider 임시 폴더 `Library/Caches` 와 다른 폴더).
// 고른 뒤·다시 켠 뒤 두 폴더 어디에도 사진 바이트가 남지 않아야 하고, image_picker 가 만들지 않은 항목은 그대로여야 한다.

import 'dart:io';

import 'package:contact/src/features/photo/photo_picker.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

// pickImage 만 바꾼 가짜(플랫폼 채널 없이 파일 배치만 만든다).
class _FakePicker extends ImagePicker {
  _FakePicker(this.onPick);
  final Future<XFile?> Function() onPick;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) => onPick();
}

const _uuid = '3f2b9c1e-1111-4a2b-9c3d-123456789abc';

List<String> _left(Directory d) => [
  for (final e in d.listSync(recursive: true))
    e.path.substring(d.path.length + 1),
]..sort();

void main() {
  late Directory cache; // Android cacheDir / iOS Library/Caches
  late Directory tmp; // iOS tmp/
  setUp(() {
    cache = Directory.systemTemp.createTempSync('picker_cache');
    tmp = Directory.systemTemp.createTempSync('picker_tmp');
  });
  tearDown(() {
    cache.deleteSync(recursive: true);
    tmp.deleteSync(recursive: true);
  });

  ImagePickerPhotoPicker make(Future<XFile?> Function() onPick) =>
      ImagePickerPhotoPicker(
        picker: _FakePicker(onPick),
        tempDirs: () async => [cache, tmp],
      );

  // Android 배치: 원본 복사본 폴더 + 줄인 사본.
  Future<XFile?> android() async {
    final dir = Directory('${cache.path}/$_uuid')..createSync();
    File('${dir.path}/IMG_1.jpg').writeAsBytesSync([0xFF, 0xD8, 1, 2, 3]);
    final scaled = File('${cache.path}/scaled_IMG_1.jpg')
      ..writeAsBytesSync([0xFF, 0xD8, 9]);
    return XFile(scaled.path);
  }

  test('Android: 고른 뒤 원본 복사본(UUID 폴더)과 줄인 사본이 모두 사라진다', () async {
    // image_picker 가 만들지 않은 항목은 건드리지 않는다.
    File('${cache.path}/other.bin').writeAsBytesSync([1]);
    final bytes = await make(android).pick();
    expect(bytes, [0xFF, 0xD8, 9]);
    expect(_left(cache), ['other.bin']);
  });

  test('iOS: tmp/ 의 image_picker 파일이 고른 뒤 사라진다', () async {
    final picker = make(() async {
      final f = File('${tmp.path}/image_picker_ABCD-1234.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 7]);
      return XFile(f.path);
    });
    expect(await picker.pick(), [0xFF, 0xD8, 7]);
    expect(_left(tmp), isEmpty);
  });

  test('읽기에 실패해도(너무 큼) 복사본은 지운다', () async {
    final picker = make(() async {
      await android();
      final big = File('${cache.path}/scaled_big.jpg')
        ..writeAsBytesSync(List.filled(16, 0));
      await (big.openSync(mode: FileMode.append)
            ..setPositionSync(maxPickedBytes + 1)
            ..writeByteSync(0))
          .close();
      return XFile(big.path);
    });
    await expectLater(picker.pick(), throwsA(isA<PhotoPrepareException>()));
    expect(_left(cache), isEmpty);
  });

  test('cleanTemp: 지난번에 남은 Android·iOS 임시 항목을 두 폴더에서 지운다', () async {
    final dir = Directory('${cache.path}/$_uuid')..createSync();
    File('${dir.path}/IMG_2.jpg').writeAsBytesSync([1]);
    File('${cache.path}/scaled_IMG_2.jpg').writeAsBytesSync([1]);
    File('${cache.path}/${_uuid}123.jpg').writeAsBytesSync([1]); // 카메라 임시
    File('${tmp.path}/image_picker_X.jpg').writeAsBytesSync([1]);
    File('${tmp.path}/keep.txt').writeAsBytesSync([1]);
    Directory('${cache.path}/not-a-uuid').createSync();
    await make(() async => null).cleanTemp();
    expect(_left(cache), ['not-a-uuid']);
    expect(_left(tmp), ['keep.txt']);
  });

  test('취소(null)면 null, 아무것도 남지 않음', () async {
    expect(await make(() async => null).pick(), isNull);
    expect(_left(cache), isEmpty);
  });

  test('이름 모양', () {
    expect(isImagePickerTempName(_uuid), isTrue);
    expect(isImagePickerTempName('${_uuid.toUpperCase()}9.jpg'), isTrue);
    expect(isImagePickerTempName('scaled_a.jpg'), isTrue);
    expect(isImagePickerTempName('image_picker_1.jpg'), isTrue);
    expect(isImagePickerTempName('media'), isFalse);
    expect(isImagePickerTempName('flutter_engine'), isFalse);
  });
}
