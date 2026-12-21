# S5 최종 검정 판정 (PR #8, 브랜치 `s5-pairing`)

- 판정: **통과** (머지)
- 대상 커밋: `7c15654`(넓은 검정 보고 처리 결과까지), 바탕 main `589a476`(S4 머지 뒤)
- 검정자는 앞 작업자(개발·넓은 검정·고침)의 설명을 믿지 않고 코드·시험을 직접 다시 확인했다.

## 확인 항목

| 항목 | 결과 | 근거 |
|---|---|---|
| (a) S5.md 완료 기준 | 충족 | e2e `pair_by_qr_two_devices`·`pair_by_invite_two_devices`·`invite_claim_second_person_fails`·`web_dir_serves_invite_page` 통과(실제 Go 서버 `-web-dir web`). Go `TestWebDir*`(internal/api/web_test.go) 통과. 웹 시험 7개 통과. Android·iOS 빌드는 아래 CI 절 참고 |
| (b) 넓은 검정 중간 2건이 실제로 고쳐졌는지 | 고쳐짐 | 1번: `pairing_service.dart` `isStaleQrCard` 를 `check`·`connect` 둘 다에서 봄(QR 카드만, 미래 issued 거부 안 함). 2번: `envelope_receiver.dart` `TooEarlyQueue`(opk 당 20·가져오기 당 50) + `tooEarlyWindow` 10분, 보내는 쪽 `envelope_sender.dart` 같은 방 순서 지킴(`blocked` 집합). 낮음 9건도 코드·문서로 처리된 것을 확인 |
| (c) 로컬 검사 | 모두 통과 | 아래 "로컬 검사" |
| (d) CI | 결제 문제로 시작 못 함 | 아래 "CI" |
| (e) 비밀·개인정보·디버그 코드 | 없음 | 변경분에 `print`·`debugPrint`·`log.Print`·열쇠·토큰 값 없음. 카드·링크 `toString` 숨김. 서버 정적 처리기 로그 없음 |
| (f) 사용자 확정 사항 | 어기지 않음 | 문서 변경에서 (확정) 줄을 지우거나 바꾼 곳 없음. 새 결정은 모두 (제안) 표시 + USER_TODO |

## 특히 본 것: too_early 10분 창과 outbox 순서 보장이 정상 메시지를 잃게 하지 않는지

- 서버는 받는 사람별 `rseq` 오름차순으로 준다(`server/internal/store/data.go`) → 보내는 쪽이 hello 를 먼저 서버에 올리면 받는 쪽도 hello 를 먼저 처리한다. 앱의 `fetchAllEnvelopes` 는 가져오기마다 `after=0` 부터 다시 읽으므로 ack 하지 않고 남긴 봉투도 다음 가져오기에 다시 온다.
- 10분 창은 `retryLater`(hello 아직 없음)일 때만 본다. hello 가 먼저 처리되면 같은 시작의 뒷 봉투는 opk 기록의 세션(`existingSession`)으로 바로 열려 창·상한과 상관없다.
- 직접 시험(커밋 안 함, 임시 파일로 돌리고 지움):
  - hello + 글 30통(opk 당 20 상한보다 많음)을 서버에 쌓고 **1시간 뒤** 가져오기 → 30통 모두 저장, 편지함 0.
  - hello + 글 120통(여러 페이지), **2시간 뒤** → 120통 모두 저장.
  - 글 2통이 hello 보다 먼저(창 안), 한 가져오기 → 2통 모두 저장.
- 보내는 쪽: 같은 방에서 앞 항목이 `nextTry` 를 기다리거나 실패하면 그 방 뒤 항목은 이번 차례에 보내지 않음. 예상 못 한 오류도 그 항목만 미루고 `blocked` 에 넣음 → 순서가 깨지지 않음. 다시 해도 소용없는 실패(404·507·400)로 hello 가 빠지면 뒤 글은 어차피 상대가 열 수 없으므로 잃는 것이 아님.
- 결론: 정상 흐름에서 메시지를 잃지 않는다. 아래 낮음 2건은 드문 경우이고 S6 에서 다룰 일로 남긴다.

## 새로 발견한 것 (높음 0 · 중간 0 · 낮음 2, 머지를 막지 않음 — S6 에 넘김)

| 번호 | 심각도 | 파일:줄 | 무엇 | 고칠 방법(S6) |
|---|---|---|---|---|
| F1 | 낮음 | app/lib/src/data/repos/outbox_repo.dart:111,126 (`orderBy: 'created, id'`), field_cipher.dart:21 | outbox 순서가 `created`(ms) 다음 **무작위** 행 ID 라, 같은 방에 같은 ms 로 두 항목이 들어가면 순서가 뒤바뀔 수 있다. S5 에서는 방마다 outbox 항목이 hello 하나뿐이라 해당 없음. S6 에서 연결 직후 글을 보내면 이론상 가능(그래도 받는 쪽 10분 창 안이면 hello 뒤에 다시 처리돼 전달됨). | outbox 에 늘어나기만 하는 순번 열(또는 SQLite `rowid` 순)로 정렬. 시험: 같은 ms 에 hello·글을 넣어도 hello 먼저 |
| F2 | 낮음 | app/lib/src/net/envelope_receiver.dart:220-225 | 같은 가져오기에서 hello 저장이 일시 오류(`failed`: DB 오류·`StaleSessionException`)로 미뤄지고, 뒤 글이 서버에 들어온 지 10분이 넘었으면 그 글은 `too_early` 로 남지 않고 버려진다(창 판단이 "hello 가 없음"과 "hello 저장이 잠깐 실패함"을 구별하지 않음). 저장 오류가 드물어 낮음. 또 창은 앱 시계(되감기 막는 최고 시각)와 offset(기기 시계 기준)을 섞어 쓰므로 앱 시계가 기기 시계보다 앞서 있으면 창이 짧아진다 — 역시 순서가 바뀐 경우에만 영향. | 이번 가져오기에서 `failed` 가 하나라도 있으면 `too_early` 를 창으로 버리지 말고 남김(상한은 그대로). 창 비교는 `server_ts` 와 `ServerTime.serverNowMs()` 로. |

## 로컬 검사 (CI 대신, 이 검정자가 직접 다시 돌림)

- app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 변경(119 파일), `flutter analyze` 문제 없음, `flutter test` **333 통과**·8 건너뜀(e2e, 아래에서 따로 돌림).
- server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` 전부 통과.
- e2e: CI 와 같은 명령으로 서버를 띄움(`-addr 127.0.0.1:8080 -db-path … -blob-dir … -config app/test/e2e/server-config.json -web-dir web`) → `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080` **8개 통과**. 서버 로그는 시작·종료 줄뿐.
- web: `node --test web/test/*.test.mjs` **7개 통과**.

## CI

- 커밋 `7c15654` 의 모든 작업이 "recent account payments have failed or your spending limit needs to be increased" 로 **시작조차 못 함**(`changes` 작업 실패, 나머지 건너뜀). 코드 때문에 실패한 작업은 없다.
- 작업 규칙 "CI가 결제 문제로 멈춘 동안의 규칙"(2026-12-21~)에 따라, 위 로컬 검사가 모두 통과했으므로 결제 실패만으로 불통과시키지 않는다.
- **Android/iOS 빌드는 이 환경에서 확인할 수 없다.** 네이티브 변경(AndroidManifest·build.gradle.kts·entitlements·Info.plist·InfoPlist.strings·pbxproj·xcconfig)은 읽어 검토했고(넓은 검정 보고의 검토와 같은 결론, 플랫폼 설정 시험 `manifest_app_links_camera_and_deeplinking_off`·`ios_entitlements_url_scheme_camera_text` 통과), `docs/USER_TODO.md` 8절 "CI 복구 후 확인"에 "PR #8 Android/iOS 빌드 미확인"이 이미 적혀 있다.

## 머지 순서

- 이 PR 은 S9a(PR #7)보다 먼저 머지한다. PR #7 은 이 머지 뒤 main 에 맞춰 다시 맞춰야 한다(충돌 가능 파일: AndroidManifest·Info.plist·pbxproj·USER_TODO 등).
