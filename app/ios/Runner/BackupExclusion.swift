// 백업 제외 메서드 채널(PROTOCOL 13장, S3).
//
// Dart 쪽(lib/src/platform/backup_exclusion.dart)이 DB·사진 폴더 경로를 보내면
// 그 폴더에 "백업 제외"(isExcludedFromBackup) 표시를 단다. 그러면 iCloud·컴퓨터 백업에
// 메시지 DB 와 사진이 들어가지 않는다. 경로·내용은 로그에 찍지 않는다.

import Flutter
import Foundation

enum BackupExclusion {
  /// Dart 의 MethodChannelBackupExclusion.channel 과 같은 이름.
  static let channelName = "app.mie.connect/backup_exclusion"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "exclude" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            !path.isEmpty
      else {
        result(FlutterError(code: "bad_args", message: nil, details: nil))
        return
      }
      var url = URL(fileURLWithPath: path, isDirectory: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(nil)
      } catch {
        result(FlutterError(code: "exclude_failed", message: nil, details: nil))
      }
    }
  }
}
