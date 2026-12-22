# S11a 최종 검정 (PR #15, 브랜치 `s11-safety-settings`)

판정: **통과** (고침 1회 — 새로 찾은 중간 1건을 이 검정에서 고치고 검사를 다시 돌림)

- 기준: `docs/stages/S11.md`(S11a), `docs/verification/reports/S11a-wide.md`(처리 결과 표, 고침 648e639·3645384), `docs/PROTOCOL.md` 3.3·7·8·11·12장, 서버 코드(`server/internal/store`).
- 검정자는 앞 작업자의 설명을 믿지 않고 코드를 직접 읽고, 검사를 직접 다시 돌렸다.

## main 합치기

- 최신 main(1acade6, S9 계획 확인 문서)을 합침(b326a91). 충돌 없음(`docs/stages/S9.md` 만 바뀜). `flutter gen-l10n` 을 다시 돌려 생성 파일 변경 없음.

## (a) 명세 완료 기준

- S11a 할 일 체크 목록을 코드와 대조: 설정 화면·톱니, 이름 바꾸기(`profile` 보내기·받기, 차단·peer_gone 방 제외), 차단·해제·목록·`CardBlockedFriend`, 상대 메뉴, 안전 번호, 알림 안내·사용법, 처리방침 열기·판 글자, 모두 지우기, 웹 두 페이지 — 모두 있음.
- 명세 시험 이름(위젯·엔진·e2e·web)이 모두 있음(`safety_number_screen_matches_s2` 포함).
- "네이티브 파일 변경 없음" 기준은 넓은 검정 8번 고침으로 **의도적으로** 바뀌었다(`PushChannel.kt`·`Push.swift` 에 `deleteToken`). 아래 (네이티브)에서 직접 읽어 검토했고, USER_TODO 8절 PR #15 줄에 빌드 미확인이 적혀 있다.

## (b) 넓은 검정 높음·중간 고침 확인 (코드로)

| 번호 | 확인 |
|---|---|
| 1 높음 | `deleteEverything` 이 `_set(Booting)` → 표시 쓰기 → **옛 `ApiClient.close()`** → `_stopBackend`(실시간·폴링·보내기 멈춤, 가져오기 기다림) → **새 클라이언트**로 `deleteMe`(20초 한도) → DB 닫기 → `_wipeLocal` 순서. `HttpApiClient` 는 닫힌 뒤 재등록하지 않음(`closed_client_never_reregisters`). e2e `delete_everything_vs_inflight_fetch` 통과 — 고쳐짐 |
| 2 중간 | `PushRegistrar.stop()` 이 멈춤 표시 후 토큰을 받은 뒤·서명 전에 멈춤, `_stopBackend` 가 부름(기다리지 않지만 옛 클라이언트가 닫혀 있어 보낼 수 없음 — 두 겹). e2e `delete_everything_vs_inflight_push_sync` 통과 — 고쳐짐 |
| 3 중간 | `FileWipeMarker`(앱 저장 폴더의 빈 `wipe_pending`, `flush: true`)를 맨 먼저 쓰고, 부팅 `_boot` 가 다른 일보다 먼저 `_resumeWipe`(DELETE 한 번·재등록 없음 → 기기 안 지우기 → 표시 지움). 읽기 실패는 "있음"으로 봄. "처음부터 다시"도 표시를 지움. 시험 `delete_everything_killed_midway_resumes_at_boot` 등 통과 — 고쳐짐 |
| 4 중간 | 받기에서 `saved.blocked && payload is PhotoPayload` 면 `_onPhotoBlobsDropped([blob])`. 시험 `blocked_peer_photo_blob_deleted` 통과 — 고쳐짐 |
| 5 중간 | 폭을 재서 한 줄 4·3·2·1묶음. **그러나 재는 글꼴이 그리는 글꼴과 달랐다 → 아래 새 문제 F1 로 고침** |
| 6 중간 | 이름이 실제로 바뀌면 `renamed` 행(내용 `{"from","to"}` 암호화 저장, 만료 = 처리 시각 + 방 ttl, 같은 msg_id 중복 없음), 상대의 `delete` 는 `kinds: text·photo` 로만 찾아 이 줄을 지울 수 없음, 차단한 상대는 `extra` 가 불리지 않아 이름도 줄도 바뀌지 않음, 읽지 못한 줄은 숨김. USER_TODO 1절에 "(제안, 결정 필요)". 남용: 줄 수는 상대가 보내는 `profile` 수만큼(글을 보내는 것과 같은 정도) — 문제 아님 |

낮음 7~11·13 고침 확인, 12 보류 이유(USER_TODO 에 한계로 적음) 타당.

## 새로 찾은 문제와 처리

| 번호 | 심각도 | 파일 | 문제 | 처리 |
|---|---|---|---|---|
| F1 | **중간** | `app/lib/src/features/safety/safety_number_screen.dart` `_grid` | 한 묶음 폭을 `TextPainter(style: _digits)` 로 쟀는데 이 스타일에는 글꼴이 없어 **기기 기본 글꼴(Android Roboto 등)**로 잰다. 화면의 `Text` 는 테마 글꼴 **Inter** 로 그린다. Inter 숫자가 더 넓어(20pt 5자리 약 69.8 vs Roboto 약 61) 흔한 360dp Android·보통 글자 크기에서도 4묶음(실제 약 327 > 쓸 수 있는 312)을 골라 **넓은 검정 5번과 같은 넘침**이 다시 난다. 시험 기본 글꼴은 Inter 보다 넓어서 시험에서는 드러나지 않았다 | 고침: 잴 때와 그릴 때 모두 `DefaultTextStyle.of(context).style.merge(_digits)`(= Inter), 폭은 올림. 새 시험 `app/test/safety/safety_number_real_font_test.dart` — Inter 를 실제로 불러와 360·375·320dp 넘침 없음 + 400dp 에서 한 줄 4묶음(Inter 로 재야만 나오는 결과). 고치기 전 코드에서 400dp 시험이 실패함을 확인 |
| F2 | 낮음 | `web/contact/privacy.html` "On your phone" | "iPhone 에서는 캡처하면 상대에게 알려요" — 상대에게 알리는 기능은 S9b(아직 머지 안 됨) | 고침: "화면 녹화를 가리고(S9a), 캡처 알림은 다음 판" 으로. USER_TODO 1절 웹 항목에 S9b 머지 뒤 되돌리라고 적음 |

## 모두 지우기 — 정말 다 지우는가 (직접 읽음)

- 기기: 비밀 보관함 전부(신분 열쇠·db_key) → 첫 실행 표시 → `db/` → `media/`(받은 사진) → 알림 토큰 버리기(`deleteToken`) → 떠 있는 알림 지우기 → `wipe_pending` 지우기. 사진 고르기 임시 파일은 고른 직후 지우고 남은 것은 앱 시작 때 `cleanTemp`. 메모리 이미지 캐시는 디스크에 남지 않음.
- 서버: `DeleteDevice` 한 트랜잭션에서 그 기기 앞 `envelopes`·`blobs`(+파일)·`invites`·`devices`(알림 토큰 포함) 삭제.
- 경쟁·꺼짐: 위 1~3번. `deleteEverything` 은 `_wiping` 으로 한 번만. 표시를 쓰기 전에 꺼지면 아무것도 지우지 않은 상태(그대로 Ready) — 사용자가 다시 누르면 됨.

## 네이티브(빌드 못 함 — 읽어서 검토)

- `PushChannel.kt` `deleteToken`: 이미 import 된 `FirebaseApp`·`FirebaseMessaging`, 기존 `OnceReply`·`main`·`TOKEN_TIMEOUT_MS` 재사용. Firebase 없음·예외·10초 초과 모두 `null` 한 번만 답함(`OnceReply`). `deleteToken()` 은 Task<Void> — `addOnCompleteListener` 는 메인 스레드. 로그 없음. 문제 없음.
- `Push.swift` `deleteToken`: 채널 처리기는 메인 스레드, 기다리던 토큰 요청을 `finishToken(nil)` 로 끝낸 뒤 `unregisterForRemoteNotifications()`, `result(nil)` 한 번. 새 신분이 나중에 `registerForRemoteNotifications()` 를 다시 부르면 다시 등록됨(Apple 동작). 같은 토큰이 나올 수 있는 한계는 PROTOCOL·USER_TODO 에 있음.
- Dart `MethodChannelPush.deleteToken` 은 채널 오류를 삼킴, `FakePush.tokenDeletes` 로 시험.

## 처리방침 정확성

- 저장 표 4개·열 이름이 PROTOCOL 3.3 과 서버 스키마(판 1 + 판 2 `next_seq`·`rseq`)와 같음. 보관 기간(받음/만료, 90일 미사용, 초대 1회·24시간), 저장하지 않는 것, 메모리 요청 제한(HMAC IP), Cloudflare·Apple·Google, 모두 지우기 설명이 코드와 같음. ML Kit "(확인 중)", 신고 "(다음 판)" 표시 있음. F2 고침.

## 디자인·문구·(제안)

- 설정 행·묶음·값·판 글자는 디자인과 같고, 색은 회색·#2C2C2C 만, 강조 버튼은 이름 화면 "저장" 하나. 디자인에 없는 화면·줄(이름·차단 목록·상대 메뉴·안전 번호·알림·사용법·모두 지우기·이름 바뀜 줄)은 코드 머리 주석에 (제안), USER_TODO 1절에 모두 있음. 화면 글자는 arb 에만(en·ko 짝 맞음).
- PROTOCOL 8장 `profile`·`renamed`, 11장 차단, 3.1 모두 지우기 줄이 코드와 같음.

## (c) 로컬 검사 (CI 결제 문제 동안의 규칙, F1·F2 고친 뒤 기준)

- app: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음, `flutter test` **692 통과**·26 건너뜀(e2e).
- server: `gofmt -l` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` 모두 통과(이 PR 은 서버를 바꾸지 않음).
- e2e: CI 와 같은 명령으로 서버를 빈 포트에 띄움(`-config app/test/e2e/server-config.json -web-dir web`, `/contact/privacy.html` 200 확인) → `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **26개 통과**.
- web: `node --test web/test/*.test.mjs` **9개 통과**.

## (d) CI

- GitHub Actions 는 결제 문제("recent account payments have failed or your spending limit")로 작업을 시작하지 못하는 상태다. roles.md 규칙대로 위 로컬 검사로 대신했고 **CI 결제 실패만으로 불통과시키지 않는다**. 코드 때문에 실패한 CI 작업은 없다.
- Android/iOS 빌드는 이 환경에서 못 함 → `docs/USER_TODO.md` 8절 "PR #15 Android/iOS 빌드 미확인"(새 플러그인 + `deleteToken`)에 남김.

## (e)(f)

- 비밀·개인정보·디버그 코드(print·debugPrint·TODO) 없음. 지원 메일은 자리표시자 `support@example.com`(USER_TODO).
- 사용자 확정 사항(휴대폰 분실 = 친구 목록 사라짐, 안 읽은 메시지 조용히 사라짐, v2 디자인, 영어 기본 + 한국어)을 어기지 않음.

## 사용자에게 남는 것

- USER_TODO 1절: S11a (제안) 화면·문구 확인, 특히 **상대 이름 바뀜 줄을 둘지 결정**, 처리방침 최종 문구·지원 메일 주소.
- USER_TODO 8절: CI 복구 뒤 PR #15 Android/iOS 빌드, 실제 기기에서 모두 지우기 뒤 알림이 다시 오는지.
