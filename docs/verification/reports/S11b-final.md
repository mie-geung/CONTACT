# S11b 최종 검정 (PR #17, 브랜치 `s11b-lock-report`)

**판정: 통과** — 새로 찾은 높음·중간 문제 없음. 넓은 검정의 중간 2개는 코드로 고쳐진 것을 확인했다.

- 대상: `git diff origin/main...s11b-lock-report`(머리 f14f7cc, 42개 파일). main 이 브랜치보다 앞서 있지 않아(main 은 브랜치의 조상) 합치기는 필요 없었다.
- 기준: `docs/stages/S11.md` S11b 절, `docs/verification/reports/S11b-wide.md`, CLAUDE.md, `docs/PROTOCOL.md` 13장.
- 앞 작업자 설명을 믿지 않고 코드를 직접 다시 읽었다.

## (a) 명세 완료 기준

| 항목 | 확인 |
|---|---|
| 저장(settings `app_lock`, DB 판 그대로) | `SettingsAppLockStore` — 켜면 "1", 끄면 행 삭제. 모두 지우기는 DB 파일째 지움 + `attach` 가 메모리 상태를 꺼짐으로 |
| 켜기는 인증 성공해야, 끄기는 인증 없이, 화면 잠금 없으면 회색 한 줄 | `setEnabled`·설정 행 `settings.appLock.unavailable` |
| 잠그는 때·푸는 때·인증 중 생명주기 무시 | `didChangeAppLifecycleState`(inactive 는 덮개만, hidden·paused 는 잠금, 인증 중 무시), 자동 인증 한 번 + "잠금 풀기" |
| 덮개 위치(builder, Navigator 바깥, CaptureCover 안), Offstage·ExcludeSemantics·TickerMode, 초점 풀기 | `app.dart`, `AppLockCover` |
| Ready 동안만(Booting·이름·시작 실패·모두 지우기 중 없음) | `_syncLock` 이 `phase is Ready` 일 때만 붙임 |
| 덮개 동안 캡처 알림 안 보냄 | `ScreenshotReporter(covered: () => _lock.covering)`, 시험 `app_lock_cover_blocks_screenshot_notice` |
| 신고: 받은 `text` 만·고른 것만·이름/시각/ID 없음·누를 때 만료 뺌·로그 없음 | `report_screen.dart` `_reportable`·`_pickedTexts`·`reportMailUri`(머리 한 줄 + 글 + `---`) |
| 신고 길이 한도 | `reportMailMaxChars` 64,000 — 넘으면 버튼 꺼짐 + 한 줄, `_send` 에서 한 번 더 막음 |
| 지원 메일 설정(모양 틀리면 신고 숨김, mailto 에 안전한 글자만) | `parseSupportEmail` |
| 알림 설정 열기(Android 8+/7, iOS 16+/이하, 결과 한 번) | `PushChannel.openSettings`, `Push.swift openSettings` |
| 문구: 화면 글자 arb(en·ko), Android 인증 창 제목·부제·취소 arb, Face ID 권한 문구 InfoPlist.strings | 확인 |
| privacy.html 신고 절 "(다음 판)" 뗌 | 확인((초안) 문장 보탬, USER_TODO 1절) |
| 명세 시험 이름 17개 + 넓은 검정 고침 시험 | 모두 있음 |

## (b) 넓은 검정 문제 처리 확인

- 1(중간, 신고 메일 길이): 고쳐짐. 버튼 꺼짐 조건에 `tooLong`, `_send` 에서도 64,000자 넘으면 열지 않음. 실패 문구도 "메일 앱을 열지 못했어요"로 단정하지 않게.
- 2(중간, Android 인증 창 부제 영어): 고쳐짐. `AndroidAuthMessages(signInTitle, signInHint, cancelButton)` 모두 arb 값(`appLockTitle`·`appLockHint`·`cancel`).
- 낮음 3~8·12·13: 코드로 확인(풀 수 없는 잠금 안내 한 줄, 성공 순간 뒤로 가면 2초 안 `resumed` 없으면 잠긴 채, 뒤로 갔다 오면 자동 인증 다시, 신고 화면 마감 타이머, 덮개 동안 뒤로 버튼·뒤로 몸짓 삼킴, Ready 일 때만 붙임, 본문 구분 줄).
- 보류 9·10·11: 사용자 결정·실기기 확인으로 USER_TODO 1절·6절에 있음. 타당.

## 독립 적대 검토(새로 본 것)

- **잠금 우회 길**: 초대·앱 링크와 알림 누름은 덮개 아래 Navigator 에 화면을 쌓을 뿐(덮개는 Navigator 바깥). 대화 상자·시트·SnackBar 도 Navigator·Scaffold 안이라 함께 가려짐. 뒤로 버튼은 `didPopRoute` 가 `covering` 이면 true — 컨트롤러가 `ContactApp` 상태의 `initState` 에서 등록되어 MaterialApp 의 관찰자보다 먼저 불림(실제 앱 시험 `app_lock_back_button_keeps_room`). 뒤로 몸짓(`handleStartBackGesture`)도 같음. 앱 전환 미리보기는 Android FLAG_SECURE, iOS ScreenGuard + inactive 덮개.
- **뒤로 가는 중 인증 성공**: 성공 때 생명주기가 `resumed`(또는 모름)일 때만 바로 풂. 아니면 2초 안에 `resumed` 가 와야 풂(Face ID 창·Android 기기 암호 화면에서 돌아오는 길). 그 2초 안의 되돌아옴만 인증 없이 풀리는데, 방금 인증한 주인이므로 받아들일 수 있음.
- **화면 잠금 없는 길**: 잠금이 풀리는 길은 `authenticate` 가 true 일 때뿐. `canAuthenticate` 결과는 안내 한 줄에만 쓰임 — 인증 없이 풀리는 길 없음. 읽기 실패는 잠금 쪽.
- **모두 지우기**: 시작 화면(Booting)으로 바뀌는 순간 `attach(null)` → `covering` false(덮개·인증 없음). 새 이름 뒤 새 백엔드 저장소 → 꺼짐에서 다시 읽음.
- **FLAG_SECURE**: `FlutterFragmentActivity.onCreate` 에서 `window.setFlags(FLAG_SECURE)` 가 `super.onCreate` 앞. 알림 채널 붙이기·떼기·권한 결과 넘기기 그대로. 매니페스트 테마 이름(`LaunchTheme`·`NormalTheme`) 그대로, 부모만 AppCompat, `appcompat:1.7.1` 의존성 추가.
- **네이티브 `openSettings`**: Android 는 메인 스레드에서 `result.success` 한 번, 예외(`ActivityNotFoundException`·`SecurityException`) 잡음. iOS 는 `UIApplication.open` 완료 처리기에서 한 번.
- **로그·비밀·디버그 코드**: 추가된 줄에 `print`·`debugPrint`·`Log`·`NSLog`·비밀 값 없음. 신고 글·인증 오류를 찍지 않음.
- **v2 디자인·(제안)**: 덮개(흰 바탕·강조 버튼 하나·회색 한 줄), 신고 화면(뒤로·제목·회색 한 줄·목록·강조 버튼 하나), 알림 화면 강조 버튼 하나, 설정 행 켬/끔. 장식·색 없음. 모두 USER_TODO 1절에 (제안)으로.
- **PROTOCOL**: 13장 앱 잠금·신고 줄이 코드와 같음(64,000자, `---`, Ready 동안만, 2초, 읽기 실패면 잠금). 서버·봉투·API 변화 없음.
- **사용자 확정 사항**: 어긴 것 없음(영어 기본 + 한국어, v2 디자인, 약속 — 신고는 사용자가 고른 글을 사용자가 직접 보낼 때만 나가는 것으로 처리방침에 적힘).

새 문제(낮음, 고치지 않음 — 기록만):
- L1: 켜기 인증이 앱이 뒤에 있는 동안 성공하면(아주 짧은 틈) 켜짐으로 저장되지만 그 순간 잠기지 않는다(다음에 뒤로 갔다 오면 잠김). 방금 인증한 주인이라 영향 작음.
- L2: `canAuthenticate` 는 `isDeviceSupported` 라 생체 장치는 있으나 화면 잠금이 없는 기기에서 true 일 수 있다. 그때 켜기를 누르면 인증이 실패해 조용히 꺼짐 그대로(안내 한 줄 없음). 안전 쪽 실패. 실기기 확인 항목(USER_TODO 6절)에서 함께 볼 수 있음.

## (c) 로컬 검사 (f14f7cc, 이 검정자가 직접)

- app: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 변경 없음, `flutter analyze` 문제 없음, `flutter test` **762 통과**·27 건너뜀(e2e).
- server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race ./...` 통과(서버는 이 PR 에서 바뀌지 않음).
- e2e: 실제 Go 서버(`-web-dir web`, 빈 포트, `app/test/e2e/server-config.json`) + `flutter test test/e2e` **27 통과**.
- web: `node --test web/test/*.test.mjs` **9 통과**.

## (d) CI

- f14f7cc: `changes`·`app`·`e2e`·`web`·`android-build`·`ios-build`·`ci-ok` 모두 success, `server` skipped(바뀐 것 없음). 저장소가 공개라 CI 가 돌며 Android/iOS 빌드도 CI 로 확인됨.
- 이 보고서 커밋에서도 CI 초록을 확인한 뒤 머지한다.

## (e)(f)

비밀·개인정보·디버그 코드 없음. 사용자 확정 사항 어김 없음.

## 사용자 할 일(USER_TODO 에 이미 있음)

지원·신고 메일 주소 정하기(`CONTACT_SUPPORT_EMAIL`, 웹 `support@example.com`), (제안) 화면·처리방침 (초안) 문장 확인, 결정 필요 2가지(읽기 실패 + 화면 잠금 없음일 때 잠글지, inactive 덮개 키보드·사진 고르기 뒤 다시 묻기), 실기기 Face ID·지문·기기 암호·AppCompat 상태 표시줄·iOS 돌아올 때 한 프레임·설정 열기·신고 메일 확인.
