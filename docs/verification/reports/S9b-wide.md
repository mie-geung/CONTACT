# S9b 넓은 검정 보고 (PR #16, 브랜치 `s9b-capture-notice`)

- 대상: `git diff origin/main...origin/s9b-capture-notice` (커밋 8af6dac, 22개 파일), 명세 `docs/stages/S9.md` S9b, `docs/PROTOCOL.md` 8장 `screenshot`·13장, 기준 `docs/verification/PERSPECTIVES.md`, 디자인 `contact-v2-3-시간-캡처-설정.png` 셋째 화면.
- main 은 이 브랜치를 만든 뒤 움직이지 않았다(`git log HEAD..origin/main` 비어 있음) → 합치기·gen-l10n 다시 만들기 필요 없음.
- 검정자는 개발자 설명을 믿지 않고 코드를 직접 읽고, 의심 가는 것은 재현 시험을 짜서 돌렸다. 재현 시험은 `/tmp/s9b-wide/`에 두고 돌릴 때만 `app/test/` 아래에 잠시 복사했다가 지웠다(커밋하지 않음). **제품 코드는 고치지 않았다.**
- **CI 결제 문제**: 이 커밋의 GitHub Actions 는 `changes` 작업부터 "recent account payments have failed…"로 시작하지 못했다(코드 문제 아님, 다시 돌리지 않음). roles.md 규칙대로 CI 와 같은 검사를 로컬에서 모두 돌렸다:
  - app: `flutter gen-l10n` 뒤 `lib/src/l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 변경 없음, `flutter analyze` 문제 없음, `flutter test` **668 통과**·23 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet ./...` 통과, `go test -race ./...` 전부 통과, 서버 빌드 통과(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 인자(`-config app/test/e2e/server-config.json -web-dir web`, 빈 포트)로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **23개 통과**. `screenshot_e2e_test.dart` 는 따로 한 번 더 돌려 건너뛰지 않고 통과함을 확인. 서버 로그에는 시작·종료 두 줄뿐(내용·ID 없음).
  - web: `node --test web/test/*.test.mjs` 7개 통과.
  - 네이티브(android/·ios/) 변경 없음 → "Android/iOS 빌드 미확인" 항목 없음. (iOS 캡처 이벤트는 S9a 네이티브 그대로이며, 실기기 동작은 `docs/device_checklist.md` S9b 항목으로 사용자 확인 대기.)
- 명세 시험 이름 대조: 위젯 9·저장소 5·e2e 1 모두 있음(`receive_screenshot_same_id_once` 하나 더). 빠진 것 없음. 다만 명세 문장 "시계가 뒤로 가면 다시 보냄"을 확인하는 시험은 없다(문제 2·4).

## 확인한 관점

| 부분 | 왜 | 확인 | 해당 없음 |
|---|---|---|---|
| A26 캡처 막기 | `screenshot_reporter`·`visible_room`·`app.dart` 연결 — 이번 PR 의 중심 | 120 | 44 |
| A23 대화방·보내기·받기 | `sendScreenshot`·`room_screen` 줄·`room_controller` 보이는 종류 | 120 | 46 |
| A16 봉투 직렬화·검증 | `envelope_receiver` 의 `screenshot` 받기 | 120 | 50 |
| A17 기기 DB | 내용 없는 표시 줄 행·칸 열쇠 없음 | 120 | 54 |
| A18 사라지기 엔진·Clock | 줄 만료·sweep, 10초 묶기의 시계 | 120 | 52 |
| A24 사진 보기 | 사진 보기에서 찍은 것도 보냄(등록) | 120 | 60 |
| A22 대화 목록 | 미리보기 글·링(첫 만료) | 120 | 62 |
| A28 차단 | 차단한 상대에게 보내지 않음·받은 것 버림 | 120 | 64 |
| A27 알림 | 캡처 알림 봉투도 보통 봉투처럼 서버 push(내용 없음) | 120 | 70 |
| A29 언어·디자인 값 | arb 1키, 줄 모양 | 120 | 58 |
| A30 CI·문서 | PROTOCOL 8·13장, USER_TODO, device_checklist, 시험 | 120 | 56 |
| **합계** | | **1,320** | **616** |

나머지 19개 부분(서버 A01~A13, A14·A15·A19·A20·A21·A25)은 이번 변경이 닿지 않아 보지 않았다(A15 는 처음 hello 전(type 0x02)에도 캡처 알림이 같은 길로 나가는지만 확인 — 시험 `pair()` 의 B 쪽이 그 경우이며 통과). "해당 없음"은 부분마다 바뀐 코드에 없는 질문(서버 인증·암호 원시 연산·HTTP·스토어 규정 등)의 수다.

## 직접 공격·재현 시험

위젯 시험은 앱과 같은 모양(Navigator 관찰자 + `VisibleRoomScope` + 가짜 ScreenGuard·대화 엔진·시계), 엔진 시험은 실제 DB 두 벌 + 메모리 가짜 서버(`test/chat/chat_helpers.dart` 의 `pair`).

| # | 시험 | 결과 |
|---|---|---|
| W1 | 찍기 화면(PageRoute) → `openRoom(replace: true)`(= `pushReplacement`, `didReplace` 경로) → 캡처 → 뒤로 | **맞음**: 바뀐 방이 보이는 방, 그 방에 보냄, 목록으로 돌아오면 없음 |
| W2 | 방 위에 설정 쌓기 → 아래 방 `removeRoute` → `pushAndRemoveUntil(방)` | 맞음: 맨 위 판단이 늘 옳음 |
| W3 | 방 화면이 `home`(첫 길) — `register` 의 `isCurrent` 대비 길 | 맞음(관찰자가 첫 길도 `didPush` 로 받고, 대비 길은 중복으로 넣지 않음). 순서가 어긋나는 경우를 만들 수 없었음 |
| W4 | 실제 앱과 같은 **되감기 막기 시계**(`MonotonicClock`)로: 기기 시계를 하루 앞으로 → 캡처(보냄) → 시계를 바로잡음 → 5분·1시간·10시간 뒤 캡처 | **재현**: 하루 동안 그 방 캡처는 하나도 보내지 않음 (문제 2) |
| W5 | 캡처 줄, 폭 320·이름 30자·글자 2배 | 넘침 없음 |
| W6 | **실제 `ContactApp`**(등록된 세션·가짜 백엔드·가짜 ScreenGuard): 목록에서 캡처 → 방 들어가 캡처 | 목록에서는 안 보냄, 방에서는 보냄 — 연결 맞음. 단 시험 바인딩의 생명주기가 `null` 로 시작해 `resumed` 로 맞춰야 보냄(실기기 iOS 는 엔진 `FlutterViewController.mm` 이 `viewDidAppear`·장면 활성 때 `resumed` 를 보내는 것을 소스로 확인) |
| E1 | 고친 앱이 캡처 알림 200개를 보냄 | **재현**: 받는 쪽 방에 줄 200개(받는 쪽 묶기·한도 없음) (문제 1) |
| E2 | 보내는 중 서버 404 | 방 `peer_gone`, outbox 비움, 메시지 행 없음, 다음 캡처는 `recipientGone` — 맞음 |
| E3 | 받은 줄 만료 + sweep | `messages` 행 없음, `expiry_key_buckets` 그대로, 목록 `lastKind`·첫 만료 없음, 서버 inbox 0 — 흔적 없음 |

## 확인했고 문제없는 것 (요약)

- **보이는 방**: PageRoute 쌓임만 따라감. 시간 시트(`ModalBottomSheetRoute`)·지우기 메뉴(`_DeleteMenuRoute extends PopupRoute`)·대화 상자는 건너뜀. `push`·`pop`·`remove`·`replace`(W1·W2) 모두 맞음. 같은 관찰자가 MaterialApp 다시 그리기 때 떼었다 다시 붙어도(Navigator `didUpdateWidget`) 상태 유지. 사진 보내기 화면(화면 6)은 등록하지 않아 없음 — 명세대로.
- **앞에 있을 때만**: `WidgetsBinding.lifecycleState == resumed` 일 때만. iOS 캡처 버튼은 장면을 비활성으로 만들지 않으므로 방에서 찍으면 `resumed`. 이벤트 하나 처리 안에서 검사·10초 기록이 첫 `await` 전에 끝나 빠른 두 번에도 한 번만.
- **10초 묶기**(FakeClock): 방마다 따로, 9.999초 묶음·10초 다시 보냄(개발자 시험). 실패해도 다시 시도하지 않음.
- **보내는 쪽**: `peer_gone`→`recipientGone`, 차단·없는 방→`unavailable`, 트랜잭션 안에서 다시 확인(그사이 404·차단이면 아무것도 저장 안 함). outbox 만, ttl = 방 시간, 메시지 행 없음(E2·개발자 시험).
- **조절 메시지에 내용 없음**: payload 는 공통 필드(`v`,`t`,`id`,`at`,`ttl`,`ep`)뿐. 평문 패딩으로 inner 256 칸 → 서버는 짧은 글과 크기로 구별 못함. 로그 찍는 곳 없음(reporter·visible_room·receiver). 서버 로그도 깨끗(e2e).
- **받는 쪽**: 만료·순서 규칙이 `text` 와 같음, 같은 id 한 번, 차단한 상대 것은 버리고 ack, body·photo_key NULL 이라 칸 열쇠 없음, 만료 때 화면 거름·sweep 이 지움(E3·e2e). DB 판·표 그대로.
- **방 링·목록 "먼저 사라짐"**: 받은 캡처 줄도 화면에 보이다 사라지는 항목이라 링·첫 만료에 들어가는 것이 맞다(PROTOCOL 13장에 적힘). 보낸 쪽에는 줄이 없어 두 기기 링이 다를 수 있지만, 각자 화면에 보이는 것 기준이므로 문제로 보지 않음.
- **녹화**: 녹화·미러링은 알림을 보내지 않고 S9a 덮개로 가림 — PLAN 2.7·명세대로(녹화 알림은 범위 밖).
- **사진 보기**: `PhotoViewScreen` 이 그 방으로 등록, 시트·사진 보기 위에서도 그 방(개발자 시험 + W1). 사진이 만료로 스스로 닫히면 등록도 빠짐.
- **디자인·(제안)**: 가운데 작은 회색 카메라(12) + 캡션 글자, 장식·누르기 없음 — 시안 셋째 화면과 같음. 문구 "○○님이"·보낸 쪽 줄 없음·10초·사진 보내기 화면 제외·목록 미리보기·흐림 없음이 arb 설명과 USER_TODO 1 (제안) 목록에 적힘.

## 문제 목록

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A16-Q063 (A23-Q063, A26-Q041) | 낮음 | `app/lib/src/net/envelope_receiver.dart:565~593` | 10초 묶기는 **보내는 쪽에만** 있다. 고친 앱(또는 버그)이 `screenshot` 을 연달아 보내면 받는 쪽 방이 "○○님이 화면을 캡처했어요" 줄로 가득 찬다(E1: 200개 → 200줄). 이 줄은 길게 눌러 지울 수도 없어 차단 말고는 방 시간 동안 막을 길이 없다. 글 도배와 같은 급이라 낮음. | 받는 쪽에서도 묶기: 같은 방에 `sort_at` 이 10초 안인 `screenshot` 행이 이미 있으면 새 행을 만들지 않는다(처리한 ID 는 기록 — 다시 와도 무시). 또는 방 화면에서 이어진 캡처 줄을 하나로 그린다. 시험: E1 을 받는 쪽 묶기 시험으로. PROTOCOL 8장 "캡처 알림" 받는 쪽에 한 줄. |
| 2 | A18-Q058 (A26-Q058, A26-Q113) | 낮음 | `app/lib/src/features/room/screenshot_reporter.dart:71~78` | 10초 묶기를 앱 시계(되감기 막기 `MonotonicClock`)로 잰다. 이 시계는 뒤로 가지 않고 **최고 시각에서 멈춰** 있으므로, 기기 시계를 앞으로 옮겼다가 되돌리면 그 차이만큼 그 방의 캡처 알림이 전부 묶인다(W4: 하루). 캡처를 알리지 않으려는 사용자가 쓸 수 있는 쉬운 길이다(첫 한 번은 감). 또 명세·주석의 "시계가 뒤로 가면 다시 보낸다"(`now >= last`) 분기는 실제 앱에서 일어날 수 없는 죽은 길이고 시험도 없다. | 묶기는 메모리에만 있는 짧은 간격이라 벽시계가 필요 없다: 주입 가능한 경과 시간(예: `Stopwatch` 를 감싼 `Elapsed` 인터페이스, 시험은 가짜)으로 잰다. 또는 앱 시계가 지난 값과 **같으면**(멈춤) 묶지 않는다. 시험: W4 를 그대로 넣어 "시계를 되돌린 뒤 10초 지나면 다시 보냄". |
| 3 | A26-Q094 (A24-Q094) | 낮음 | `app/lib/src/features/room/room_screen.dart:366~380` | iOS 사진 고르기(image_picker 0.8.13 → `PHPickerViewController` 를 기본 sheet 로 present)가 떠 있는 동안 Flutter 는 `resumed`, 맨 위 PageRoute 는 그대로 방이다. 그때 찍은 캡처(내 사진 보관함 화면)도 상대에게 "캡처했어요"로 간다. 명세가 사진 보내기 화면(아직 안 보낸 내 사진)을 뺀 까닭과 같은 경우인데 빠졌다. 내용이 새지는 않고 잘못된 알림이라 낮음. 실기기 점검표에도 없음. | `_pickPhoto` 동안(`_picking`) 이 방을 보이는 방에서 잠시 빼는 길을 둔다(예: `VisibleRoom.suspend(route)`/`resume`, 또는 등록 도우미에 `visibleRoomActive` 를 두어 reporter 가 확인). 위젯 시험: 고르기를 붙잡아 둔 채 캡처 → 보내지 않음. `device_checklist.md` S9b 에 "사진 고르기 창에서 캡처 → 아무것도 없음" 추가. |
| 4 | A30-Q113 (A26-Q113) | 낮음 | `app/test/features/room/screenshot_test.dart` (없음) | 개발자가 짚은 위험 가운데 시험이 없는 것: `pushReplacement`(`openRoom(replace: true)` — 찍기·확인 화면에서 방으로 가는 실제 길), `removeRoute`·`pushAndRemoveUntil`, **실제 `ContactApp` 연결**(navigatorObservers·VisibleRoomScope·reporter 시작), 시계가 뒤로 간 경우. 재현 W1·W2·W6 은 통과하므로 지금 동작은 맞지만, 뒤 단계(S11 잠금·S10 알림 눌러 방 열기)에서 길을 바꾸면 조용히 깨질 수 있다. | W1·W2·W3·W6 을 시험으로 옮긴다(W6 은 `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed)` 를 먼저 — 시험 바인딩은 생명주기가 null 로 시작해 그대로면 아무것도 보내지 않아 "안 보냄" 시험이 거짓으로 통과할 수 있음). 문제 2 를 고칠 때 시계 시험도 함께. |
| 5 | A26-Q071 | 낮음 | `app/lib/src/app.dart:70~79` | reporter 는 처음 `_guard` 로 한 번 만들어진다(`late final`). `ContactApp.screenGuard` 가 바뀌면 `CaptureCover` 는 새 감시로 옮겨 가지만(S9a 시험 있음) reporter 는 옛 감시를 계속 듣는다. 실제 앱(`main.dart`)은 감시를 한 번만 넘기므로 지금은 시험에서만 생기는 일. | `didUpdateWidget` 에서 감시가 바뀌면 reporter 를 dispose 하고 새로 만들어 start(또는 reporter 에 `rebind(guard)`). 시험: 감시를 바꿔 다시 그린 뒤 새 감시의 캡처만 보냄. |
| 6 | A29-Q103 (A29-Q087) | 낮음 | `app/lib/src/features/room/screenshot_line.dart:35` | 캡처 알림 글이 `AppText.caption`(#ADADAD, 흰 바탕 대비 약 2.3:1)이다. 시안과 같은 연한 회색이지만, 이 줄은 시각 구분 줄과 달리 "상대가 내 대화를 찍었다"는 꼭 알아야 할 안내다. 프로젝트는 꼭 읽어야 할 안내에 4.5:1 이상 글자(`AppText.error` 쪽 회색)를 써 왔다. | 시안을 따를지 사용자에게 묻는다: USER_TODO 1 (제안) 목록에 "캡처 알림 글 색: 시안 연회색(대비 2.3:1) vs 진한 회색(4.6:1)"을 적고, 정해지기 전까지는 그대로 두어도 된다. 바꾸면 위젯 시험에 글자 색 확인. |

심각도별: **높음 0, 중간 0, 낮음 6.**

## 고칠 목록 (②' 고침 작업자용)

1. (낮음·문제 2) 10초 묶기를 주입 가능한 경과 시간으로(또는 멈춘 시계면 묶지 않기) + W4 시험. 캡처를 숨기는 쉬운 길이라 낮음 가운데 먼저.
2. (낮음·문제 1) 받는 쪽 10초 묶기(같은 방 `screenshot` 행) + E1 시험 + PROTOCOL 8장 한 줄.
3. (낮음·문제 3) 사진 고르기 동안 보이는 방에서 빼기 + 위젯 시험 + device_checklist 한 줄.
4. (낮음·문제 4) W1·W2·W3·W6 을 시험으로(생명주기 `resumed` 맞추기 주의).
5. (낮음·문제 5) `ContactApp.didUpdateWidget` 에서 감시 바뀜 처리.
6. (낮음·문제 6) 글 색은 USER_TODO 1 에 물음으로 남기기(고치지 않아도 됨).

## 다음 단계 주의 (문제 아님)

- S11 앱 잠금: 잠금 화면을 Navigator 길이 아닌 덮개로 그리면, 잠금 화면에서 찍어도 아래 방이 "보이는 방"이 되어 알림이 간다. 덮개가 떠 있는 동안은 reporter 가 보내지 않게(또는 잠금 화면을 PageRoute 로) 할 것.
- S10/S11 에서 알림을 눌러 방을 여는 길을 만들면 `openRoom` 을 쓰거나, 새 길도 `VisibleRoomRegistration` 을 쓰는지 확인할 것(문제 4 시험이 지켜 줌).
- 실기기(iPhone)에서 확인할 것은 `docs/device_checklist.md` S9b 네 줄 + 문제 3 의 한 줄. 이 PR 은 네이티브 파일을 바꾸지 않아 Android/iOS 빌드 영향 없음.

## 처리 결과 (②' 고침, 커밋 035369e)

| 번호 | 처리 | 무엇을 | 시험 |
|---|---|---|---|
| 1 | 고침 (제안) | 받는 쪽 방에서 캡처 줄이 다른 보이는 메시지 없이 잇달아 있으면 가장 최근 하나만 그린다(`room_controller.dart` `collapsedScreenshotIds`, 머리 링도 가린 줄을 뺌). 행 저장 규칙은 그대로(만료 때 sweep). PROTOCOL 8장 "받는 쪽 화면", USER_TODO 1 (제안) 목록에 적음. 대화 목록 첫 만료는 가린 줄도 세는 한계를 PROTOCOL 에 적음 | `screenshot_lines_in_a_row_collapse_to_one`(200줄 → 1줄), `screenshot_lines_split_by_message_stay_apart` |
| 2 | 고침 | 10초 묶기를 주입 가능한 경과 시간 `Elapsed`(`core/clock.dart`, 실제는 `StopwatchElapsed` — OS 단조 시계, 시험은 `FakeElapsed`)로 잰다. "시계가 뒤로 가면 다시 보냄" 죽은 분기는 없앰. S9.md·PROTOCOL 8장 고침 | `screenshot_throttle_ignores_device_clock_changes`(W4: 하루 앞 → 되돌림 → 11초 뒤 다시 보냄, 시계를 앞으로 옮겨도 10초 안이면 묶임), `screenshot_throttle_10s`(경과 시간으로), `elapsed_stopwatch_moves_forward`, `fake_elapsed_only_forward` |
| 3 | 고침 | `VisibleRoom.suspend/resume` + 등록 도우미 `whileVisibleRoomSuspended` — 방 화면이 `picker.pick()` 을 기다리는 동안 보이는 방에서 뺀다(오류·취소에도 되돌림). `device_checklist.md` S9b 에 한 줄(시계 바꾸기 한 줄도) | `screenshot_not_sent_while_photo_picker_open`, `screenshot_picker_error_restores_visible_room` |
| 4 | 고침 | W1·W2·W3·W6 을 시험으로. ContactApp 시험은 생명주기를 `resumed` 로 먼저 맞춤 | `visible_room_after_push_replacement`, `visible_room_remove_route_and_push_and_remove_until`, `visible_room_when_room_is_first_route`, `contact_app_reports_only_in_room` |
| 5 | 고침 | `ContactApp.didUpdateWidget` 에서 감시가 바뀌면 reporter 를 버리고 새 감시로 다시 만듦 | `contact_app_reporter_follows_new_guard` |
| 6 | 보류: 사용자 결정 필요 | 디자인 값(#ADADAD) 그대로 두고 USER_TODO 1 에 "(물음) 캡처 알림 글 색" 으로 올림 | — |
| 다음 단계 주의 | 명세에 넣음 | `docs/stages/S11.md` S11b 세부 할 일에 "잠금 덮개가 떠 있는 동안 캡처 알림을 보내지 않음(덮개가 Navigator 길이 아니면 아래 방이 보이는 방이 됨)" 요구와 시험 `app_lock_cover_blocks_screenshot_notice` | — |

새 시험이 고치기 전 코드에서 실제로 실패하는지 확인했다(3·5번 시험은 고침을 되돌리면 실패).

로컬 검사(CI 결제 문제로 CI 대신): gen-l10n 변경 없음, dart format 변경 없음, flutter analyze 문제 없음, flutter test **680 통과**·23 건너뜀(e2e), 서버 gofmt 없음·go vet 통과·go test -race 전부 통과·빌드 통과, e2e(실제 Go 서버 `-config app/test/e2e/server-config.json -web-dir web`, 빈 포트) **23 통과**, web `node --test web/test/*.test.mjs` 7 통과. 네이티브 파일 변경 없음.
