// 알림 — iPhone 쪽(S10b, docs/stages/S10.md, PROTOCOL 3.5). Firebase 없이 Apple APNs 를 직접 쓴다.
// Dart 쪽은 lib/src/platform/push.dart 의 MethodChannelPush.
//
// 서버는 APNs 로 {"aps":{"alert":{"loc-key":"NEW_MESSAGE"},"sound":"default"}} 만 보낸다(보낸 사람·내용 없음).
// iOS 가 Localizable.strings 의 NEW_MESSAGE("New message"/"새 메시지")를 찾아 알림을 띄운다 — 이 앱 코드는 돌지 않는다.
//
// 메서드(이름은 Dart 와 같아야 함):
// - permissionStatus → Bool: 지금 허락돼 있는지(authorized·provisional·ephemeral). 묻지 않는다.
// - requestPermission → "granted" | "denied" | "unavailable": 아직 묻지 않았으면 OS 창([.alert, .sound]).
//   이미 정해져 있으면 창 없이 지금 상태. 허락되면 APNs 등록도 시작한다.
// - token → {"kind":"apns"|"apns_sandbox","token":소문자 16진} 또는 null: 허락된 상태면 **매번**
//   registerForRemoteNotifications() 를 부르고(Apple 권장 — 토큰은 바뀔 수 있음) AppDelegate 가 넘겨주는
//   성공/실패를 기다린다. 10초 넘거나 실패면 null. 동시에 여러 번 불리면 같은 기다림을 함께 쓴다.
// - clearAll: 떠 있는 알림을 모두 지우고 배지를 0으로.
// - deleteToken: APNs 등록을 푼다("모두 지우기", S11a). Apple 은 다시 등록할 때 같은 토큰을 줄 수 있다(한계 —
//   서버에서는 기기 지우기와 함께 토큰도 지워짐).
// - openSettings → Bool: 휴대폰 설정의 이 앱 알림 화면을 연다(S11b, 알림 안내 화면의 "설정 열기").
//   iOS 16+ 는 openNotificationSettingsURLString(앱 알림 설정), 그 아래는 openSettingsURLString(앱 설정). 못 열면 false.
//
// 환경(kind) 판별: 디버그/릴리스가 아니라 **서명 프로필**로 정한다(개발 프로필로 서명한 릴리스 빌드도
// sandbox 토큰을 받기 때문). 앱 묶음의 embedded.mobileprovision 안 평문 plist 의 Entitlements → aps-environment:
// development → apns_sandbox, production 이거나 파일이 없으면(App Store·TestFlight 는 파일이 없음) apns.
// 시뮬레이터는 apns_sandbox. 읽기 실패는 null 토큰(틀린 환경으로 보내면 서버가 BadDeviceToken 으로 지우고 되풀이됨).
//
// 앱이 앞에 있을 때 온 알림은 띄우지 않는다(willPresent → []) — 실시간 연결로 이미 받았다.
// 한계: 앱이 돌지 않으면 떠 있는 알림을 만료 때 지울 방법이 없다(Notification Service Extension 은 받을 때만 돈다).
// 다음에 앱을 열 때 지운다(Dart 가 앞으로 올 때마다 clearAll).
//
// 지키는 것: FlutterResult 는 정확히 한 번, 메인 스레드에서. UI·등록 호출도 메인 스레드. 로그를 찍지 않는다.

import Flutter
import UIKit
import UserNotifications

final class Push: NSObject, UNUserNotificationCenterDelegate {
  static let shared = Push()

  /// Dart 의 MethodChannelPush.channelName 과 같아야 한다.
  static let channelName = "app.mie.contact/push"

  /// 토큰 기다리는 최대 시간(초).
  static let tokenTimeout: TimeInterval = 10

  private var channel: FlutterMethodChannel?

  /// 토큰을 기다리는 쪽들(같은 등록 결과를 함께 받음). 메인 스레드에서만 만진다.
  private var tokenWaiters: [(String?) -> Void] = []
  private var tokenTimeoutWork: DispatchWorkItem?

  /// 권한 창을 띄우는 중인지(한 번에 하나).
  private var askingPermission = false

  private override init() {
    super.init()
  }

  // MARK: - 채널

  /// AppDelegate.didInitializeImplicitFlutterEngine 에서 한 번 부른다.
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Push.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "permissionStatus":
        self.permissionStatus(result)
      case "requestPermission":
        self.requestPermission(result)
      case "token":
        self.token(result)
      case "clearAll":
        self.clearAll(result)
      case "openSettings":
        self.openSettings(result)
      case "deleteToken":
        // 기다리던 토큰 요청은 실패로 끝낸다(등록을 푸는 중이므로).
        self.finishToken(nil)
        UIApplication.shared.unregisterForRemoteNotifications()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private static func isGranted(_ status: UNAuthorizationStatus) -> Bool {
    switch status {
    case .authorized, .provisional, .ephemeral:
      return true
    default:
      return false
    }
  }

  private func permissionStatus(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let granted = Push.isGranted(settings.authorizationStatus)
      DispatchQueue.main.async { result(granted) }
    }
  }

  private func requestPermission(_ result: @escaping FlutterResult) {
    if askingPermission {
      result("unavailable")
      return
    }
    askingPermission = true
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      if settings.authorizationStatus != .notDetermined {
        // 이미 정해짐: iOS 는 창을 다시 띄우지 않는다.
        let granted = Push.isGranted(settings.authorizationStatus)
        DispatchQueue.main.async {
          self.askingPermission = false
          result(granted ? "granted" : "denied")
        }
        return
      }
      center.requestAuthorization(options: [.alert, .sound]) { granted, error in
        DispatchQueue.main.async {
          self.askingPermission = false
          if error != nil {
            result("unavailable")
            return
          }
          if granted {
            UIApplication.shared.registerForRemoteNotifications()
          }
          result(granted ? "granted" : "denied")
        }
      }
    }
  }

  private func token(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let granted = Push.isGranted(settings.authorizationStatus)
      DispatchQueue.main.async {
        guard granted, let kind = Push.apnsKind else {
          result(nil)
          return
        }
        self.waitForToken { hex in
          if let hex = hex {
            result(["kind": kind, "token": hex])
          } else {
            result(nil)
          }
        }
      }
    }
  }

  /// 메인 스레드에서 부른다. 처음 기다리는 쪽이면 등록을 시작하고 시간 초과를 건다.
  private func waitForToken(_ waiter: @escaping (String?) -> Void) {
    tokenWaiters.append(waiter)
    if tokenWaiters.count > 1 { return }
    let work = DispatchWorkItem { [weak self] in
      self?.finishToken(nil)
    }
    tokenTimeoutWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Push.tokenTimeout, execute: work)
    UIApplication.shared.registerForRemoteNotifications()
  }

  /// 기다리는 쪽 모두에게 한 번씩 알리고 비운다(메인 스레드).
  private func finishToken(_ hex: String?) {
    tokenTimeoutWork?.cancel()
    tokenTimeoutWork = nil
    let waiters = tokenWaiters
    tokenWaiters = []
    for waiter in waiters {
      waiter(hex)
    }
  }

  // MARK: - AppDelegate 가 넘겨주는 등록 결과(메인 스레드)

  func didRegister(deviceToken: Data) {
    // 바이트 → 소문자 16진(서버도 소문자로 맞추지만 앱도 소문자로 보내 "바뀌었나" 비교가 흔들리지 않게).
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    finishToken(hex.isEmpty ? nil : hex)
  }

  func didFailToRegister() {
    finishToken(nil)
  }

  // MARK: - 지우기

  private func clearAll(_ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.removeAllDeliveredNotifications()
    // 우리 알림은 배지를 쓰지 않지만 혹시 남은 것을 지운다.
    if #available(iOS 16.0, *) {
      center.setBadgeCount(0, withCompletionHandler: nil)
    } else {
      UIApplication.shared.applicationIconBadgeNumber = 0
    }
    result(nil)
  }

  // MARK: - 설정 열기(S11b)

  private func openSettings(_ result: @escaping FlutterResult) {
    var link = UIApplication.openSettingsURLString
    if #available(iOS 16.0, *) {
      link = UIApplication.openNotificationSettingsURLString
    }
    guard let url = URL(string: link) else {
      result(false)
      return
    }
    // 끝나면 메인 스레드에서 불린다(UIApplication.open 의 completionHandler).
    UIApplication.shared.open(url, options: [:]) { opened in
      result(opened)
    }
  }

  // MARK: - 환경(sandbox/운영) 판별

  /// 이 앱이 받는 APNs 토큰의 종류. 읽지 못하면 nil(토큰을 보내지 않음). 한 번만 계산한다.
  static let apnsKind: String? = readApnsKind()

  private static func readApnsKind() -> String? {
    #if targetEnvironment(simulator)
      return "apns_sandbox"
    #else
      guard
        let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
      else {
        // App Store·TestFlight 로 받은 앱에는 이 파일이 없다 → 운영 환경.
        return "apns"
      }
      guard let data = try? Data(contentsOf: url) else { return nil }
      // 파일은 CMS 서명으로 감싼 평문 plist 다. <?xml 부터 </plist> 까지 잘라 읽는다.
      guard
        let start = data.range(of: Data("<?xml".utf8)),
        let end = data.range(
          of: Data("</plist>".utf8), options: [], in: start.lowerBound..<data.endIndex)
      else { return nil }
      let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
      guard
        let plist = try? PropertyListSerialization.propertyList(
          from: plistData, options: [], format: nil) as? [String: Any],
        let entitlements = plist["Entitlements"] as? [String: Any]
      else { return nil }
      switch entitlements["aps-environment"] as? String {
      case "development":
        return "apns_sandbox"
      case "production":
        return "apns"
      default:
        return nil
      }
    #endif
  }

  // MARK: - UNUserNotificationCenterDelegate

  /// 앱이 앞에 있을 때 온 알림: 띄우지 않는다(실시간 연결로 이미 받음).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([])
  }

  /// 알림을 눌렀을 때: iOS 가 앱을 연다. 따로 할 일은 없다(앱이 앞으로 오면 Dart 가 가져오기·지우기).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }
}
