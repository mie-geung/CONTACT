# S9a 최종 검정 (PR #7, 브랜치 `s9a-screen-guard`)

**판정: 통과** (CI 는 결제 문제로 시작하지 못함 — 아래 (d). 로컬 검사를 모두 직접 다시 돌려 통과했으므로
"CI가 결제 문제로 멈춘 동안의 규칙"에 따라 결제 실패만으로 불통과시키지 않는다.)

- 대상: 넓은 검정 고침 뒤 bd0141a + main(S5, #8, 06ca260)을 합친 커밋 2a3a085.
- 검정자는 앞 작업자(개발·넓은 검정·고침)와 따로 명세·코드를 다시 읽고 검사를 다시 돌렸다.

## (a) 완료 기준(docs/stages/S9.md S9a)

| 항목 | 결과 |
|---|---|
| Android `MainActivity.onCreate` 에서 `super.onCreate` 전에 `FLAG_SECURE`, 끄는 경로 없음, S11 옮길 때 주석 | 충족(코드 확인). 매니페스트 Activity 는 S5 합친 뒤에도 `.MainActivity` 하나 |
| Android 채널 없음, Dart 는 Android 에서 빈 이벤트·false | 충족(`screen_guard_missing_plugin_is_quiet`) |
| Dart `ScreenGuard`(sealed 이벤트 2개)·채널 구현·Fake, 잘못된 값 버림, 로그 없음 | 충족 |
| `CaptureCover`: 흰 바탕+회색 한 줄, Offstage+ExcludeSemantics+TickerMode, 시작·resumed 다시 묻기 | 충족. S5 와 합친 뒤에도 앱 전체(친구 연결 Provider 포함)의 맨 바깥에서 감쌈 |
| arb `captureCoverText`·`captureCameraNotice` 두 언어 | 충족(`cover_text_en_ko`, `camera_notice_en_ko`) |
| iOS: SceneDelegate 무수정, NotificationCenter 장면 알림, viewDidAppear 에서 attach | 충족(SceneDelegate 변경 없음) |
| iOS 캡처·녹화 감지(17+ trait 등록, 15–16 `isCaptured`+알림), 앱 전환 덮개 | 충족 |
| iOS 보안 칸: Info.plist 스위치, 이름으로만 찾기, 자기 확인·되돌리기, `window.layer` 미이동, 로그 없음 | 충족 |
| 명세 테스트 9개 + 네이티브 규칙 검사 | 모두 있음, 통과 |
| `docs/device_checklist.md` S9 항목 | 완료 기준 항목 모두 있음 |
| Android·iOS 빌드 초록 | **미확인**(결제 문제, 아래 (d)). `docs/USER_TODO.md` 8 "CI 복구 후 확인"에 적음 |

## (b) 넓은 검정 높음·중간이 실제로 고쳐졌는지(코드로 확인)

- 1번(높음, 캔버스가 사라지면 화면이 안 보임): `secureCanvas` 가 strong(ScreenGuard.swift 68줄). `realign` 은 창·캔버스·앱 화면이 없거나
  칸·캔버스·레이어가 제자리가 아니면 `removeSecureLayer()`(382–403줄), 끝에서 `secureLayerLooksHealthy` 로 숨김·투명·위치까지 확인 후 되돌림(409–413줄).
  `removeSecureLayer` 는 앱 화면이 창에서 빠져 있으면 레이어를 떼어 두기만 함(366–370줄). **고쳐짐.**
- 2번(중간, 녹화 켠 채 시작 경쟁): `startObserving` 끝에서 `sendCurrentCaptured()`(168줄), `onListen` 에서 메인 다음 차례로 다시 보냄(101–104줄).
  Dart `_set` 은 같은 값이면 무시. **고쳐짐.**
- 낮음 6건도 처리 결과가 보고서에 있고 코드·문서로 확인함.

## Swift 줄 단위 재검토(고침 뒤 컴파일로 확인되지 않음)

`ScreenGuard.swift` 445줄, `ContactFlutterViewController.swift`, `AppDelegate.swift` 를 한 줄씩 읽음. 프로젝트는 Swift 5 언어 모드(`SWIFT_VERSION = 5.0`).
- 문법·타입: `UIView.isDescendant(of:)`, `UIView.convert(_:to:)`, `CALayer.convert(_:from:)`, `CALayer.insertSublayer(_:above:)`/`(_:at:)`,
  `ArraySlice.reversed()`, `CGRect` 비교, `abs(CGFloat)`, `UITextContentType(rawValue:)`, 실패 가능 `init?(coder:)` 의 `return nil`,
  `hitTest(_:with:)` 재정의 서명 — 모두 맞음. 옵셔널은 모두 `guard let`/`if let` 으로 풀림, 강제 풀기(`!`) 없음.
- 액터·스레드: 컴파일 오류였던 iOS 17 trait 등록·해제(Swift 전용 `@MainActor` API)는 여전히 `@MainActor` 함수(`attach`·`startObserving`·`stopObserving`)
  안에서만 불리고, 이 함수들은 `@MainActor` 인 UIViewController(`viewDidAppear`)에서만 불림. 고침에서 새로 생긴 코드(`sendCurrentCaptured`,
  `secureLayerLooksHealthy`, `removeSecureLayer` 의 형제 찾기, `onListen` 의 `DispatchQueue.main.async`)는 Objective-C UIKit 속성·메서드만 써서
  cbdebb5(iOS 빌드 성공)와 같은 방식 — Swift 5 모드에서 오류 아님. 실행 스레드는 모두 메인(채널 처리기·장면 알림·trait 알림·레이아웃·`DispatchQueue.main`).
- 컴파일 오류로 확실한 것: **없음.** 다만 실제 빌드는 CI 복구 뒤 `ios-build` 로 확인해야 한다(USER_TODO 8).

## main(S5) 합치기

- 충돌: `app.dart`·`main.dart`·arb 두 개·생성 l10n 세 개·`USER_TODO.md`. 두 기능 모두 살림: `ContactApp(plugins:, screenGuard:)`,
  `builder` 는 `CaptureCover` 가 맨 바깥 → 그 안에 S5 의 친구 연결 Provider. arb 는 S5 문구 뒤에 S9a 문구, `flutter gen-l10n` 으로 다시 생성(손으로 고친 생성 파일 없음).
- 자동으로 합쳐진 것 확인: Info.plist(`ContactSecureLayer` + S5 URL 스킴·카메라 문구, plist 읽기 정상), pbxproj(S9a 새 ID `C0A7B5E9…` 4개는 main 에 없음,
  S5 ID 와 겹치지 않음, 원래부터 여러 번 나오는 ID 외 중복 없음), 매니페스트(Activity 하나, S5 앱 링크 intent-filter 는 같은 MainActivity 안 → FLAG_SECURE 적용).

## (c) 로컬 재실행(합친 커밋 기준)

- app: `flutter gen-l10n` 다시 생성, `dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음,
  `flutter test` **363 통과·8 건너뜀**(e2e — 아래에서 실제 서버로 따로 돌림).
- server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race ./...` 모두 통과.
- e2e: 서버를 빌드해 CI 와 같은 옵션(`-config app/test/e2e/server-config.json -web-dir web`, 임시 DB·blob)으로 띄우고
  `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **8 통과**.
- web: `node --test web/test/*.test.mjs` **7 통과**.

## (d) CI

- bd0141a 의 CI: `changes` 작업이 "recent account payments have failed or your spending limit needs to be increased" 로 시작조차 못 함 →
  나머지 건너뜀, `ci-ok` 실패. **코드 때문에 실패한 작업은 없다.** 규칙에 따라 다시 돌리기를 반복하지 않고 위 로컬 검사로 대신했다.
- 이 보고서 커밋의 CI 도 같은 이유로 멈출 것으로 본다. Android·iOS 빌드는 이 환경에서 할 수 없어 **PR #7 Android/iOS 빌드 미확인**을
  `docs/USER_TODO.md` 8 에 적었다.

## (e) 비밀·개인정보·디버그 코드

- 바뀐 코드에 `print`·`NSLog`·`debugPrint`·`Log.`·키·비밀번호 없음(검색). 테스트의 'secret message' 는 가짜 글자다.

## (f) 사용자 확정 사항

- 확정 사항을 바꾼 것 없음. 새 문구·가림 화면·앱 전환 흰 덮개 범위는 (제안)으로 `USER_TODO` 1 에 있음. 디자인 v2(흰 바탕·회색 한 줄·장식 없음) 지킴.

## 새로 찾은 높음·중간 문제

없음.
