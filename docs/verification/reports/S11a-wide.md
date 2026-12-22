# S11a 넓은 검정 보고 (PR #15, 브랜치 `s11-safety-settings`)

- 대상: `git diff origin/main...origin/s11-safety-settings`(main 0ea68d7 S7 사진을 합친 뒤, 합친 커밋 97e20a5, 43개 파일), 명세 `docs/stages/S11.md`(S11a), 기준 `docs/verification/PERSPECTIVES.md`, 디자인 `contact-v2-3-시간-캡처-설정.png`·`contact-v2-english.png`(설정 화면), `docs/PROTOCOL.md` 3.3·7·8·11·12장.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다. 검정용 코드는 모두 /tmp 복사본(`/tmp/s11-wide/repo`, 시험 `app/test/attack/*.dart`)에서 만들고 돌렸으며 커밋하지 않았다. 실제 Go 서버(CI 와 같은 명령, `-config app/test/e2e/server-config.json -web-dir web`)의 SQLite 파일을 직접 읽어 서버에 남은 행을 셌다.

## main 합치기와 로컬 검사

- main(0ea68d7, S7 사진)을 합쳤다(97e20a5). 충돌 5곳(`pairing_service.dart`, `push_flow_test.dart`, `screen_fakes.dart`, `PROTOCOL.md`, `USER_TODO.md`)은 모두 "둘 다 둠"으로 풀었다(방 서비스의 `safety`·`photos`, 화면 가짜, PROTOCOL 의 사진 blob 요청 줄 + 모두 지우기 줄, USER_TODO 의 PR #15·#14 빌드 미확인 줄). `room_screen.dart`·`chat_service.dart`·`envelope_receiver.dart`·arb 는 자동으로 합쳐졌다. `flutter gen-l10n` 을 다시 돌려 생성 파일 변경 없음.
- **CI 결제 문제** 동안의 규칙대로 CI 검사를 로컬에서 모두 돌렸다(합친 커밋 기준):
  - app: gen-l10n 변경 없음, `dart format --set-exit-if-changed` 0 변경(195 파일), `flutter analyze` 문제 없음, `flutter test` **675 통과**·24 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 명령으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **24개 통과**(`safety_e2e_test` 2개·`photo_e2e_test` 포함). 끝난 뒤 서버 `devices` 0행.
  - web: `node --test web/test/*.test.mjs` 9개 통과.
  - 네이티브 파일 변경 없음. 새 플러그인 `url_launcher` 6.3.3·`package_info_plus` 10.2.2 의 네이티브 코드는 빌드에 들어가므로 Android/iOS 빌드 미확인 — `docs/USER_TODO.md` "CI 복구 후 확인"에 PR #15 줄이 있음을 확인했다.
- 명세 시험 이름 19개를 이름으로 대조: 18개 있음, `safety_number_screen_matches_s2` 는 `safety_number_matches_s2`(엔진, 두 기기 같은 숫자) + `room_name_opens_contact_menu_and_safety_number`(화면)로 나뉘어 있음(문제 13).
- 개발자가 짚은 위험 "e2e 에서 `TestWidgetsFlutterBinding` 뒤 `HttpOverrides.global = null`": flutter_test 는 바인딩 `initInstances` 에서 한 번만 가짜 HTTP 를 건다(`binding.dart` 1289행). 시험 파일마다 따로 isolate 이고, `delete_account_then_sender_gets_404_line` 이 실제로 서버 404 를 받아야만 통과하므로 실제 서버와 이야기한다 — **문제 없음**.

## 직접 공격 시험

| # | 공격 | 결과 |
|---|---|---|
| D1 | 모두 지우기 직전 알림 토큰 등록기가 `token()` 에서 기다리는 중 → 서버가 기기를 지운 뒤(응답은 오는 중) 토큰 도착 | `PUT /push` 401 → **`POST /v1/devices` 201(재등록)** → `PUT /push` 204. 지운 뒤 서버 `devices` 1행·`push_token` 1개 남음(문제 2) |
| D2 | 실시간 `new` 로 가져오기가 막 시작된 순간 모두 지우기, DELETE 응답만 1초 늦음(휴대폰망) | 5번 중 **5번** `POST /v1/envelopes/ack` 401 → **`POST /v1/devices` 201** → ack 200. 지운 기기가 서버에 되살아남(문제 1) |
| D2b | 같은 상황, 응답 지연 없음(로컬) | 5번 모두 재등록 없음(DB 가 먼저 닫혀 ack 를 못 보냄) — 지연이 있어야 드러남 |
| D3 | 모두 지우기 중(서버가 기기를 지운 뒤, 기기 안을 지우기 전) 앱을 끔 → 다시 켬 | 다시 켠 앱은 **`Ready`(옛 이름·친구·대화 그대로)**, 첫 가져오기에서 재등록되어 서버 `devices` 다시 늘어남(문제 3) |
| B1 | 차단한 상대가 사진 3장 보냄 → 받는 쪽 가져오기·내려받기 | 봉투는 ack 로 0행, **서버 `blobs` 3행 그대로**(만료까지 최대 7일, 받는 사람 200MiB 한도에 들어감)(문제 4) |
| U1 | 안전 번호 화면 360×740, 글자 1.0·1.3·1.6·2.0배(시험 글꼴) | 네 경우 모두 `RenderFlex overflowed`(108~508px) — 실제 글꼴(숫자 폭 약 0.56em)로 셈하면 360dp 에서 약 1.3배, 320dp 에서 약 1.1배부터 넘침(문제 5) |
| U2 | 설정 화면 한국어, 이름 30글자, 글자 2.0배 | 넘침 없음 — 좋음 |
| U3 | 방 머리 이름 두 번 빨리 누름 | 시트 하나 — 좋음 |
| E1 | 실제 저장소로 모두 지우기(개발 시험 다시 읽음) | DB·`media/`·보관함(신분 열쇠·db_key)·첫 실행 짝 모두 새것, 떠 있는 알림 지움 — 좋음. 기기 쪽 FCM/APNs 토큰은 그대로(문제 8) |

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 15개 × 120 = **1,800개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A01 서버 기기 등록·삭제 API | 앱의 `DELETE /v1/devices/me` 흐름, 지운 뒤 재등록 | 15 | 105 |
| A08 서버 정적 페이지 | `privacy.html`·`support.html`·`page.css`, CSP, `-web-dir` | 25 | 95 |
| A11 서버 알림 발송 | 차단·지운 기기에 가는 내용 없는 알림, 토큰 옮기기(`SetPush`) | 10 | 110 |
| A14 앱 열쇠 보관 | 모두 지우기의 보관함 지우기, 안전 번호에 쓰는 열쇠 | 15 | 105 |
| A16 앱 봉투 직렬화 | `profile` 보내기·받기, 이름 규칙 | 15 | 105 |
| A17 앱 기기 DB | 차단 트랜잭션, 이름 저장, `wipeAllAppData` | 30 | 90 |
| A19 앱 서버 클라이언트 | 재등록 규칙과 지우기 경쟁, 시간 한도 | 30 | 90 |
| A20 앱 처음 켜기 | 지운 뒤 첫 실행, 지우기 중 꺼짐 | 15 | 105 |
| A21 앱 친구 연결 | `CardBlockedFriend`(QR·링크) | 15 | 105 |
| A22 앱 대화 목록 | 차단 방 숨김, 톱니 | 20 | 100 |
| A23 앱 대화방 | 머리 이름 → 상대 메뉴, 차단 뒤 닫기 | 20 | 100 |
| A27 앱 알림 | 알림 안내 화면, 등록기 멈춤, 기기 토큰 | 15 | 105 |
| A28 앱 차단·설정 | 이번 PR 의 중심 | 90 | 30 |
| A29 앱 언어·디자인 | arb 40여 키(en·ko), 설정 디자인, (제안) 화면 | 45 | 75 |
| A30 CI·의존성·문서 | 새 플러그인, PROTOCOL·USER_TODO·S11.md, 시험 이름 | 30 | 90 |
| **합계** | | **390** | **1,410** |

해당 없음의 대부분은 서버 인증·초대·WebSocket 내부, 암호 원시 연산, 사진 처리 등 이번 변경과 닿지 않는 질문이다. 다른 부분(A02~A07, A09, A10, A12, A13, A15, A18, A24~A26)은 이번 변경이 영향을 주지 않아 보지 않았다(A24 는 차단 상대 사진 blob 만 문제 4로 봄).

## 문제 목록

심각도: 높음 1 · 중간 5 · 낮음 7

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A28-Q008, A19-Q047, A01-Q008, A28-Q054 | **높음** | app/lib/src/app_state.dart:571-613(`deleteEverything`)·616-628(`_stopBackend`), app/lib/src/net/sync_service.dart:104-109(`dispose`), app/lib/src/net/api_client.dart:634-645(재등록) | **"모두 지우기" 직전에 시작된 가져오기가 지운 기기를 서버에 다시 만든다.** `_stopBackend` 는 폴러·실시간을 멈추지만 이미 돌고 있는 `fetchOnce`(받기 → ack → 다음 쪽)를 기다리지도 끊지도 않는다. DELETE 응답이 오는 동안(휴대폰망에서 흔히 1초 이상) 그 가져오기가 `POST /v1/envelopes/ack` 를 보내면 서버는 이미 기기를 지웠으므로 `unknown_device` → 같은 ApiClient 가 **자동 재등록**(`POST /v1/devices` 201)하고 ack 까지 성공한다. D2 에서 5번 중 5번 재현. 결과: 서버에 옛 기기가 남아 친구는 "더 보낼 수 없어요" 대신 계속 보낼 수 있고(봉투는 쌓였다 만료), 90일 청소까지 남는다. 확인 대화상자의 "서버에서도 이 기기가 지워져요"와 PROTOCOL 의 "① 먼저 멈춘다(재등록하지 않게)" 설명이 지켜지지 않는다. 실시간 `new` 가 오면 언제든 가져오기가 돌므로, 친구가 글을 보내는 중에 지우면 쉽게 생긴다. | ② 앞에서 **옛 ApiClient 를 닫아**(`close()` 는 진행 중 요청을 강제로 끊고 뒤 요청도 실패) 어떤 요청도 재등록하지 못하게 하고, DELETE 는 `_apiFactory` 로 **새 클라이언트**를 만들어 보낸다(또는 `ApiClient` 에 "재등록 금지" 스위치). 더해 `SyncService.dispose` 가 진행 중인 가져오기를 기다리게(폴러의 진행 중 Future) 하면 DB 를 닫기 전 쓰기도 줄어든다. PROTOCOL 의 모두 지우기 줄도 맞게 고친다. 시험: 실제 서버 e2e 에서 DELETE 응답을 1초 늦추는 `http.Client` + 동시 `fetchOnce` → `POST /v1/devices` 없음, 서버 `devices` 줄어듦(D2 시험 `/tmp/s11-wide/repo/app/test/attack/delete_vs_fetch_e2e_test.dart`). |
| 2 | A27-Q050, A28-Q008, A19-Q047 | 중간 | app/lib/src/app_state.dart:616-628(`_stopBackend` 의 `_pushRegistrar = null`), app/lib/src/net/push_registrar.dart:121-157(`sync`·`_loop`) | **돌고 있던 알림 토큰 등록기도 지운 기기를 다시 만들고 알림 토큰까지 넣는다.** `_stopBackend` 는 등록기를 `null` 로 만들 뿐 진행 중인 `sync()` 를 멈추지 않는다. 등록기는 세션(DB 가 아직 열림)으로 서명하고 같은 ApiClient 로 `PUT /v1/devices/me/push` 를 보내 401 → 재등록 → PUT 204. D1 재현: 지운 뒤 서버에 기기 1행 + `push_token`. 그 토큰으로 옛 친구들의 봉투마다 "새 메시지" 알림이 새로 시작한 휴대폰에 온다(새 신분이 첫 친구 뒤 같은 토큰을 넣을 때까지). 앱을 켠 직후(준비 → `sync`) 지우면 생길 수 있고, `token()` 이 느린 기기(첫 FCM 토큰)에서 창이 넓다. | 문제 1 의 "옛 클라이언트 닫기"로 함께 막힌다. 더해 `PushRegistrar` 에 `stop()`(멈춤 표시 + 진행 중 Future 기다리기)을 두고 `_stopBackend` 에서 부른다. 시험: `FakePush.tokenGate` 로 `token()` 을 붙잡은 채 지우기 → 서버 응답 뒤 토큰 풀기 → 재등록·PUT 없음(D1 시험 `delete_race_e2e_test.dart`). |
| 3 | A20-Q085, A28-Q050, A28-Q067, A20-Q075 | 중간 | app/lib/src/app_state.dart:571-613 | **지우는 도중 앱이 꺼지면 지우기가 이어지지 않는다.** 서버 DELETE(최대 20초, 그 앞에 진행 중 사진 내려받기를 최대 2분 기다림 — 문제 7) 동안 화면은 아무 표시 없는 시작 화면이라 사용자가 앱을 끄기 쉽다. 다시 켜면 기기 안은 그대로라 `Ready`(옛 이름·친구·대화)로 돌아오고, 서버가 이미 기기를 지웠으면 첫 서명 요청이 재등록해 서버 기기도 되살린다(D3 재현). 사용자는 "되돌릴 수 없어요"라고 확인했는데 모든 것이 돌아온다. | 지우기를 시작할 때 **먼저 기기 안에 "지우는 중" 표시**(예: 앱 저장소 파일 `wipe_pending`, DB 밖)를 쓰고, 부팅 때 그 표시가 있으면 이름 화면 전에 지우기를 끝낸다(열쇠가 있으면 DELETE 한 번 시도 — 재등록 없이 — 뒤 `wipeAllAppData`, 표시 지움). 또는 열쇠·토큰을 메모리에 읽어 둔 뒤 **기기 안을 먼저 지우고** 서버 DELETE 를 나중에 보낸다. 시험: 지우기 중 `shutdown` → 새 컨트롤러 `start` → `NeedsName`, 재등록 없음. |
| 4 | A28-Q050, A06-Q041, A24-Q037, A28-Q093 | 중간 | app/lib/src/net/envelope_receiver.dart:567-590(사진 받기), app/lib/src/data/envelope_store.dart:382-383(`if (blocked) return`) | **차단한 상대가 보낸 사진의 서버 blob 을 지우지 않는다.** 차단 중 받은 봉투는 세션만 맞추고 ack 하지만, 사진 payload 의 blob ID 는 이미 풀려 있는데도 `DELETE /v1/blobs/{id}` 를 하지 않아 blob 이 만료(최대 7일)까지 서버에 남는다(B1: 3장 → `blobs` 3행). 차단한 사람이 사진을 계속 올리면 **받는 사람별 200MiB 한도를 채워 다른 친구들의 사진이 나에게 오지 못하게** 할 수 있다(차단이 UI 로 처음 열린 이번 PR 에서 생긴 괴롭힘 길). "받으면 서버에서 바로 지워져요"(처리방침)와도 어긋난다. | `saveReceivedEnvelope` 결과가 `blocked` 이고 payload 가 `PhotoPayload` 면 그 blob ID 를 `_onPhotoBlobsDropped([blob])` 로 넘겨 사진 쪽이 서버에서 지우게 한다(S7 넓은 검정 9번과 같은 길). 시험: B1 처럼 차단 뒤 사진 → 가져오기·`downloadsIdle` 뒤 서버 blob GET 404(또는 행 0). |
| 5 | A28-Q102, A29-Q100, A29-Q102 | 중간 | app/lib/src/features/safety/safety_number_screen.dart:110-125(`Row` 4묶음) | **안전 번호가 큰 글자·좁은 화면에서 잘린다.** 한 줄에 5자리 4묶음을 `Row(spaceBetween)` 로 놓고 줄이지 않는다(20pt, 자간 1). 실제 글꼴로 셈하면 한 줄 약 245dp 라 360dp 폭(여백 24×2)에서 글자 약 1.3배, 320dp 폭(작은 iPhone)에서 약 1.1배부터 넘친다. 시험 글꼴(U1)에서는 1.0배부터 넘침. 넘친 숫자는 보이지 않아 두 휴대폰의 숫자가 "다르게" 보이고, 사용자가 중간자가 있다고 오해하거나 확인을 못 한다(이 화면의 유일한 목적). 개발 시험은 글자 크기를 바꿔 보지 않는다. | 줄마다 `FittedBox(fit: BoxFit.scaleDown)` 로 감싸거나, 폭이 모자라면 한 줄 2묶음 × 6줄로 바꾼다(`LayoutBuilder`). 시험: 320×640·`TextScaler.linear(2.0)` 에서 넘침 없음 + 12묶음 모두 화면 안. |
| 6 | A28-Q017, A28-Q056, A16-Q017, A29-Q094 | 중간 | app/lib/src/net/envelope_receiver.dart:610-616(`profile` 받기) | **상대가 이름을 소리 없이 바꿔 다른 친구를 흉내 낼 수 있다.** `profile` 은 아무 흔적 없이 `contacts.name` 을 바꾼다(방에 줄 없음, 옛 이름 기록 없음). 연결된 친구가 이름을 내 다른 친구 이름("엄마")으로 바꾸면 대화 목록에 같은 이름이 둘 보이고 어느 쪽이 진짜인지 알 길이 없다(안전 번호를 비교하지 않는 한). 명세가 정한 (제안)이지만 USER_TODO 1절의 확인 목록에는 "받는 쪽은 소리 없이 바뀜"이 없다(보내는 쪽 설명만 있음). | 사용자 결정 필요. 권장: 받는 쪽 방에 내용 없는 작은 회색 한 줄 "Mia → Mina"(S9a 캡처 줄과 같은 표시 줄, 만료 규칙 같음) 또는 최소한 USER_TODO 1절에 "상대 이름이 바뀌어도 방에 아무 표시 없음 — 사칭 가능" 항목을 넣어 사용자 확인을 받는다. |
| 7 | A28-Q092, A28-Q075, A24-Q071 | 낮음 | app/lib/src/features/pairing/pairing_service.dart:690-696(`close` 가 `_photos.close()` → `downloadsIdle` 기다림), app/lib/src/app_state.dart:582-596 | 모두 지우기가 **진행 중 사진 내려받기가 끝날 때까지(사진 하나 시간 한도 2분)** 기다린 뒤 서버 DELETE(최대 20초)를 보낸다. 그동안 표시 없는 시작 화면이 2분 넘게 보일 수 있어 사용자가 앱을 끄게 되고(문제 3), 지울 사진을 굳이 끝까지 받는다. | 지우기에서는 내려받기를 기다리지 말고 끊는다(문제 1 의 옛 클라이언트 닫기로 진행 중 GET 도 끊김). 필요하면 시작 화면에 작은 회색 한 줄("지우는 중", (제안)). |
| 8 | A27-Q053, A28-Q050 | 낮음 | app/lib/src/app_state.dart:571-613, app/lib/src/platform/push.dart | 모두 지우기가 기기의 FCM/APNs 토큰을 지우지 않는다. 새 신분이 같은 토큰을 다시 쓰므로, 서버 DELETE 가 실패한 경우(연결 없음) 서버는 옛 기기와 새 기기가 같은 휴대폰임을 토큰으로 이어 볼 수 있고(`SetPush` 가 옮김), 그 전까지 옛 친구들의 알림이 온다(USER_TODO 에 알림은 한계로 적혀 있음, 연결 가능성은 없음). | S11b 의 push 채널에 `deleteToken`(Android `FirebaseMessaging.deleteToken`, iOS 는 등록 해제 후 새 토큰)을 더해 지우기 ⑤ 뒤 부른다. 아니면 USER_TODO·처리방침에 한계로 적는다. |
| 9 | A28-Q056, A29-Q096, A28-Q054 | 낮음 | app/lib/src/l10n/app_en.arb:486(`deleteAllBody`)·498(`nameEditNote`)·539(`blockBody`)(ko 같음), web/contact/privacy.html:45 | 문구가 실제보다 강하다: ① 모두 지우기 "서버에서도 이 기기가 지워져요" — 연결이 없으면 지워지지 않고 사용자에게 알려 주지도 않는다 ② 이름 "서버에는 보내지 않아요"/처리방침 "It never goes to the server" — 이름은 암호화된 봉투(`hello`·`profile`)로 서버를 **거쳐** 간다(서버가 읽지 못할 뿐) ③ 차단 "이 사람의 메시지를 받지 않아요" — 내용 없는 "새 메시지" 알림은 계속 온다(한계로 문서화됨). | ① 연결이 없으면 "서버에 닿지 못했어요. 이 기기는 지웠고 서버에서는 90일 뒤 지워져요" 같은 한 줄을 이름 화면에(제안), 또는 대화상자 문구를 "서버에서도 지워요(연결이 없으면 90일 뒤)"로 ② "서버는 이름을 읽을 수 없어요"/"The server can't read it" ③ 사용자 확인 목록에 "알림은 올 수 있음" 문구 여부를 묻는다. |
| 10 | A08-Q054, A28-Q054, A28-Q056 | 낮음 | web/contact/privacy.html:24·51·56-57(영·한 같음) | 처리방침 초안의 정확성: ① ML Kit "앱이 할 수 있는 만큼 보내기를 꺼 두었어요" — USER_TODO 3절대로 실제 기기에서 `firebaselogging` 연결이 없는지 **아직 확인하지 않았다**(S10b 의 firebase-messaging 통로도 미확인) ② "신고" 절은 S11b 기능을 설명한다(이 PR 만으로는 없는 기능) ③ "누가 보냈는지 몰라요" — 서버는 저장하지 않지만 보내는 요청의 IP 는 요청 순간 서버·Cloudflare 가 본다. 서버 저장 표(PROTOCOL 3.3)·저장하지 않는 것·Cloudflare·Apple/Google·보관 기간(90일·24시간)은 코드와 같음을 확인했다. | ① 기기 확인 전까지 "끄도록 설정했어요(확인 중)" 또는 확인 뒤 확정 ② S11b 머지 전 공개하면 "신고" 절을 빼거나 S11b 와 함께 공개 ③ "저장하지 않아요"로 표현. 모두 USER_TODO "문구 최종 확인"에 이미 묶여 있으므로 사용자 확인 때 함께. |
| 11 | A28-Q064, A28-Q074 | 낮음 | app/lib/src/features/safety/safety_service.dart:235-240(차단 트랜잭션), app/lib/src/net/envelope_sender.dart:226-229(`_onSent` 는 `sending` 일 때만 `sent`) | 보내는 중(요청이 이미 나감)에 차단하면 메시지는 `failed`("보내지 못했어요")로 바뀌지만 실제로는 상대에게 배달된다. 사용자는 안 갔다고 믿는다. | 차단 트랜잭션 전에 그 방의 진행 중 보내기를 기다리거나(보내기 담당에 방 단위 멈춤), `_onSent` 가 `failed` 인 메시지도 `sent` 로 바꾸게 한다(차단 뒤 보낸 것으로 보여도 사실이므로). |
| 12 | A28-Q068, A28-Q085 | 낮음 | app/lib/src/features/safety/safety_service.dart:173-217 | 이름 바꾸기에서 내 정보를 저장한 뒤 방별 `profile` 을 outbox 에 넣기 전에 앱이 꺼지거나, 한 방의 `encryptAndSave` 가 실패하면 그 친구에게는 다음에 이름을 바꿀 때까지 새 이름이 가지 않는다(다시 시도 없음, 결과는 "저장됨"). 실패한 방은 명세의 한계로 적혀 있으나 "앱이 꺼진 경우"는 적혀 있지 않다. | 설정에 "이름 보낼 방 남음" 표시(예: `profile_pending` = 지금 이름)를 두고 시작·보내기 때 아직 안 넣은 방에 넣는다. 아니면 USER_TODO 한계 줄에 "저장 직후 앱이 꺼지면 친구는 옛 이름" 추가. |
| 13 | A30-Q113, A30-Q118, A28-Q113 | 낮음 | app/test/safety/(시험 이름), app/test/safety/delete_everything_test.dart, web/test/pages.test.mjs:1 | ① 명세 시험 이름 `safety_number_screen_matches_s2` 가 없다(엔진·화면 시험으로 나뉘어 덮음) ② 모두 지우기 시험은 진행 중 요청(가져오기·알림 등록)과의 경쟁, 지우기 중 꺼짐을 다루지 않는다 — 문제 1~3 이 잡히지 않은 까닭 ③ 큰 글자 시험이 없다(문제 5) ④ `pages.test.mjs` 머리 주석의 실행 명령 `node --test web/test/` 는 Node 22 에서 "Cannot find module" 로 실패한다(CI 는 `web/test/*.test.mjs` 로 맞게 돎). | ① 이름 맞추기 또는 명세 고치기 ② 문제 1~3 의 시험을 정식 시험으로(e2e 는 지연 `http.Client`) ③ 문제 5 시험 ④ 주석을 CI 명령과 같게. |

## 개발자가 짚은 위험별 결론

| 위험 | 결론 |
|---|---|
| e2e `HttpOverrides.global = null` | 문제 없음(위 설명) |
| 시트·대화상자가 열린 채 모두 지우기 | 설정은 대화 목록 위에만 열리고, 확인 대화상자를 닫은 뒤 `popUntil(isFirst)` → 지우기. 열린 채 남는 화면 없음 — 문제 없음 |
| 부분 실패 | 기기 안 지우기 실패 → 시작 실패 화면("처음부터 다시") — 좋음. **지우기 중 꺼짐은 이어지지 않음(문제 3)** |
| 서버 닿지 않음(서버 기기 90일) | 문서화된 한계대로 동작. 문구가 이를 말하지 않음(문제 9). **닿는데 응답이 늦을 때 기기가 되살아남(문제 1·2)** |
| 정말 다 지우는가 | DB·사진 폴더·보관함·첫 실행 짝·떠 있는 알림·알림 토큰 기록(DB) 지움. 사진 고르기 임시 파일은 시작 때 정리(S7). 기기의 FCM/APNs 토큰은 남음(문제 8) |
| 이름 바꾸기 부분 실패 | 내 정보 먼저 저장, 방별 실패는 건너뜀(한계 문서화). 꺼짐은 문서에 없음(문제 12) |
| 차단한 상대도 내용 없는 알림 | 문서화된 한계(PROTOCOL·USER_TODO). 차단 문구와 어긋남(문제 9), **사진 blob 은 남음(문제 4)** |
| 프로필 사칭·길이·유니코드 | 받는 쪽 `isValidName`(정리 결과와 같음, 1~30 코드 포인트, 120바이트, 제어·방향 바꿈 문자 거부, 보이지 않는 글자만 거부) — 좋음. **소리 없는 이름 바꾸기로 사칭 가능(문제 6)** |
| 안전 번호 정확성 | PROTOCOL 12장과 같고 두 기기에서 같은 숫자(`safety_number_matches_s2`), 묶음별 화면 읽기 — 좋음. **큰 글자에서 잘림(문제 5)** |
| 처리방침 정확성(PROTOCOL 3.3)·ML Kit | 표·열·보관 기간·저장하지 않는 것은 서버 코드(`store.go` 표 4개, 청소 90일, 초대 24시간)와 같음. ML Kit 문단은 미확인 사실 단정(문제 10) |
| 지원 메일 자리표시자 | `support@example.com` 이 두 페이지에 있고 USER_TODO 1절에 "바꾸기"가 있음 — 공개 전 사용자 몫(문제 아님) |
| 디자인(v2·(제안)·USER_TODO) | 설정 행·묶음·값·맨 아래 판 글자가 디자인과 같음, 톱니는 + 오른쪽, 강조 버튼은 이름 화면 하나, 색·장식 없음. 디자인에 없는 화면(이름·차단 목록·상대 메뉴·안전 번호·알림·사용법·모두 지우기)은 코드 머리 주석·arb 설명에 (제안), USER_TODO 1절에 모두 있음. 빠진 것: 받는 쪽 이름 바뀜 표시 없음(문제 6) |

## 고칠 목록 (②' 고침용, 우선순위 순)

1. (높음 1·중간 2·낮음 7) 모두 지우기에서 옛 ApiClient 를 먼저 닫고 새 클라이언트로 DELETE, 등록기 `stop()`, 가져오기 진행 중 기다리기/끊기, 내려받기 기다리지 않기 + e2e 시험(지연 DELETE 응답 + 동시 가져오기·토큰 등록) + PROTOCOL 줄 고침.
2. (중간 3) "지우는 중" 표시 파일과 부팅 때 이어서 지우기(또는 기기 안 먼저 지우기) + 시험.
3. (중간 4) 차단한 상대의 사진 blob 을 서버에서 지우기 + 시험.
4. (중간 5) 안전 번호 줄이 폭에 맞게(축소 또는 2묶음 줄) + 큰 글자 시험.
5. (중간 6) 받는 쪽 이름 바뀜 표시 여부를 사용자 결정으로 USER_TODO 1절에 올리고, 결정 전에는 권장안(내용 없는 표시 줄)을 (제안)으로.
6. (낮음 8~13) 고치거나 "보류: 이유"를 이 보고서에 적기.

## 처리 결과 (②' 고침, 고침 커밋 648e639)

| 번호 | 심각도 | 처리 | 무엇을 했나 | 시험 |
|---|---|---|---|---|
| 1 | 높음 | 고침 648e639 | `deleteEverything` 이 **맨 먼저 옛 `ApiClient` 를 닫는다**. `HttpApiClient.close()` 는 진행 중 요청을 모두 끊고(abort), 그 뒤 요청은 보내지 않으며(network 오류), 닫힌 뒤에는 `unknown_device` 에도 재등록하지 않는다. 그다음 받기·보내기를 멈추고(`SyncService.dispose` 가 도는 가져오기를 기다림), `DELETE /v1/devices/me` 는 **새 클라이언트**로 보낸다. `shutdown` 도 클라이언트를 먼저 닫음. PROTOCOL 3.1 "모두 지우기" 줄 고침 | `closed_client_never_reregisters`(단위), e2e `delete_everything_vs_inflight_fetch`(DELETE 응답 1초 지연 + 동시 가져오기 → `POST /v1/devices` 없음, 친구는 404), `delete_everything_stops_backend_before_server`(옛 클라이언트 닫기 → 멈춤 → 새 클라이언트 DELETE 순서). 검정 공격 D2 를 다시 돌려 5번 모두 재등록 없음 |
| 2 | 중간 | 고침 648e639 | `PushRegistrar.stop()`: 멈춘 뒤 `sync`·`askIfNeeded` 는 아무것도 안 하고, 도는 차례는 토큰을 받은 뒤·서명 전에 멈춘다. `_stopBackend` 가 부른다. 옛 클라이언트도 닫혀 있으므로 두 겹 | `push_registrar_stop_cancels_inflight`, e2e `delete_everything_vs_inflight_push_sync`(토큰 대기 중 지우기 → 등록 1번뿐, `/push` 요청 없음). D1 다시 돌려 통과 |
| 3 | 중간 | 고침 648e639 | 지우기를 시작할 때 앱 저장 폴더에 빈 표시 파일 `wipe_pending`(`FileWipeMarker`)을 먼저 쓰고, 기기 안을 다 지운 뒤 지운다. 부팅 때 표시가 있으면 받기·보내기·알림 등록 전에 저장소를 열어 열쇠가 있으면 새 클라이언트로 DELETE 한 번(재등록 없음) → 기기 안 지우기 → 이름 화면. 실패하면 시작 실패 화면, 표시는 남음. "처음부터 다시"도 성공하면 표시를 지움 | `delete_everything_killed_midway_resumes_at_boot`, `delete_everything_resume_wipe_failure_keeps_marker`, `delete_everything_marks_then_clears_and_drops_push_token`. D3 공격(표시 파일 실제 파일)을 다시 돌려 다시 켠 뒤 `NeedsName`, 서버 기기 줄어듦 |
| 4 | 중간 | 고침 648e639 | 받기에서 저장 결과가 `blocked` 이고 payload 가 `photo` 면 blob ID 를 `onPhotoBlobsDropped` 로 넘겨 서버에서 지움(내려받지 않음). PROTOCOL 11장 받기 5 | `blocked_peer_photo_blob_deleted`(3장 → 서버 blob 0, DELETE 만). B1 공격 다시 돌려 `blobs` 0행 |
| 5 | 중간 | 고침 648e639 | 안전 번호 묶음 폭을 지금 글자 크기로 재서 한 줄 4·3·2묶음 중 들어가는 가장 큰 수로(1묶음도 안 들어가면 그 묶음만 축소). 숫자를 자르거나 줄이지 않고 순서 그대로 | `safety_number_screen_matches_s2`(S2 엔진 숫자, 360dp×1.0·1.3, 320dp×1.6·2.0·3.2 — 넘침 없음, 12묶음 모두 화면 안, 읽는 순서). 고치기 전 코드에서는 다섯 경우 모두 실패함을 확인 |
| 6 | 중간 | 고침 648e639 ((제안), 사용자 결정 대기) | 받는 쪽에서 이름이 실제로 바뀌면 방에 메시지 행(종류 `renamed`, 내용 `{"from","to"}` 암호화, 만료 = 처리한 때 + 방 ttl)을 넣고 가운데 작은 회색 한 줄 "Mia changed their name to Mina"/"Mia 님이 이름을 Mina(으)로 바꿨어요", 목록 미리보기 "Name changed"/"이름이 바뀌었어요". 상대의 `delete` 는 `text`·`photo` 만 지우므로 이 줄은 지울 수 없음. PROTOCOL 8장 표·`profile` 줄, USER_TODO 1절에 "(제안, 결정 필요)"로 올림 | `peer_rename_line_shown_undeletable_and_expires`, `name_change_sends_profile_to_all`(줄 하나), `peer_renamed_line_in_room_and_list`(en·ko 화면), e2e `profile_change_two_devices` |
| 7 | 낮음 | 고침 648e639 | 1번 고침으로 옛 클라이언트를 닫으면 진행 중 사진 GET 도 끊겨 `downloadsIdle` 이 바로 끝난다(2분을 기다리지 않음). "지우는 중" 한 줄은 3번(이어서 지우기)이 있어 넣지 않음 | 1·3번 시험 |
| 8 | 낮음 | 고침 648e639 | 알림 채널에 `deleteToken` 추가(Android `FirebaseMessaging.deleteToken()`, iOS `unregisterForRemoteNotifications()`), 기기 안을 지운 뒤 부름. iOS 는 Apple 이 같은 토큰을 다시 줄 수 있어 한계로 PROTOCOL·USER_TODO 에 적음. 네이티브 파일이 바뀌었으므로 USER_TODO 8절 PR #15 줄에 빌드 미확인 추가 | `delete_everything_marks_then_clears_and_drops_push_token`, e2e push 시험(`tokenDeletes` 1). 네이티브는 이 환경에서 빌드 못 함 |
| 9 | 낮음 | 고침 648e639 | ① 모두 지우기 설명에 "(서버에 닿지 못하면 서버에서는 90일 뒤 지워져요)" ② 이름 "암호화해서 보내므로 서버는 읽을 수 없어요"/"…the server can't read it", 처리방침도 "서버를 거치지만 읽을 수 없고 남기지 않아요" ③ 차단 "이 사람의 메시지가 보이지 않아요"/"Their messages won't show" — 알림 문구 여부는 USER_TODO 확인 목록에 | arb·gen-l10n, 위젯 시험 통과 |
| 10 | 낮음 | 고침 648e639 (최종 문구는 사용자 확인) | ① ML Kit 문장 앞에 "(확인 중)/(Being checked)", 끄도록 설정했고 실제 기기에서 확인 중이라고 고침 ② "신고" 절에 "(다음 판에 들어올 기능 — 아직 앱에 없어요)" 표시 + 공개 전 S11b 가 없으면 절을 빼라는 HTML 주석 ③ "누가 보냈는지 몰라요" → "저장하지 않아요" | `node --test web/test/*.test.mjs` 9개 통과 |
| 11 | 낮음 | 고침 648e639 | `_onSent` 가 `failed` 인 글도 `sent` 로(서버가 받았으면 실제로 배달됨). PROTOCOL 11장 차단 줄 | 기존 보내기·차단 시험 통과(새 시험 없음 — 요청이 나간 뒤 차단하는 순간을 가짜 서버로 붙잡는 길이 없어 보류, 코드 한 줄 조건) |
| 12 | 낮음 | 보류 | 보류: 이유 — "이름 보낼 방 남음" 표시는 outbox·설정 키·시작 때 다시 넣기를 더하는 새 기능이고 결과는 다음 이름 바꾸기로 저절로 고쳐진다. 대신 USER_TODO 1절 이름 바꾸기 줄에 "저장 직후 앱이 꺼지면 친구는 다음 바꿀 때까지 옛 이름" 한계를 적음 | — |
| 13 | 낮음 | 고침 648e639 | ① 명세 이름 `safety_number_screen_matches_s2` 위젯 시험 추가 ② 진행 중 요청 경쟁·지우는 중 꺼짐 시험(단위·e2e) ③ 큰 글자·좁은 화면 시험 ④ `pages.test.mjs` 주석을 CI 명령 `node --test web/test/*.test.mjs` 로 | 위 시험들 |

고친 뒤 로컬 검사(CI 결제 문제 동안의 규칙): `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음, `flutter test` **688 통과**·26 건너뜀(e2e), 서버 `gofmt -l` 없음·`go vet` 통과·`go test -race ./...` 통과(서버 변경 없음), e2e(실제 Go 서버 `-config app/test/e2e/server-config.json -web-dir web`, 빈 포트) `flutter test test/e2e` **26개 통과**, web `node --test web/test/*.test.mjs` 9개 통과. 검정 공격 시험(`/tmp/s11-wide/repo/app/test/attack/`)도 다시 돌려 D1·D2·D3·B1·U1 모두 통과(공격 D2 의 시험은 모든 클라이언트가 한 `http.Client` 를 같이 써서 옛 클라이언트를 닫으면 새 DELETE 도 닫힌 것을 쓰므로, 정식 e2e 시험은 클라이언트마다 따로 만들고 기록만 같이 쓴다). Android/iOS 빌드는 이 환경에서 못 함 — `PushChannel.kt`·`Push.swift` 가 바뀌어 USER_TODO 8절 PR #15 줄에 적음.
