import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 알림(Push.swift, S10b): super 보다 먼저 알림 대리자를 정한다(앱을 알림으로 켰을 때도 놓치지 않게).
    // Flutter 기본 대리자(플러그인에 넘겨줌)를 덮지만, 이 앱은 Flutter 알림 플러그인을 쓰지 않으므로 괜찮다.
    UNUserNotificationCenter.current().delegate = Push.shared
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // APNs 등록 결과(Push.token 이 기다림). super 도 불러 Flutter 의 플러그인 전달을 그대로 둔다.
  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    Push.shared.didRegister(deviceToken: deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    Push.shared.didFailToRegister()
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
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
    // 알림 채널(Push.swift, S10b).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ContactPush") {
      Push.shared.register(with: registrar.messenger())
    }
  }
}
