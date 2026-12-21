// 캡처 막기 — iPhone 쪽(PLAN 2.7, docs/stages/S9.md S9a).
//
// 하는 일 네 가지:
//  1. 캡처 알림: 사용자가 화면을 캡처하면(이미 찍힌 뒤 iOS 가 알려 줌) Dart 에 {"type":"screenshot"}.
//  2. 녹화·미러링·AirPlay 감지: 켜지고 꺼질 때 Dart 에 {"type":"captured","on":true|false}.
//     Dart 의 CaptureCover 가 그동안 앱 전체를 흰 화면으로 가린다. Dart 가 "isCaptured" 로 물어볼 수도 있다.
//  3. 앱 전환 덮개: 앱이 비활성이 되면(앱 전환 화면·알림 센터 등) 창 맨 위에 흰 화면을 덮는다.
//     앱 전환 화면의 미리보기 사진에 대화가 찍히지 않게 하기 위함이다. 글자·로고는 없다.
//  4. 보안 칸 방식 가림(아래 "주의" 참고): 캡처·녹화 결과에서 앱 화면이 빠지게 한다.
//
// ┌─ 주의: 보안 칸 방식은 Apple 이 지원하지 않는 비공식 방법이다 ───────────────────────────┐
// │ 비밀번호 칸(isSecureTextEntry = true 인 UITextField)이 글자를 그리는 내부 레이어는 iOS 가     │
// │ 캡처·녹화·미러링에서 빼고 그린다. 앱 화면(FlutterView)의 레이어를 그 안으로 옮기면 화면     │
// │ 전체가 캡처에서 빠진다. 이것은 문서에 없는 부수 효과라 어느 iOS 판에서든 조용히 깨질 수     │
// │ 있고, App Store 심사(2.5.1)에서 거절될 수도 있다.                                          │
// │ 그래서: (가) Info.plist 의 ContactSecureLayer 가 true 일 때만 하고(코드 수정 없이 끄는      │
// │ 빌드 스위치), (나) 내부 레이어를 클래스 이름으로만 찾으며 못 찾으면 짐작하지 않고,          │
// │ (다) 옮긴 뒤 스스로 확인해 이상하면 원래대로 되돌린다. 실패하면 아무것도 바꾸지 않는다.     │
// │ 실패해도 캡처 알림·녹화 가림·앱 전환 덮개는 그대로 동작한다.                               │
// └────────────────────────────────────────────────────────────────────────────────────────┘
//
// 꼭 지킬 것(바꾸는 사람에게):
//  - window.layer 는 옮기지 않는다(창 레이어를 자기 하위 칸에 넣으면 순환 계층이 되어 iOS 26 에서
//    죽는 보고가 있다). FlutterView 의 레이어만 옮긴다.
//  - 뷰 계층(UIView)은 그대로 둔다. 그래서 터치·VoiceOver·키보드는 원래대로 동작한다.
//  - SceneDelegate 에 생명주기 메서드를 넣지 않는다(FlutterSceneDelegate 의 숨은 구현을 가림).
//    대신 NotificationCenter 의 장면 알림을 쓴다.
//  - 로그를 찍지 않는다(성공·실패 모두). 모든 일은 메인 스레드에서 한다.

import Flutter
import UIKit

final class ScreenGuard: NSObject, FlutterStreamHandler {
  static let shared = ScreenGuard()

  /// Dart 의 MethodChannelScreenGuard 와 같은 이름이어야 한다.
  static let methodChannelName = "app.mie.contact/screen_guard"
  static let eventChannelName = "app.mie.contact/screen_guard/events"

  /// 보안 칸 방식 빌드 스위치(Info.plist). 사용자 설정이 아니다.
  static let secureLayerInfoKey = "ContactSecureLayer"

  /// 보안 칸 안쪽 캔버스 뷰의 클래스 이름(iOS 15 이상 / iOS 13–14). 이 이름으로만 찾는다.
  private static let canvasClassNames: Set<String> = [
    "_UITextLayoutCanvasView",
    "_UITextFieldCanvasView",
  ]

  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  /// Dart 가 듣고 있을 때만 있다. 없으면 캡처 알림은 버린다.
  private var eventSink: FlutterEventSink?

  private weak var window: UIWindow?
  private weak var observedScene: UIWindowScene?
  /// 마지막으로 본 녹화 상태(바뀔 때만 Dart 에 알리기 위함).
  private var lastCaptured = false
  /// iOS 17 이상에서 녹화 상태 바뀜을 받는 등록(UITraitChangeRegistration).
  private var traitRegistration: Any?
  /// 앱 전환 덮개(흰 화면). 필요할 때 만든다.
  private var switcherCover: UIView?

  // 보안 칸 방식 상태. 셋 다 있을 때만 "켜짐".
  private var secureField: SecureHostField?
  private weak var secureCanvas: UIView?
  private weak var securedView: UIView?
  /// 이 창에서 보안 칸을 이미 시도했는지(실패했으면 다시 시도하지 않는다).
  private var secureAttempted = false

  private override init() {
    super.init()
  }

  // MARK: - 채널

  /// AppDelegate.didInitializeImplicitFlutterEngine 에서 한 번 부른다.
  func register(with messenger: FlutterBinaryMessenger) {
    let methods = FlutterMethodChannel(name: Self.methodChannelName, binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard call.method == "isCaptured" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.currentCaptured() ?? false)
    }
    let events = FlutterEventChannel(name: Self.eventChannelName, binaryMessenger: messenger)
    events.setStreamHandler(self)
    methodChannel = methods
    eventChannel = events
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func send(_ event: [String: Any]) {
    eventSink?(event)
  }

  // MARK: - 창에 붙기

  /// ContactFlutterViewController.viewDidAppear 에서 부른다(여러 번 불려도 된다).
  /// 이때는 창과 장면(windowScene)이 있다.
  /// @MainActor: iOS 17 의 trait 등록 API 는 메인 스레드 전용으로 표시돼 있어 컴파일러가 확인한다
  /// (부르는 쪽 ContactFlutterViewController 는 원래 메인 스레드).
  @MainActor
  func attach(window: UIWindow) {
    guard let scene = window.windowScene else { return }
    if self.window !== window || observedScene !== scene {
      // 처음이거나 창이 바뀜(장면이 다시 연결된 경우): 옛 창의 것을 모두 걷고 새로 시작한다.
      stopObserving()
      removeSecureLayer()
      switcherCover?.removeFromSuperview()
      secureAttempted = false
      self.window = window
      observedScene = scene
      startObserving(window: window, scene: scene)
    }
    if !secureAttempted {
      secureAttempted = true
      installSecureLayer(in: window)
    }
    realign()
  }

  @MainActor
  private func startObserving(window: UIWindow, scene: UIWindowScene) {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(sceneWillDeactivate),
      name: UIScene.willDeactivateNotification, object: scene)
    center.addObserver(
      self, selector: #selector(sceneDidEnterBackground),
      name: UIScene.didEnterBackgroundNotification, object: scene)
    center.addObserver(
      self, selector: #selector(sceneDidActivate),
      name: UIScene.didActivateNotification, object: scene)
    center.addObserver(
      self, selector: #selector(screenshotTaken),
      name: UIApplication.userDidTakeScreenshotNotification, object: nil)
    if #available(iOS 17.0, *) {
      traitRegistration = window.registerForTraitChanges(
        [UITraitSceneCaptureState.self], target: self, action: #selector(captureMaybeChanged))
    } else {
      center.addObserver(
        self, selector: #selector(captureMaybeChanged),
        name: UIScreen.capturedDidChangeNotification, object: scene.screen)
    }
    lastCaptured = currentCaptured()
  }

  @MainActor
  private func stopObserving() {
    NotificationCenter.default.removeObserver(self)
    if #available(iOS 17.0, *), let registration = traitRegistration as? UITraitChangeRegistration,
      let window = window
    {
      window.unregisterForTraitChanges(registration)
    }
    traitRegistration = nil
  }

  // MARK: - 캡처·녹화 감지

  /// 지금 녹화·미러링·AirPlay 중인지 그때그때 읽는다.
  private func currentCaptured() -> Bool {
    guard let window = window else { return false }
    if #available(iOS 17.0, *) {
      return window.traitCollection.sceneCaptureState == .active
    }
    // iOS 15–16. (UIScreen.isCaptured 는 iOS 18 에서 사용 중단 표시라 17 이상에서는 쓰지 않는다.)
    return window.windowScene?.screen.isCaptured ?? false
  }

  @objc private func captureMaybeChanged() {
    let now = currentCaptured()
    guard now != lastCaptured else { return }
    lastCaptured = now
    send(["type": "captured", "on": now])
  }

  @objc private func screenshotTaken() {
    send(["type": "screenshot"])
  }

  // MARK: - 앱 전환 덮개

  @objc private func sceneWillDeactivate() {
    showSwitcherCover()
  }

  @objc private func sceneDidEnterBackground() {
    // 앱 전환 화면의 미리보기는 배경으로 갈 때 찍힌다. 덮개가 맨 위에 있는지 다시 확인.
    showSwitcherCover()
  }

  @objc private func sceneDidActivate() {
    switcherCover?.removeFromSuperview()
    realign()
    // 비활성 동안 놓친 녹화 상태 바뀜이 있으면 지금 알린다.
    captureMaybeChanged()
  }

  private func showSwitcherCover() {
    guard let window = window else { return }
    let cover: UIView
    if let existing = switcherCover {
      cover = existing
    } else {
      cover = UIView()
      cover.backgroundColor = .white
      cover.isAccessibilityElement = false
      cover.accessibilityElementsHidden = true
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      switcherCover = cover
    }
    cover.frame = window.bounds
    if cover.superview === window {
      window.bringSubviewToFront(cover)
    } else {
      cover.removeFromSuperview()
      window.addSubview(cover)
    }
  }

  // MARK: - 보안 칸 방식 (비공식 — 맨 위 주석 참고)

  private static var secureLayerEnabled: Bool {
    (Bundle.main.object(forInfoDictionaryKey: secureLayerInfoKey) as? Bool) == true
  }

  /// 보안 칸 안의 캔버스 뷰를 클래스 이름으로만 찾는다(깊이 3까지). 못 찾으면 nil.
  /// 짐작(첫 번째·마지막 하위 레이어 등)은 하지 않는다: 틀리면 화면 전체가 안 보일 수 있다.
  private static func findCanvas(in root: UIView, depth: Int = 0) -> UIView? {
    guard depth < 3 else { return nil }
    for sub in root.subviews {
      if canvasClassNames.contains(NSStringFromClass(type(of: sub))) {
        return sub
      }
      if let found = findCanvas(in: sub, depth: depth + 1) {
        return found
      }
    }
    return nil
  }

  private func installSecureLayer(in window: UIWindow) {
    guard Self.secureLayerEnabled else { return }
    guard let controller = window.rootViewController as? FlutterViewController,
      let flutterView = controller.viewIfLoaded,
      flutterView.superview === window
    else { return }

    // 3–4. 보안 칸을 창 크기로 만들어 FlutterView 바로 아래에 넣는다.
    let field = SecureHostField(frame: window.bounds)
    field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.insertSubview(field, belowSubview: flutterView)
    field.setNeedsLayout()
    field.layoutIfNeeded()

    // 5. 내부 캔버스를 이름으로 찾는다. 없으면 칸을 지우고 끝(아무것도 바꾸지 않음).
    guard let canvas = Self.findCanvas(in: field) else {
      field.removeFromSuperview()
      return
    }

    // 6. FlutterView 의 레이어만 캔버스 안으로 옮기고 위치를 맞춘다.
    canvas.layer.addSublayer(flutterView.layer)
    secureField = field
    secureCanvas = canvas
    securedView = flutterView
    realign()

    // 7. 스스로 확인: 레이어가 캔버스 안에 있고 캔버스가 창 크기와 같은지(±1pt).
    //    아니면 원래대로 되돌린다.
    let bounds = window.bounds
    let ok =
      secureField != nil
      && flutterView.layer.superlayer === canvas.layer
      && abs(canvas.layer.bounds.width - bounds.width) <= 1
      && abs(canvas.layer.bounds.height - bounds.height) <= 1
    if !ok {
      removeSecureLayer()
    }
  }

  /// 보안 칸을 걷고 FlutterView 레이어를 창 레이어로 되돌린다.
  private func removeSecureLayer() {
    let field = secureField
    let flutterView = securedView
    secureField = nil
    secureCanvas = nil
    securedView = nil
    guard let field = field else { return }
    if let flutterView = flutterView, let host = flutterView.superview,
      flutterView.layer.superlayer !== host.layer
    {
      if field.superview === host {
        // 뷰 순서(칸 아래, FlutterView 위)와 같은 자리로.
        host.layer.insertSublayer(flutterView.layer, above: field.layer)
      } else {
        // 앱 화면(루트 뷰)은 창의 맨 아래.
        host.layer.insertSublayer(flutterView.layer, at: 0)
      }
    }
    field.removeFromSuperview()
  }

  /// 크기가 바뀌거나 UIKit 이 뷰를 다시 붙였을 때 보안 칸과 레이어 위치를 다시 맞춘다.
  /// ContactFlutterViewController.viewDidLayoutSubviews 와 앱이 다시 활성이 될 때 부른다.
  func realign() {
    guard let window = window, let field = secureField, let canvas = secureCanvas,
      let flutterView = securedView
    else { return }
    // 칸이 창에서 빠졌거나 캔버스가 칸 밖으로 갔으면(예상 못 한 상태) 원래대로 되돌린다.
    guard field.superview === window, canvas.isDescendant(of: field) else {
      removeSecureLayer()
      return
    }
    if field.frame != window.bounds {
      field.frame = window.bounds
    }
    field.layoutIfNeeded()
    // 앱 화면이 잠시 창에서 빠져 있으면(전체 화면 시스템 화면이 위에 뜬 경우) 건드리지 않는다.
    // 다시 붙으면 viewDidLayoutSubviews·viewDidAppear 에서 다시 맞춘다.
    guard flutterView.superview === window else { return }
    if flutterView.layer.superlayer !== canvas.layer {
      canvas.layer.addSublayer(flutterView.layer)
    }
    let target = canvas.layer.convert(window.bounds, from: window.layer)
    if flutterView.layer.frame != target {
      flutterView.layer.frame = target
    }
  }
}

/// 보안 입력 칸(비밀번호 칸). 글자 입력·터치·초점·VoiceOver 를 모두 받지 않는다.
/// 글자·자리표시자 영역을 칸 전체로 돌려줘 내부 캔버스가 칸과 같은 크기·원점 0 이 되게 한다.
private final class SecureHostField: UITextField {
  override init(frame: CGRect) {
    super.init(frame: frame)
    isSecureTextEntry = true
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    borderStyle = .none
    backgroundColor = .clear
    // 비밀번호 자동 채움(AutoFill)이 이 칸을 "비밀번호 칸"으로 여기지 않게 내용 종류를 비운다.
    textContentType = UITextContentType(rawValue: "")
  }

  required init?(coder: NSCoder) {
    return nil
  }

  override var canBecomeFirstResponder: Bool { false }

  override func textRect(forBounds bounds: CGRect) -> CGRect { bounds }

  override func editingRect(forBounds bounds: CGRect) -> CGRect { bounds }

  override func placeholderRect(forBounds bounds: CGRect) -> CGRect { bounds }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
