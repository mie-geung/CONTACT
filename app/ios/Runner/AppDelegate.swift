import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // DB·사진 폴더 백업 제외 채널(BackupExclusion.swift, S3).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ContactBackupExclusion") {
      BackupExclusion.register(with: registrar.messenger())
    }
    // 캡처 알림·녹화 감지 채널(ScreenGuard.swift, S9a).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ContactScreenGuard") {
      ScreenGuard.shared.register(with: registrar.messenger())
    }
  }
}
