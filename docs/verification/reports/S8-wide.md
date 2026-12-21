# S8 넓은 검정 보고 (PR #13, 브랜치 `s8-timer-change`)

- 대상: `git diff origin/main...origin/s8-timer-change` (커밋 7642e26, 25개 파일), 명세 `docs/stages/S8.md`, `docs/PROTOCOL.md` 10장·11장 보내기 4·13장, 기준 `docs/verification/PERSPECTIVES.md`, 디자인 `contact-v2-3-시간-캡처-설정.png` 첫째, `contact-시간변경-요청-작게.png`.
- 검정자는 개발자 설명을 믿지 않고 코드를 직접 읽고, 의심 가는 것은 재현 시험을 짜서 돌렸다. 재현 시험은 `/tmp/s8-wide/`에 두고 돌릴 때만 `app/test/` 아래에 잠시 복사했다가 지웠다(커밋하지 않음).
- **CI 결제 문제**: 이 커밋의 GitHub Actions 는 `changes` 작업부터 "recent account payments have failed…"로 시작하지 못했다(코드 문제 아님, 다시 돌리지 않음). roles.md 규칙대로 CI 와 같은 검사를 로컬에서 모두 돌렸다:
  - app: `flutter gen-l10n` 뒤 `lib/src/l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 변경 없음, `flutter analyze` 문제 없음, `flutter test` **570 통과**·21 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet ./...` 통과, `go test -race ./...` 전부 통과(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 인자(`-config app/test/e2e/server-config.json -web-dir web`, 빈 포트 18089)로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **21개 통과**(`timer_e2e_test.dart` 포함).
  - web: `node --test web/test/*.test.mjs` 7개 통과.
  - 네이티브(android/·ios/) 변경 없음 → "Android/iOS 빌드 미확인" 항목 없음.
- 명세 시험 이름 대조: 34개 중 **`accept_after_cancel_arrived_does_nothing` 하나가 없다**(문제 3).

## 확인한 관점

| 부분 | 왜 | 확인 | 해당 없음 |
|---|---|---|---|
| A25 시간 변경 요청·수락 | 이번 PR 의 중심 | 120 | 42 |
| A23 대화방·보내기·받기·지우기 | `room_screen`·`room_controller`·`chat_service`(지우기 ttl) | 120 | 46 |
| A16 봉투 직렬화·검증 | `envelope_receiver` 의 `timer_*` 받기 | 120 | 48 |
| A17 기기 DB | `room_repo` `pending_from_me = 2` | 120 | 52 |
| A18 사라지기 엔진·Clock | 요청 줄 만료·sweep·다시 계산 타이머 | 120 | 50 |
| A21 친구 연결 | 카드·초대 링크 ttl = 설정 `default_ttl` | 120 | 50 |
| A28 설정 | "새 대화 기본 시간" 화면·저장 | 120 | 56 |
| A29 언어·디자인 값 | arb 17키, 시트·알약 모양 | 120 | 58 |
| A30 CI·문서 | PROTOCOL·S8·USER_TODO, 시험 | 120 | 54 |
| A22 대화 목록 | `ChatSummary` 에 요청 정보 추가 | 120 | 62 |
| A27 알림 | `timer_*` 도 보통 봉투처럼 "새 메시지" 알림 | 120 | 66 |
| **합계** | | **1,320** | **584** |

나머지 19개 부분(서버 A01~A13, A14·A15·A19·A20·A24·A26)은 이번 변경이 닿지 않아 보지 않았다(A15 는 받기 잠금 안에서 상태 기계를 부르는 순서만 확인 — 잠금 안에서 보내지 않음, 맞음). "해당 없음"은 부분마다 대상이 바뀐 코드에 없는 질문(서버 인증·암호 원시 연산·HTTP·스토어 규정 등)의 수다.

## 직접 공격·재현 시험

실제 DB 두 벌 + 메모리 가짜 서버 + 가짜 시계(`test/chat/chat_helpers.dart` 의 `pair`)로 돌렸다.

| # | 시험 | 결과 |
|---|---|---|
| R1 | 1시간 방. A 가 요청을 눌렀지만 서버가 50분 동안 받지 않음(지하철 등) → 50분 뒤 올라감 → B 가 받음 → 20분 더 지나 B 가 수락 | **어긋남 재현**: A 의 요청은 60분에 이미 만료돼 수락을 무시 → B 방 시간 24시간, A 는 1시간 (문제 1) |
| R2 | A 요청(1시간) → B 수락(날아가는 중) → A 취소 → A 곧바로 새 요청(7일) → 서로 받기 | **어긋남 재현**: 새 요청이 숨은 요청 칸을 덮어 B 의 수락을 무시 → B 1시간, A 24시간 (문제 4) |
| R3 | 7일 방. B 의 글이 3시간 늦게 서버에 올라감 → 5일 21시간 30분 뒤(남은 23.5시간) 모두에게서 지우기 | **재현**: 지우기 봉투 ttl = 1일 → 서버 만료가 대상 봉투보다 **2.5시간 먼저** (문제 2). S8 전(지우기 ttl = 방 ttl 7일)에는 일어나지 않던 일 |
| R4 | 받은 요청 알약, 320pt 폭, 아주 긴 이름, 글자 1·2배 | 넘침 없음, [수락] 누르는 영역 48 이상 (3배는 시험 틀 자체 Column 이 넘침 — 알약 문제 아님) |
| R5 | A 요청 → B 받음 → A 취소 → B 가 취소를 받는 도중 수락 | 수락이 먼저 저장되고 A 의 숨은 요청이 수락을 받아 **두 기기 같음**(취소-수락 엇갈림 설계대로). 트랜잭션 안 다시 읽기 경로(`timer_raced`)는 이 순서로는 타지 않음 |

## 확인했고 문제없는 것 (요약)

- 확정 사항: 줄이든 늘리든 상대 수락이 있어야 방 시간이 바뀜(`receiveAccept` 는 `req`·`to` 가 내 요청과 같을 때만), 수락 뒤 보내는 글부터 새 ttl(outbox 에서 기다리던 글은 옛 ttl — 시험 있음), 요청은 입력 줄 위 작은 알약 한 줄(큰 창 없음). 시트·알약 모양·문구는 디자인과 같고 차이는 모두 (제안)으로 USER_TODO 에 적힘.
- 위조·재전송: `timer_*` 는 세션(ratchet)으로만 열리고 처리한 봉투 ID 로 두 번 처리하지 않음. 상대가 할 수 있는 것은 (가) 요청을 계속 바꿔 보내기(매번 내가 눌러야 적용), (나) 내 요청을 내가 고른 값으로만 수락. 상대가 방 시간을 마음대로 바꾸는 길은 없음. 차단한 상대의 `timer_*` 는 `extra` 를 부르지 않아 적용 안 됨(시험 있음).
- `to` = 지금 ttl 인 받은 요청: 수락하면 `ep` 만 1 오르고 시간은 그대로 — 해가 없고, 한계(어긋남)를 다시 맞추는 길이라는 명세 의도와 맞음.
- 흔적: 숨은 내 요청은 원래 만료에 sweep 이 비움(만료 엔진 다음 타이머에 `pending_expires_at` 포함). 요청 ID·값만 있고 내용 없음. 로그에 아무것도 찍지 않음.
- 엇갈린 취소-수락: 수락이 이김(`pending_from_me = 2`) — R5 로 확인.
- DB 판 그대로(2), `pending_from_me` 에 CHECK 없음 확인. 새 대화 기본 시간은 카드·초대마다 읽고 opk `card_ttl` 과 같음.
- 알약: Stack + `Positioned.fill` 바탕, 버튼 `ConstrainedBox(min 48)` — 디자인처럼 작게 보이고 누르는 영역 48(시험 있음, R4).

## 문제 목록

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A25-Q066 (A25-Q065, A18-Q057) | **중간** | `app/lib/src/features/timer/timer_state.dart:207`, `app/lib/src/net/envelope_receiver.dart:530` | 요청한 쪽 요청 만료 = **누른 때** + ttl 인데, 받는 쪽 줄 만료 = **서버가 받은 때** + ttl. 요청 봉투가 늦게 올라가면(보낼 때 오프라인 — 흔함) 받는 쪽 줄이 최대 ttl 만큼 더 살아, 그 사이 수락하면 요청한 쪽은 무시하고 두 기기 방 시간이 어긋난다(R1). PROTOCOL 10장 "한계"는 "요청한 쪽이 만료보다 오래 꺼져 있는" 경우만 적어, 이 더 흔한 경우는 빠져 있다. 완료 기준 "두 기기 같은 결과"에 어긋남. | 요청 봉투가 서버에 올라간 순간(보내기 성공) 내 요청 만료를 `max(지금 만료, 올라간 때 + ttl)` 로 늘린다(같은 `msgId` 로 outbox 성공을 알 수 있음; 숨은 요청도 같게). 또는 받는 쪽 만료를 메시지와 다르게 짧게 잡을 근거가 없으므로 요청한 쪽을 맞추는 앞의 방법을 권함. 시험: R1 을 엔진 시험으로. PROTOCOL 10장 고침. |
| 2 | A23-Q050 (A23-Q057, A25-Q113) | **중간** | `app/lib/src/features/room/chat_service.dart:618` | 지우기 ttl 을 **보낸 쪽 만료**(`m.expiresAt`, 글을 쓴 때 기준) − 지금으로 잰다. 대상 봉투의 서버 만료는 **실제로 올라간 때** + ttl 이라, 대상이 늦게 올라갔으면 지우기 봉투가 대상보다 먼저 서버에서 사라질 수 있다(R3: 3시간 늦게 올라간 7일 글을 남은 23.5시간에 지우면 지우기 1일 → 2.5시간 먼저 사라짐). 그 사이 꺼져 있던 상대에게는 지운 글이 남는다. S8 전(지우기 ttl = 방 ttl)에는 방 시간을 줄이지 않는 한 늘 덮였으므로 **S8 이 만든 퇴행**. | 가장 간단하고 늘 맞는 값: 지우기 ttl = **대상 메시지의 ttl**(`m.ttl`). 지우기는 대상보다 늦게 올라가므로 `U_d + m.ttl ≥ U_t + m.ttl` 이 늘 성립(방 시간을 줄인 뒤도 덮음). 흔적을 줄이고 싶으면 대상이 실제로 올라간 때를 저장해 `올라간 때 + ttl − 지금` 으로 재야 한다. 시험 `delete_ttl_covers_target_after_ttl_shrink` 의 짧은 대상 기대값도 함께 고치고 R3 을 더한다. PROTOCOL 11장 보내기 4 고침. |
| 3 | A25-Q113 (A30-Q113) | **중간** | `app/test/timer/timer_engine_test.dart` (없음) | 명세 시험 `accept_after_cancel_arrived_does_nothing`(수락 트랜잭션 안에서 방을 다시 읽어, 그사이 취소가 도착했으면 아무것도 바꾸지 않음)이 없다. `_timerAction` 의 `timer_raced` 경로(`chat_service.dart:711~727`)를 어떤 시험도 타지 않는다(R5 는 반대 순서로 끝남). 완료 기준의 명세 시험 누락. | `StorageChatService` 에 시험용 걸쇠(첫 읽기와 저장 사이에 받기 한 번을 끼우는 훅)나 가짜 `EnvelopeStore` 로, 첫 읽기 뒤 취소를 저장시킨 다음 수락 → `noRequest`, outbox 에 수락 없음, ttl·ep 그대로를 확인. 요청·거절·취소 쪽의 `busy`/`noRequest` 경합도 한 개씩. |
| 4 | A25-Q068 (A25-Q065) | 낮음 | `app/lib/src/features/timer/timer_state.dart:201` | 숨은 요청은 새 요청을 막지 않는데, 칸이 하나라 취소 뒤 곧바로 새 요청을 보내면 숨은 요청이 덮인다. 그 전에 상대가 보낸 수락은 무시되어 어긋남(R2). PROTOCOL 10장 한계에 없는 경우. | DB 판을 올리지 않으려면 한계로 받아들이고 PROTOCOL 10장·USER_TODO 한계에 적는다. 아니면 숨은 요청이 있으면 새 요청 봉투보다 먼저 온 그 `req` 의 수락을 받아들이게, 새 요청 행에 옛 `req` 를 함께 두는 방법(열 추가 — DB 판 올림 필요). |
| 5 | A25-Q067 (A25-Q085, A25-Q069) | 낮음 | `app/lib/src/features/room/chat_service.dart:284`, `app/lib/src/net/envelope_receiver.dart:623` | 동시 요청에서 진 쪽 취소 신호는 받기 저장 뒤 스트림 이벤트로만 보내고 어디에도 기록하지 않는다. 받기 커밋과 취소 저장 사이에 앱이 죽거나 끝나면(`dispose` 가 `_lostCancels` 를 기다리지 않음) 영영 보내지 않는다. 그러면 이 신호가 막으려던 경우(이긴 쪽이 자기 요청을 취소하고 진 요청을 수락)가 그대로 어긋난다. 세 가지가 겹쳐야 해서 드묾. | 받기 트랜잭션 안에서 "보내야 할 취소 `req`"를 settings(또는 방 행)에 적고, 취소를 저장할 때 같은 트랜잭션에서 지운다. 시작·가져오기 뒤 남은 것이 있으면 보낸다(만료 = 그 방 ttl 안, 지나면 버림 — 흔적 없음). |
| 6 | A25-Q119 (A25-Q076, A23-Q093) | 낮음 | `app/lib/src/features/room/room_screen.dart:637~639` | 알약의 [수락]·[거절]·[취소] 결과를 버린다(`unawaited`). 세션 없음·저장 실패(`unavailable`)면 눌러도 아무 일도 없고 알림 한 줄도 없다. 누르는 동안 막지도 않음(두 번 눌러도 둘째는 `noRequest` 라 해는 없음). | 실패면 입력 줄 위 안내 한 줄(이미 있는 `_Notice.unavailable` 과 같은 방식)로 "보내지 못했어요" 를 보이고, 누르는 동안 버튼을 끈다. |
| 7 | A25-Q074 (A25-Q096) | 낮음 | `app/lib/src/features/room/room_screen.dart:460`, `app/lib/src/features/timer/timer_sheet.dart:99` | 시트는 열 때의 `busy`·`currentTtl` 을 그대로 쓴다. 열어 둔 사이 상대 수락·요청이 오면 "지금" 표시가 틀리고, 새 "지금" 값을 골라 보내면 `same` → "보내지 못했어요. 다시 시도해 주세요."(다시 해도 안 됨). `recipientGone` 도 같은 "다시 시도" 문구. | 시트를 `RoomController` 에 귀 기울이게(ListenableBuilder) 해 `busy`·지금 값을 따라가게 하고, `same` 이면 고른 것을 지우고, `recipientGone` 이면 시트를 닫거나 방의 "더 보낼 수 없어요" 문구를 쓴다. |
| 8 | A28-Q096 (A29-Q056) | 낮음 | `app/lib/src/l10n/app_en.arb:408`, `app_ko.arb:84` | "Applies to chats you start from now on." / "앞으로 새로 연결하는 대화에 적용돼요." — 실제로는 **내 QR·초대 링크로 시작한 대화**에만 적용되고, 내가 친구 QR 을 찍어 시작하면 친구 카드 ttl 이 쓰인다(PROTOCOL 5·7장). 사용자가 기본값을 바꿨는데 다른 시간의 방이 생겨 헷갈릴 수 있음. | 문구를 "내 QR·초대 링크로 새로 연결하는 대화에 적용돼요."/"Applies to new chats started from your QR or invite link." 처럼 고치고 USER_TODO (제안) 목록 문구도 맞춤. |
| 9 | A25-Q072 (A25-Q057) | 낮음 | `app/lib/src/features/room/chat_service.dart:697, 723` | 트랜잭션 안 다시 읽기가 처음 읽을 때의 `now` 를 그대로 쓴다. 잠금을 기다린 사이 받은 요청이 만료됐어도 수락이 나간다(보통 ms~초). 문제 1 과 겹쳐 어긋남 창을 조금 넓힘. | 트랜잭션 안에서 `_s.nowMs()` 를 다시 읽어 `alive` 판정만 새 시각으로 하고, 결과 신호 비교(`again.out != out`)는 그대로 둔다. |
| 10 | A25-Q016 (A16-Q016) | 낮음 | `app/lib/src/features/timer/timer_state.dart:338` | 받은 수락의 `ep` 를 상한 없이 `max` 로 받는다. 악의적 상대가 내 요청에 `ep = 0xFFFFFFFF` 로 수락하면, 이후 내가 수락할 때 `ep + 1` 이 u32 를 넘어 `encode` 가 실패(`unavailable`) → 그 방에서는 다시 수락할 수 없다. | `ep` 는 받은 쪽에서 `지금 ep + 1` 로만 올리거나(받은 값 무시), 받은 값이 `지금 + 1` 보다 크면 무시. |
| 11 | A29-Q101 | 낮음 | `app/lib/src/features/room/room_screen.dart:441~443` | 링 버튼에 이름(label)이 없고 `onTapHint` 만 있다. 링 값이 없을 때(`RemainingRing` 이 `ExcludeSemantics`) 화면 읽기는 이름 없는 "버튼"만 읽는다. 명세는 "버튼 + 'Change disappearing time'". 이를 확인하는 시험도 없음. | `Semantics(label: l10n.timerSheetTitle, button: true, …)` 로 이름을 주고(링 남은 시간은 value 로), 위젯 시험에 `find.bySemanticsLabel` 확인을 더한다. |
| 12 | A28-Q072 | 낮음 | `app/lib/src/features/settings/default_timer_screen.dart:78~93` | 빠르게 두 번 고르면(가→나) 가의 저장이 늦게 실패할 때 화면이 `before`(처음 값)로 되돌아가, 실제 저장된 나와 다르게 보인다. | 저장을 줄 세우거나, 실패 때 `store.load()` 로 다시 읽어 보인다. |
| 13 | A25-Q116 | 낮음 | `app/lib/src/features/timer/timer_sheet.dart:20`, `app/lib/src/features/room/room_screen.dart:33` | `timerKey` 와 `ttlKey` 가 같은 함수 두 벌. | 하나(예: `timer_state.dart` 옆)로 합치고 둘 다 그것을 쓴다(S7 머지 뒤에 하면 충돌이 적음). |

심각도별: **높음 0, 중간 3, 낮음 10.**

## 고칠 목록 (②' 고침 작업자용)

1. (중간·문제 1) 요청이 서버에 올라간 때로 내 요청 만료를 늘리기 + R1 엔진 시험 + PROTOCOL 10장.
2. (중간·문제 2) 지우기 ttl = 대상 `m.ttl`(또는 올라간 때 기준) + R3 시험 + PROTOCOL 11장.
3. (중간·문제 3) `accept_after_cancel_arrived_does_nothing` 시험(트랜잭션 안 다시 읽기 경로)을 실제로 타게 작성.
4. (낮음) 4·5 는 고치거나 PROTOCOL 10장 한계·보류 이유에 적기. 6~13 은 작은 화면·문구·정리.

## S7(PR #14)과 겹침 (짧게)

두 PR 이 함께 고치는 파일: `chat_service.dart`(지우기 경로 — S7 사진 지우기와 같은 함수일 수 있음), `envelope_receiver.dart`(`_saveInSession` 의 종류별 분기), `room_screen.dart`·`room_controller.dart`, `pairing_service.dart`, arb 두 개(둘 다 `ringDays` 뒤에 덧붙여 **글자 충돌 확실**), 만들어진 l10n 세 파일(머지 뒤 `flutter gen-l10n` 다시), `chat_fakes.dart`, `PROTOCOL.md`(11장 보내기 4), `USER_TODO.md`. 나중에 머지하는 쪽이 지우기 ttl(문제 2)과 사진 지우기가 함께 맞는지 다시 확인해야 한다.

## 처리 결과 (②' 고침, 커밋 b9a1385)

| 번호 | 심각도 | 결과 | 무엇을 했는지 · 시험 |
|---|---|---|---|
| 1 | 중간 | **고침** b9a1385 | 요청 봉투 payload `id` = `req`. 보내기 성공(`_onSent`)에서 메시지 행이 없고 같은 `req` 인 내 요청(보이는 것·숨은 것)이 살아 있으면 만료를 max(지금, min(`server_ts − offset + ttl`, 지금 + ttl))로 늘림(`RoomRepo.extendMyPending`) — 받는 쪽 요청 줄과 같은 규칙. 시험 `request_expiry_extends_from_upload_time`(R1: 이제 두 기기 24시간), `request_expiry_extends_hidden_too`. PROTOCOL 8·10·11장(보내기 2). |
| 2 | 중간 | **고침** b9a1385 | 지우기 ttl = 대상 메시지의 ttl(`deleteTtlFor(m.ttl)`, 모르면 7일). 시험 `delete_ttl_covers_late_uploaded_target`(R3: 지우기 봉투 서버 만료 ≥ 대상), `delete_ttl_is_target_ttl`, 기존 `delete_ttl_covers_target_after_ttl_shrink` 그대로 통과. PROTOCOL 11장 보내기 4, S8.md. |
| 3 | 중간 | **고침** b9a1385 | `StorageChatService.debugBeforeTimerSave`(시험용 걸쇠: 첫 판단 뒤·저장 트랜잭션 전)로 `timer_raced` 경로를 실제로 탐. 시험 `accept_after_cancel_arrived_does_nothing`(noRequest, outbox 그대로, ttl·ep 그대로, 상대도 그대로), `request_raced_by_incoming_request_busy`, `decline_raced_by_cancel_no_request`, `cancel_raced_by_accept_no_request`. 고치기 전 코드로 1·2번 시험이 실패함을 확인. |
| 4 | 낮음 | **보류** | 칸이 하나라 막으려면 옛 `req` 를 둘 열(DB 판 올림)이 필요하다. "취소 → 곧바로 새 요청 → 그 전에 상대가 이미 수락"이 겹쳐야 하고, 각 메시지는 제 ttl 로 사라져 약속은 지켜지며 다음 수락으로 다시 맞는다. PROTOCOL 10장 한계·USER_TODO 에 적음. |
| 5 | 낮음 | **일부 고침·보류** b9a1385 | 앱이 스스로 끝날 때(`dispose`)는 보내는 중인 진 쪽 취소 저장을 기다림. 받기 커밋과 취소 저장 사이(ms)에 강제 종료되는 경우는 보류: 기록하려면 settings 행 + sweep·시작 때 다시 보내기가 더 필요하고, 세 가지(동시 요청·이긴 쪽 취소 후 진 요청 수락·그 ms 사이 강제 종료)가 겹쳐야 함. PROTOCOL 10장 한계에 적음. |
| 6 | 낮음 | **고침** b9a1385 | 요청 줄 [수락]·[거절]·[취소]: 보내는 동안 버튼 끔, `unavailable` 이면 입력 줄 위 "보내지 못했어요. 다시 시도해 주세요." 한 줄(새 arb 없음, 기존 `timerFailed`). 시험 `request_line_failure_shows_notice`, `request_line_buttons_off_while_sending`. USER_TODO (제안). |
| 7 | 낮음 | **고침** b9a1385 | 시트가 `RoomController` 를 따라감(ListenableBuilder): "지금"·막힘이 바뀌고, 고른 값이 새 "지금"이면 고른 것을 지우며, 더 보낼 수 없게 되면 닫힘. 결과 `same` → 고른 것 지움(실패 문구 없음), `recipientGone` → 닫힘. 시험 `sheet_follows_room_changes`, `sheet_same_result_clears_pick`, `sheet_closes_on_recipient_gone`. |
| 8 | 낮음 | **고침** b9a1385 | 문구 "내 QR·초대 링크로 새로 연결하는 대화에 적용돼요." / "Applies to new chats started from your QR or invite link."(USER_TODO (제안) 함께). gen-l10n 다시 만듦. |
| 9 | 낮음 | **고침** b9a1385 | 트랜잭션 안 다시 판단을 `_s.nowMs()` 새 시각으로(보낼 신호 비교는 그대로). |
| 10 | 낮음 | **고침** b9a1385 | 수락 받기 `ep = max(지금, min(받은 ep, 지금 + 1))`. 시험 `accept_huge_ep_capped`. PROTOCOL 10장. |
| 11 | 낮음 | **고침** b9a1385 | 링 버튼 `Semantics(label: timerSheetTitle)`. 시험 `ring_has_screen_reader_label`. |
| 12 | 낮음 | **고침** b9a1385 | 저장을 한 줄로 세우고, 마지막 고른 것의 결과만 화면에 반영, 실패하면 실제 저장 값을 다시 읽어 보임. 시험 `default_timer_rapid_picks_failure_shows_stored`. |
| 13 | 낮음 | **고침** b9a1385 | `ttlKey` 하나(`timer_state.dart`)로 합치고 `room_screen.dart` 는 다시 내보냄(기존 시험 그대로). S7 머지 때 `room_screen.dart` 가져오기 줄이 겹칠 수 있음. |

고친 뒤 로컬 검사(CI 결제 문제로 로컬에서): `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` **586 통과**·21 건너뜀(e2e), server `gofmt -l` 없음·`go vet` 통과·`go test -race ./...` 통과, e2e(실제 서버 `-config app/test/e2e/server-config.json -web-dir web`, 포트 18097) **21 통과**, web `node --test web/test/*.test.mjs` 7 통과. 네이티브(android/·ios/) 변경 없음.
