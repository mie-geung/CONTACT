// 앱 화면을 담는 Flutter 화면 관리자(S9a).
//
// Main.storyboard 가 기본 FlutterViewController 대신 이 하위 클래스를 만든다.
// 하는 일은 캡처 막기(ScreenGuard.swift)에 두 순간을 알려 주는 것뿐이다:
//  - 화면이 창에 처음 보일 때(viewDidAppear): 창에 붙어 감시를 시작하고 보안 칸을 놓는다.
//  - 화면 크기·배치가 바뀔 때(viewDidLayoutSubviews): 보안 칸과 앱 화면 위치를 다시 맞춘다
//    (iPad 화면 나누기·크기 바뀜 대비).
// 두 메서드 모두 Flutter 의 원래 동작(super)을 먼저 부른다.

import Flutter
import UIKit

class ContactFlutterViewController: FlutterViewController {
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if let window = view.window {
      ScreenGuard.shared.attach(window: window)
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    ScreenGuard.shared.realign()
  }
}
