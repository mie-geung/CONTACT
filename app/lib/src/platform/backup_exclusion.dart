// 백업 제외(PROTOCOL 13장): DB·사진 폴더가 iCloud/컴퓨터 백업에 들어가지 않게 한다.
//
// - iOS: 폴더에 `isExcludedFromBackup` 표시를 단다(ios/Runner/BackupExclusion.swift, 메서드 채널).
// - Android: S0 에서 `allowBackup=false`·`data_extraction_rules` 로 이미 백업을 껐다(여기서 할 일 없음).
// 플러그인처럼 인터페이스 뒤에 두고 테스트는 가짜를 쓴다(CLAUDE.md). 실기기 확인은 S12 점검표.

import 'dart:io';

import 'package:flutter/services.dart';

/// 백업 제외 표시를 다는 일.
abstract interface class BackupExclusion {
  /// [path](폴더)를 백업에서 뺀다. 실패해도 앱 시작을 막지 않도록 false 만 돌려준다.
  Future<bool> exclude(String path);
}

/// 실제 구현: iOS 에서만 메서드 채널을 부른다.
class MethodChannelBackupExclusion implements BackupExclusion {
  MethodChannelBackupExclusion({bool? isIOS})
    : _isIOS = isIOS ?? Platform.isIOS;

  /// 채널 이름(BackupExclusion.swift 와 같아야 함).
  static const MethodChannel channel = MethodChannel(
    'app.mie.connect/backup_exclusion',
  );

  final bool _isIOS;

  @override
  Future<bool> exclude(String path) async {
    if (!_isIOS) return true; // Android 는 백업 자체가 꺼져 있다.
    try {
      await channel.invokeMethod<void>('exclude', {'path': path});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
