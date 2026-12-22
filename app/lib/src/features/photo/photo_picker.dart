// 사진 고르기 플러그인(S7). 화면은 [PhotoPicker] 인터페이스만 본다(시험은 가짜).
//
// 실제 구현 [ImagePickerPhotoPicker]:
// - `pickImage(gallery, maxWidth/maxHeight 2000, imageQuality 80, requestFullMetadata: false)`. iOS 는 PHPicker,
//   Android 는 사진 선택기라 권한 창이 없다(사진 전체에 접근하지 않음).
// - image_picker 는 고른 사진을 앱 임시 폴더에 **복사해 두고** 그 경로를 준다. 어디에 무엇을 쓰는지(플러그인 소스로 확인):
//   - Android(image_picker_android 0.8.13): 원본을 `cacheDir/<UUID>/<원래 이름>` 에 복사하고(GPS 등 원래 정보 그대로),
//     줄인 사본을 `cacheDir/scaled_<이름>` 에 새로 써서 **줄인 것의 경로만** 돌려준다. 원본 복사본은 지우지 않는다.
//   - iOS(image_picker_ios 0.8.13): `NSTemporaryDirectory()`(앱의 `tmp/`)에 `image_picker_<GUID>.jpg`.
//     path_provider 의 임시 폴더는 iOS 에서 `Library/Caches` 라 다른 폴더다 — 그래서 둘 다 본다.
// - 그래서 바이트를 읽은 **직후**: 돌려받은 파일을 지우고, 고르기 전에 없던 image_picker 모양 항목(UUID 로 시작하는
//   폴더·파일, `scaled_`·`image_picker` 이름)을 위 폴더들에서 모두 지운다.
// - 지우지 못하고 앱이 꺼진 경우를 위해 앱이 켜질 때 [PhotoPicker.cleanTemp] 가 같은 모양의 항목을 모두 지운다
//   (최선 노력 — 실기기 확인 목록).
// - 사진 내용·경로는 로그에 찍지 않는다.

import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'photo_prepare.dart';

/// 갤러리에서 사진 하나 고르기.
abstract interface class PhotoPicker {
  /// 사진 하나의 바이트(임시 파일은 이미 지움). 취소하면 null. 고르기 자체가 실패하면 [PhotoPrepareException].
  Future<Uint8List?> pick();

  /// 앱이 켜질 때: 지난번에 남은 임시 파일을 지운다(실패는 조용히).
  Future<void> cleanTemp();
}

/// image_picker 가 임시 폴더 맨 위에 만드는 항목 이름인지.
/// - UUID 로 시작: Android 원본 복사 폴더 `<UUID>/`, 카메라 임시 파일 `<UUID>123.jpg`.
/// - `scaled_`: Android 줄인 사본. `image_picker`: iOS 임시 파일.
bool isImagePickerTempName(String name) {
  final n = name.toLowerCase();
  return _uuidStart.hasMatch(n) ||
      n.startsWith('scaled_') ||
      n.contains('image_picker');
}

final RegExp _uuidStart = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
);

/// image_picker 로 고르는 실제 구현.
class ImagePickerPhotoPicker implements PhotoPicker {
  /// [tempDirs] 는 image_picker 가 쓰는 폴더들(시험용으로 바꿈). 없으면 path_provider 의 임시 폴더와, iOS 면
  /// `Directory.systemTemp`(= `NSTemporaryDirectory()`)도.
  ImagePickerPhotoPicker({
    ImagePicker? picker,
    Future<List<Directory>> Function()? tempDirs,
  }) : _picker = picker ?? ImagePicker(),
       _tempDirs = tempDirs ?? _defaultTempDirs;

  final ImagePicker _picker;
  final Future<List<Directory>> Function() _tempDirs;

  static Future<List<Directory>> _defaultTempDirs() async {
    final out = <Directory>[];
    try {
      out.add(await getTemporaryDirectory());
    } catch (_) {}
    if (Platform.isIOS) out.add(Directory.systemTemp);
    return out;
  }

  @override
  Future<Uint8List?> pick() async {
    // 고르기 전에 이미 있던 image_picker 모양 항목(지난번 정리가 못 지운 것은 cleanTemp 몫).
    final before = await _pickerEntries();
    XFile? x;
    try {
      try {
        x = await _picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: sendPhotoMaxSide.toDouble(),
          maxHeight: sendPhotoMaxSide.toDouble(),
          imageQuality: photoJpegQuality,
          requestFullMetadata: false,
        );
      } catch (_) {
        throw const PhotoPrepareException('pick');
      }
      if (x == null) return null;
      final file = File(x.path);
      try {
        final len = await file.length();
        if (len > maxPickedBytes) throw const PhotoPrepareException('size');
        return await file.readAsBytes();
      } on FileSystemException {
        throw const PhotoPrepareException('pick');
      }
    } finally {
      await _removeAfterPick(x, before);
    }
  }

  // 돌려받은 파일과, 고르는 동안 새로 생긴 image_picker 모양 항목(원본 복사본 폴더 등)을 모두 지운다.
  Future<void> _removeAfterPick(XFile? x, Set<String> before) async {
    if (x != null) await _deleteQuietly(File(x.path));
    for (final e in await _pickerEntryList()) {
      if (before.contains(e.path)) continue;
      await _deleteQuietly(e);
    }
  }

  Future<Set<String>> _pickerEntries() async => {
    for (final e in await _pickerEntryList()) e.path,
  };

  // 임시 폴더들의 맨 위에서 image_picker 모양 이름인 항목.
  Future<List<FileSystemEntity>> _pickerEntryList() async {
    final out = <FileSystemEntity>[];
    final List<Directory> dirs;
    try {
      dirs = await _tempDirs();
    } catch (_) {
      return out;
    }
    final seen = <String>{};
    for (final d in dirs) {
      if (!seen.add(p.normalize(d.absolute.path))) continue;
      try {
        if (!await d.exists()) continue;
        await for (final e in d.list(followLinks: false)) {
          if (isImagePickerTempName(p.basename(e.path))) out.add(e);
        }
      } catch (_) {
        // 그 폴더는 건너뛴다(다음 시작 때 다시).
      }
    }
    return out;
  }

  static Future<void> _deleteQuietly(FileSystemEntity e) async {
    try {
      if (e is Directory) {
        await e.delete(recursive: true);
      } else if (await e.exists()) {
        await e.delete();
      }
    } catch (_) {
      // 다음 시작 때 cleanTemp 가 다시.
    }
  }

  @override
  Future<void> cleanTemp() async {
    for (final e in await _pickerEntryList()) {
      await _deleteQuietly(e);
    }
  }
}
