// 사진 고르기 플러그인(S7). 화면은 [PhotoPicker] 인터페이스만 본다(시험은 가짜).
//
// 실제 구현 [ImagePickerPhotoPicker]:
// - `pickImage(gallery, maxWidth/maxHeight 2000, imageQuality 80, requestFullMetadata: false)`. iOS 는 PHPicker,
//   Android 는 사진 선택기라 권한 창이 없다(사진 전체에 접근하지 않음).
// - 돌려받은 임시 파일은 바이트를 읽은 **직후** 지운다. 그 파일만 든 하위 폴더(앱 임시 폴더 바로 아래)면 폴더째.
// - 지우지 못하고 앱이 꺼진 경우를 위해 앱이 켜질 때 [PhotoPicker.cleanTemp] 가 앱 임시 폴더에서 image_picker 가
//   만든 항목(이름에 `image_picker` 가 들었거나 `scaled_` 로 시작)을 지운다(최선 노력 — 실기기 확인 목록).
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

/// image_picker 로 고르는 실제 구현.
class ImagePickerPhotoPicker implements PhotoPicker {
  ImagePickerPhotoPicker({ImagePicker? picker})
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<Uint8List?> pick() async {
    final XFile? x;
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
    } finally {
      await _remove(file);
    }
  }

  // 임시 파일(과 그것만 든 앱 임시 폴더 바로 아래 하위 폴더)을 지운다.
  Future<void> _remove(File file) async {
    try {
      if (await file.exists()) await file.delete();
      final tmp = (await getTemporaryDirectory()).path;
      final parent = file.parent;
      if (p.equals(p.dirname(parent.path), tmp) &&
          await parent.exists() &&
          (await parent.list().isEmpty || _isPickerName(parent.path))) {
        await parent.delete(recursive: true);
      }
    } catch (_) {
      // 다음 시작 때 cleanTemp 가 다시.
    }
  }

  static bool _isPickerName(String path) {
    final n = p.basename(path).toLowerCase();
    return n.contains('image_picker') || n.startsWith('scaled_');
  }

  @override
  Future<void> cleanTemp() async {
    try {
      final dir = await getTemporaryDirectory();
      if (!await dir.exists()) return;
      await for (final e in dir.list(followLinks: false)) {
        if (!_isPickerName(e.path)) continue;
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
