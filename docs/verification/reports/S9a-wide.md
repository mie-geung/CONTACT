# S9a 넓은 검정 보고 (PR #7, 브랜치 `s9a-screen-guard`)

- 대상: `git diff origin/main...origin/s9a-screen-guard` (커밋 cbdebb5), 명세 `docs/stages/S9.md` S9a, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 코드를 고치지 않았다. iOS Swift 두 파일(`ScreenGuard.swift` 373줄, `ContactFlutterViewController.swift`)은 한 줄씩 읽었고, Android `MainActivity.kt`·`AndroidManifest.xml`, Dart `screen_guard.dart`·`capture_cover.dart`·`app.dart`·`main.dart`, 테스트 4개 파일, `device_checklist.md` 를 읽었다.
- **로컬 재실행**(CI가 결제 문제로 일부 작업을 시작하지 못해 CI 검사를 모두 로컬에서 다시 돌림):
  - app: `flutter gen-l10n` 뒤 생성 파일 변경 없음, `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` **285개 통과·4개 건너뜀**(e2e).
  - server(이번 PR은 건드리지 않음): `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 통과.
  - e2e: 서버를 직접 빌드해 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **4개 통과**.
  - web: `web/test/` 없음(해당 없음).
- **CI(cbdebb5)**: changes·app·e2e·**ios-build 성공**, server 건너뜀(경로 무관). **android-build 는 "recent account payments have failed…"로 시작조차 못 함 → Android 빌드 미확인**(코드 실패 아님). 그래서 ci-ok 실패. `docs/USER_TODO.md` "CI 복구 후 확인"에 "PR #7 Android 빌드 미확인"을 적었다.
- 명세 테스트 이름 대조: S9a 테스트 9개(`screen_guard_channel_events_parsed`, `screen_guard_bad_events_ignored`, `screen_guard_missing_plugin_is_quiet`, `captured_shows_cover`, `cover_keeps_child_state`, `cover_hides_semantics`, `cover_rechecks_on_resume`, `cover_text_en_ko`, `camera_notice_en_ko`) 모두 있음. 네이티브 규칙 문자열 검사(`screen_guard_native_test.dart`) 7개 있음.

## 확인한 부분과 관점 수

이번 PR이 건드린 부분과 영향받는 부분 4개 × 120 = **480개 관점**.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A26 앱 캡처 막기(Android·iOS) | 이번 PR의 본체 | 68 | 52 |
| A20 앱 처음 켜기 화면 | 앱 전체가 `CaptureCover` 로 감싸짐(처음 화면도 가림 대상), 시작 때 `isCaptured` 물음 | 14 | 106 |
| A29 앱 언어·디자인 값 | arb 두 문구, 가림 화면 디자인(v2) | 22 | 98 |
| A30 CI·빌드·의존성·문서 | pbxproj·storyboard·Info.plist·Android 빌드, device_checklist·USER_TODO | 26 | 94 |
| **합계** | | **130** | **350** |

해당 없음의 대부분은 서버·암호·봉투(Q001~Q048 대부분)와 사진·딥 링크 등 이번 변경에 없는 것이다. A24(사진 보기)는 아직 없는 화면이라 보지 않았다(FLAG_SECURE 는 창 전체라 나중에 생겨도 덮인다 — 아래 6번 참고).

## 요청받은 항목별 확인 결과(요약)

| 항목 | 결과 |
|---|---|
| 메인 스레드 | 모든 진입점이 메인: `viewDidAppear`·`viewDidLayoutSubviews`, 장면·캡처 알림(메인에서 게시), 채널 처리기(iOS 기본 플랫폼 스레드 = 메인). `attach`·`startObserving`·`stopObserving` 은 `@MainActor`. `realign`·`currentCaptured` 는 표시가 없지만 메인에서만 불림 — 문제 없음. |
| 메모리 누수·순환 참조 | 싱글턴이라 누수 영향 없음. 메서드 처리기는 `[weak self]`. 창·장면·캔버스·FlutterView 는 weak, 칸만 strong. trait 등록은 대상(target)을 붙잡지 않음. **단, 캔버스를 weak 로 잡은 것이 아래 1번(화면 안 보임) 원인.** |
| 관찰자 해제 | 창이 바뀌면 `removeObserver(self)` + `unregisterForTraitChanges` 를 옛 창으로 먼저 함(순서 맞음). 장면이 하나뿐(`UIApplicationSupportsMultipleScenes=false`)이라 여러 장면 사이 빼앗기 문제 없음. |
| 레이어 이동 실패·되돌리기 | 이름으로만 찾기, 못 찾으면 칸 제거, 자기 확인 뒤 되돌리기 — 명세대로. **빈틈 2개: 1번(캔버스가 사라지면 되돌리지 못함), 3번(자기 확인이 "보이는지"는 안 봄).** `window.layer` 는 옮기지 않음(확인). |
| 회전·크기·여러 장면 | 칸은 autoresizing + `realign` 에서 창 bounds 로, FlutterView 레이어는 `convert` 로 맞춤. iPhone 세로 고정, iPad 는 `viewDidLayoutSubviews` 마다 맞춤. 여러 장면 꺼짐. |
| iOS 15/16/17+/26 분기 | 17+: `sceneCaptureState` + `registerForTraitChanges`(선택자 인자 없음 — 허용된 모양). 15–16: `screen.isCaptured` + `capturedDidChangeNotification`(object = 그 화면). 18의 사용 중단 API는 17+에서 안 씀. 26: `window.layer` 미이동으로 보고된 충돌 피함. SceneDelegate 무수정(확인). |
| 녹화 감지 경쟁 | **2번: 앱 시작 때 Dart 의 첫 `isCaptured` 가 `attach` 보다 먼저 오면 false, 그 뒤 `attach` 는 상태를 조용히 기록만 해서 녹화 중 시작 시 가림이 안 켜질 수 있음.** 비활성 동안의 바뀜은 `sceneDidActivate` 에서 보냄(좋음). Dart 쪽 늦은 답은 순번(`_generation`)으로 버림(테스트 있음). |
| 앱 전환 덮개 타이밍 | `willDeactivate` 에서 바로 창 맨 위에 흰 뷰 → 스냅숏(배경 진입 뒤)보다 앞선 커밋에 들어감. `didEnterBackground` 에서 다시 맨 위로. 덮개는 보안 칸 밖이라 스냅숏에 흰색으로 찍힘(의도대로). 권한 창·Face ID 때도 흰 화면이 되는 점은 7번. |
| 접근성 | 칸·덮개 모두 `isAccessibilityElement=false`·`accessibilityElementsHidden=true`. FlutterView 는 뷰 계층이 그대로라 VoiceOver 좌표가 같음(캔버스 원점 0). Dart 가림은 `ExcludeSemantics` + `Offstage`(테스트 있음). |
| 로그 없음 | Swift·Kotlin·Dart 새 코드에 `print`/`NSLog`/`debugPrint`/`Log.` 없음(검색 확인). |
| 비공식 API·심사 자동 검사 | 비공개 **선택자 호출·비공개 심볼 링크는 없음**(공개 `NSStringFromClass` 와 공개 API만). 바이너리에 `_UITextLayoutCanvasView`·`_UITextFieldCanvasView` 문자열 상수가 남는다 — 5번(낮음). |
| Android FLAG_SECURE | `super.onCreate` 전에 `setFlags`(Activity.attach 뒤라 window 있음 — 맞음). 매니페스트의 Activity 는 `MainActivity` 하나뿐. Flutter 대화상자·바텀시트·사진 보기는 모두 같은 창에 Flutter 가 그리므로 덮임. 카메라 미리보기(텍스처)도 같은 창. `clearFlags`·끄는 채널 없음(검색 확인). minSdk 24 에서도 SurfaceView 는 창의 secure 를 따른다. 앞으로 다른 Activity 가 생기는 경우는 6번. **빌드는 미확인**(결제). |
| Dart CaptureCover 상태 유지 | `Stack` 첫 자식 모양이 늘 같아(Offstage→ExcludeSemantics→TickerMode→앱) 상태 유지 — 테스트 `cover_keeps_child_state` 확인. 대화상자·스낵바·Overlay 모두 Navigator 안이라 함께 가려짐. |
| 늦은 답 처리 | 이벤트가 오면 순번을 올려 그 전 물음의 답을 버림, `mounted` 확인, 예외는 무시 — 테스트 `cover_newer_event_wins_over_slow_query` 확인. |

## 문제 목록

심각도: 높음 1 · 중간 1 · 낮음 6

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A26-Q068, A26-Q085, A26-Q093, A26-Q074 | 높음 | app/ios/Runner/ScreenGuard.swift:65, 296-305, 319-322 | **캔버스가 사라지면 앱 화면이 영영 안 보이고 되돌리지도 않는다.** `secureCanvas` 가 `weak` 이다. UITextField 가 내부 캔버스를 다시 만들거나 떼어 내면(글자 칸 내부 구조는 비공개라 trait 바뀜·크기 바뀜·OS 판에 따라 언제든 가능) 옛 캔버스가 해제되며 그 레이어 안의 FlutterView 레이어가 렌더 트리에서 빠진다. 이때 `realign()` 은 `guard … let canvas = secureCanvas … else { return }` 에서 **아무것도 하지 않고 돌아가고**, `removeSecureLayer()` 도 불리지 않는다(되돌리기는 캔버스가 "살아 있는데 칸 밖으로 간" 경우만 처리). 결과: 사용자 화면 전체가 흰/검은 빈 화면, 앱을 죽일 때까지 안 풀림. 명세 "실패하면 아무것도 바꾸지 않음/화면이 안 보이는 위험" 의 핵심 안전장치 빈틈. 같은 계열: `removeSecureLayer` 는 `flutterView.superview` 가 nil 이면 레이어를 되돌리지 않고 칸만 지운다(303-313). | (가) `secureCanvas` 를 strong 으로 잡거나, (나) `realign` 에서 `secureField != nil` 인데 캔버스가 nil·칸 밖·`flutterView.layer.superlayer` 가 nil/캔버스가 아닌 모든 경우에 **먼저 `flutterView.layer` 를 창 레이어로 되돌리고**(`removeSecureLayer`) 끝낸다 — 짐작해 다시 찾지 않는다. `removeSecureLayer` 는 `securedView` 와 함께 원래 `window` 도 기억해 두고, `superview` 가 nil 이면 레이어를 `removeFromSuperlayer()` 만 해서 다음 `addSubview` 가 제자리에 붙이게 한다. 실기기 점검표에 "보안 칸 켠 채 다크 모드·글자 크기 바꾸기·iPad 창 크기 바꾸기 뒤 화면이 보이는지" 추가. |  고침 dd948f4: `secureCanvas` strong, `realign` 이 창·캔버스·앱 화면이 없거나 레이어가 캔버스·창 밖이면 `removeSecureLayer`, 앱 화면이 창에서 빠져 있으면 `removeFromSuperlayer()`. 점검표에 다크 모드·글자 크기·창 크기 항목. 테스트 `ios_secure_layer_reverts_when_canvas_lost` |
| 2 | A26-Q072, A26-Q075, A20-Q075, A26-Q067 | 중간 | app/ios/Runner/ScreenGuard.swift:84, 92-97, 157, 174-175; app/lib/src/ui/widgets/capture_cover.dart:244 | **녹화 중에 앱을 켜면 가림이 안 켜질 수 있다(우리 코드의 경쟁, iOS 18 버그와 별개).** Dart 의 첫 `isCaptured` 는 `CaptureCover.initState` 에서 곧바로 가는데, 이것이 `viewDidAppear → attach` 보다 먼저 메인 스레드에 도착하면 `window == nil` 이라 false 를 돌려준다. 그 뒤 `attach → startObserving` 은 `lastCaptured = currentCaptured()`(=true)를 **조용히 기록만** 하므로 이후 "바뀜"이 없어 이벤트가 오지 않는다. 시작 때의 resumed 다시 묻기도 순서에 따라 `attach` 전에 올 수 있다. 결과: 보안 칸이 통하지 않는 OS 에서 녹화 영상에 앱 화면이 그대로(2차 방어 실패), 앱을 배경에 갔다 오기 전까지. | `startObserving` 끝(또는 `attach` 끝)에서 `send(["type":"captured","on": lastCaptured])` 를 **항상** 한 번 보내고, `onListen` 에서도 창이 있으면 지금 값을 한 번 보낸다(Dart 는 같은 값이면 아무것도 안 함 — 중복 무해). 또는 `currentCaptured` 가 창이 없을 때 `UIApplication.shared.connectedScenes` 의 첫 `UIWindowScene` 으로 읽게 한다. PR 본문 검토 목록·device_checklist 의 "녹화 켠 채 시작" 항목에 이 경우를 적는다. |  고침 dd948f4: `startObserving` 끝과 `onListen`(메인 다음 차례)에서 `sendCurrentCaptured()` 로 지금 값을 늘 한 번 보냄. 점검표 '녹화 켠 채 시작' 보강. 테스트 `ios_sends_current_capture_state_on_attach_and_listen` |
| 3 | A26-Q093, A26-Q113 | 낮음 | app/ios/Runner/ScreenGuard.swift:284-292 | 자기 확인이 "레이어가 캔버스 안 + 캔버스 크기 = 창 크기"만 본다. 캔버스·칸이 숨김(`isHidden`, `alpha`/`opacity` 0, `layer.isHidden`)이거나 창 기준 위치가 어긋나 `masksToBounds` 로 잘리는 경우는 통과해 버려 화면이 안 보일 수 있다(OS 판이 바뀌어 빈 칸의 캔버스를 숨기는 식). | 확인에 `!canvas.isHidden && canvas.alpha > 0.01 && !canvas.layer.isHidden && canvas.layer.opacity > 0.01 && !field.isHidden && field.alpha > 0.01` 과 `canvas.convert(canvas.bounds, to: window)` 가 `window.bounds` 와 ±1pt 같은지를 더한다. `realign` 에서도 같은 확인이 실패하면 되돌린다. |  고침 dd948f4: `secureLayerLooksHealthy`(숨김·alpha·opacity·창 기준 위치/크기 ±1pt)를 붙인 직후와 `realign` 끝에서 확인, 실패 시 되돌림 |
| 4 | A26-Q075 | 낮음 | app/ios/Runner/ScreenGuard.swift:303-313 | (1번과 같은 곳) `removeSecureLayer` 의 되돌리기 위치가 "칸 바로 위" 또는 "맨 아래"뿐이다. 앱 전환 덮개가 떠 있는 동안 되돌리면 순서는 맞지만, 칸이 이미 창에서 빠진 경우 `insertSublayer(at: 0)` 이 창 배경 뷰 등 다른 뷰 아래로 들어갈 수 있다. | 되돌릴 때 `host.subviews` 에서 FlutterView 의 뷰 순서 바로 아래 형제의 레이어 위(없으면 0)에 넣는다. |  고침 dd948f4: FlutterView 바로 아래 형제 뷰(보안 칸 제외, 레이어가 창에 있는 것)의 레이어 위, 없으면 0 |
| 5 | A26-Q105, A26-Q118 | 낮음 | app/ios/Runner/ScreenGuard.swift:44-47 | 비공개 클래스 이름 문자열 `_UITextLayoutCanvasView`·`_UITextFieldCanvasView` 가 바이너리 문자열 영역에 그대로 남는다. 비공개 선택자 호출·비공개 심볼 링크는 없어 자동 검사에 걸릴 가능성은 낮지만(같은 방식의 공개 라이브러리가 배포됨) 0은 아니다. 이름을 숨기는(쪼개기·암호화) 방법은 "숨긴 기능"(2.3.1) 위험을 키우므로 권하지 않는다. | 코드는 그대로 두고 `docs/USER_TODO.md` 4(Apple)의 `ContactSecureLayer` 항목에 "자동 검사 거절(비공개 API 문자열) 때도 false 로 다시 제출" 을 한 줄 더한다. |  고침 dd948f4: 코드 그대로, `USER_TODO` 4 `ContactSecureLayer` 항목에 자동 검사 거절 때도 false 로 다시 제출 한 줄 |
| 6 | A26-Q106, A26-Q113 | 낮음 | app/android/app/src/main/kotlin/app/mie/contact/MainActivity.kt:16-24; app/test/platform/screen_guard_native_test.dart:18 | 지금은 Activity 가 `MainActivity` 하나라 앱 전체가 덮인다. 그러나 앞으로 플러그인이 자기 Activity(사진 자르기 등)를 매니페스트에 더하거나 S11 에서 Activity 를 바꾸면 FLAG_SECURE 가 빠질 수 있는데, 이를 잡는 테스트가 없다. | `screen_guard_native_test` 에 "AndroidManifest.xml 의 `<activity` 는 `.MainActivity` 하나뿐"(다른 것이 생기면 실패하며 FLAG_SECURE 를 걸라고 안내)과 "MainActivity 가 상속하는 클래스가 바뀌어도 onCreate 의 setFlags 가 있다"를 더한다. |  고침 dd948f4: 테스트 `android_only_main_activity`(매니페스트 Activity 는 `.MainActivity` 하나, 상속 클래스·onCreate·setFlags 확인) |
| 7 | A26-Q092, A26-Q094, A29-Q095 | 낮음 | app/ios/Runner/ScreenGuard.swift:196-203 | 앱 전환 덮개가 `willDeactivate` 마다 켜지므로 **시스템 권한 창**(S5 카메라, S10 알림)·Face ID(S11)·전화 수신 배너 때도 뒤 화면이 흰색이 된다. 명세는 알림·제어 센터만 받아들였다. 권한 창 뒤에서 앱 화면(무엇을 하려던 중인지)이 안 보여 사용자가 헷갈릴 수 있다. | 동작은 그대로 두되(앱 전환 사진 보호가 우선) `docs/device_checklist.md` 에 "카메라·알림 권한 창이 뜰 때 뒤가 흰 화면" 항목, `USER_TODO` 1의 (제안) 확인 목록에 한 줄 추가. |  고침 dd948f4: 동작 유지, `device_checklist` 권한 창·Face ID·전화 배너 항목, `USER_TODO` 1 (제안) 목록에 한 줄 |
| 8 | A26-Q050, A26-Q075 | 낮음 | app/lib/src/ui/widgets/capture_cover.dart:306-313 | 녹화 가림이 켜져도 글자 칸의 초점(키보드)은 그대로다. iOS 키보드는 별도 시스템 창이라 가림 위로 계속 보이고 입력도 숨은 칸에 계속 들어간다. 키 누름 확대 표시가 녹화에 찍힐 수 있다(보안 칸이 실패한 OS 에서). | 가림이 켜질 때 `FocusManager.instance.primaryFocus?.unfocus()` 로 키보드만 내린다(입력한 글은 칸에 그대로 남음 — 상태 유지 규칙과 충돌 없음). 테스트: 초점 있는 칸 → captured → 초점 없음·글은 남음. |  고침 dd948f4: 가림이 켜질 때 `primaryFocus?.unfocus()`. 테스트 `cover_drops_keyboard_focus_keeps_text` |

## 고침 결과(②' 고침)

- 8건 모두 고침(보류 0). 커밋 dd948f4. Swift 는 이 환경에 swiftc 가 없어 코드 읽기로 문법·API·스레드를 검토했다
  (새 코드는 모두 메인 스레드에서만 불림: 장면·trait 알림, viewDidLayoutSubviews, 채널 처리기, `DispatchQueue.main.async`).
- 로컬 재실행: app(gen-l10n 변경 없음, format 0 변경, analyze 문제 없음, test 289 통과·4 건너뜀(e2e)), server(gofmt·vet·race 통과),
  e2e(실제 서버 띄워 4 통과). CI 는 결제 문제로 멈춤 → **Android·iOS 빌드 미확인**(USER_TODO "CI 복구 후 확인").

## 그 밖의 확인(문제 아님)

- `register` 가 메서드 처리기에서 `isCaptured` 외 이름은 `FlutterMethodNotImplemented` — Dart 는 `MissingPluginException` 으로 받아 false. 맞음.
- Dart 이벤트 채널 직접 구현은 Flutter `EventChannel` 규약(같은 이름 메서드 채널로 listen/cancel, 성공 봉투)과 같다. 오류 봉투·깨진 바이트·null(스트림 끝)·모르는 모양 모두 버리고 스트림 유지(테스트 확인).
- `ContactApp` 의 기본 `_defaultGuard` 는 `late final` 이라 주입하면 만들지 않음. 테스트 환경(Linux)은 `isIOS=false` 라 채널을 부르지 않음.
- storyboard `customModule="Runner" customModuleProvider="target"` 맞음. pbxproj 새 ID 가 기존과 겹치지 않음(ios-build 성공으로도 확인).
- `SecureHostField` 는 `canBecomeFirstResponder=false`·`hitTest→nil`·빈 `textContentType` 이라 자동 채움·초점 문제 가능성 낮음(실기기 점검표에 항목 있음).
- `device_checklist.md` S9 항목은 명세 완료 기준을 모두 담음.
