# S10a 최종 검정 (PR #10, 브랜치 `s10a-push-server`)

- 판정: **통과**
- 검정한 코드: `e0448be`(②' 고침 + 넓은 검정 보고)에 main 을 합친 `8e31eea`(S6a `3a2bdab`, S6b 계획 확인 `07b0393`).
- 앞 작업자(개발·넓은 검정·고침)와 따로, 코드를 직접 읽고 검사를 직접 다시 돌려 판정했다.

## main 합치기
- S6a(PR #9)가 main 에 들어가 `docs/PROTOCOL.md` 가 양쪽에서 바뀌었다. S10a 는 3.2·3.5, S6a 는 7·8·11·13장을 고쳐 git 이 저절로 합쳤다(충돌 없음). 합친 뒤 3.2 PUT 줄(같은 토큰 지우기·APNs 소문자·토큰을 아는 기기 문제)과 3.5 전체가 S10a 내용 그대로이고 S6a 절도 그대로임을 눈으로 확인했다.
- 그 사이 main 에 올라온 S6b 계획 확인 문서(`docs/stages/S6.md`, `docs/USER_TODO.md`)도 합쳤다. S10a 는 이 두 파일을 건드리지 않는다.
- S6a 는 `server/` 를 건드리지 않았다(앱 DB "2판"은 앱 쪽 DB 이고 서버 DB 판과 따로다).

## 확인 결과

| 항목 | 결과 |
|---|---|
| (a) S10.md S10a 완료 기준 | 명세 시험 31개 + 고침 시험(`TestSetPushUsesTokenIndex`, `TestMigrateV2ToV3`, `TestAPNsTokenLowercased`, `TestAPNsInvalidProviderTokenDoesNotChurn`, `TestOAuthFailureBacksOff`, `TestFCM401DoesNotChurn`, `TestAuthPauseClockBackwards`, `TestFCM500WithUnregisteredKeepsToken`, `TestCoalesceFutureEntriesPruned`, `TestQueueFullLoggedWhileRunning`)이 모두 있고 초록. 외부 라이브러리 추가 없음(go.mod·go.sum 변경 0줄). 알림 설정 없이 기존 서버 시험·앱 e2e 그대로 통과. PROTOCOL 3.2·3.5 같은 PR 에서 고침. |
| (b) 넓은 검정 중간·낮음 처리 | 중간 1건(1번)과 낮음 7건을 코드로 확인 — 아래 두 절. 8번은 지시대로 문서 처리(PROTOCOL 3.2·`SetPush` 주석). |
| (c) 로컬 검사 직접 실행 | 아래 "로컬 검사". 모두 통과. |
| (d) CI | 모든 작업이 결제 문제로 시작하지 못함(`changes` 주석: "The job was not started because recent account payments have failed or your spending limit needs to be increased"). 나머지는 건너뜀, `ci-ok` 실패. **코드 때문에 실패한 작업은 없다.** 규칙("CI가 결제 문제로 멈춘 동안")대로 로컬 검사로 대신하고 이것만으로 불통과시키지 않는다. |
| (e) 비밀·개인정보·디버그 코드 | 저장소에 열쇠 파일·PEM 없음(시험 열쇠는 시험 중에 만듦). 로그는 종류 낱말·상태·걸러진 이유뿐(`TestPushLogsNoSecrets`). `fmt.Print`·임시 코드 없음. |
| (f) 사용자 확정 사항 | 알림 본문에 내용·보낸 사람·ID 없음(약속 그대로), 서버가 새로 저장하는 개인정보 없음(이미 있던 `push_kind`·`push_token` 열만 사용), 암호 원시 연산 직접 구현 없음(`ecdsa.SignASN1`·`rsa.SignPKCS1v15`). 앱·화면·디자인 변경 없음. |

### 서버 DB 판 2 → 3 이전 (특히 봄)
- `schemaV3` 은 `CREATE INDEX devices_push_token ON devices(push_token) WHERE push_token IS NOT NULL` 한 문장이고, 기존 이전 틀(`migrateStep`: 판마다 한 트랜잭션, 그 안에서 `user_version` 올림)을 그대로 탄다. 색인 만들기가 실패하면 판도 안 올라가고 되돌려진다.
- 표 모양·데이터는 바뀌지 않는다(색인만). 유일 색인이 아니므로 기존 DB 에 같은 토큰이 여러 기기에 있어도 이전이 실패하지 않는다.
- `push_token = ?` 조건은 SQLite 가 `IS NOT NULL` 을 뜻하는 것으로 알아 부분 색인을 탄다 — `TestSetPushUsesTokenIndex`(EXPLAIN QUERY PLAN)로 확인.
- **실제 실행파일로도 확인**: main(`3a2bdab`) 서버로 새 DB(판 2)를 만들고 멈춤 → 이 브랜치 서버로 같은 DB 를 열어 정상 시작·종료(판 3) → 다시 main 서버로 열면 "이 서버보다 새 판의 DB" 로 시작하지 않음(종료 코드 1). 이는 기존 설계(내려가는 이전 없음, `ErrNewerSchema`)와 같다. 서버는 백업을 두지 않으므로 예전 판으로 되돌리려면 DB 를 지우고 새로 시작해야 한다 — 알림 토큰·받을 봉투가 사라지지만 앱은 다시 등록한다. 낮음 기록(아래 메모 1).
- 판 2 이전 시험 `TestMigrateV1ToV2` 는 끝 판을 `SchemaVersion` 으로 보게 고쳤고, `TestNewerSchemaRefused` 도 `SchemaVersion+1` 로 바뀌어 다음 판에서도 맞다.

### 인증 실패 때 다시 보내기 동작 (특히 봄)
- APNs(`apns.go`): 403 `ExpiredProviderToken`·`InvalidProviderToken` 이면 첫 시도에서만 `refreshAfterAuthError` — 다른 일꾼이 이미 JWT 를 바꿨으면 그것으로, 그 JWT 가 20분 이상 됐거나 시계가 거꾸로 갔으면 새로 만들어 **한 번** 다시. 20분이 안 됐으면 다시 보내지 않고 쉬기 시작. 두 번째 실패도 쉬기. Apple 의 "20분보다 자주 바꾸지 말 것"을 지킨다. 정상 갱신(50분)은 `token()` 이 미리 한다.
- FCM(`fcm.go`): 401 이면 같은 방식으로 접근 토큰을 받은 지 1분 넘었을 때만 버리고 한 번 다시. OAuth 실패(취소 말고 — 연결 실패·시간 초과·거절 모두)도 쉬기를 시작해 알림마다 Google OAuth 를 부르지 않는다. 쉬는 중인지 세마포어 앞뒤로 두 번 확인한다(기다리는 사이 다른 일꾼이 실패한 경우).
- 쉬기(`pause.go`): 1분 → 두 배 → 최대 20분, 성공(200) 한 번이면 처음으로. 이미 쉬는 중이면 길이를 다시 늘리지 않아 일꾼 4개가 동시에 실패해도 한 단계만 오른다. 시계가 뒤로 가 남은 시간이 쉬는 길이보다 길어 보이면 쉬기를 끝난 것으로 본다(하루 멈춤 막음). 쉬기는 APNs 운영·개발 주소가 함께 쓰는데, 같은 열쇠·Team ID 를 쓰므로 맞다.
- 잃는 것은 쉬는 동안의 알림뿐이다(앱은 열 때 가져옴 — PROTOCOL 3.5 "다시 보내기 없음"과 같은 생각). 일시적인 OAuth 연결 실패로도 FCM 이 최대 1분(이어지면 더) 쉬는 것은 명세(PROTOCOL 3.5 "OAuth 실패(취소 말고)")가 정한 동작이다.
- 시험 `TestAPNsInvalidProviderTokenDoesNotChurn`(일 10개 → 요청 1·JWT 1), `TestAPNsExpiredProviderTokenRetriesOnce`(오래된 JWT 면 한 번 다시), `TestOAuthFailureBacksOff`, `TestFCM401DoesNotChurn`, `TestFCM401RefreshesOnce`, `TestAuthPauseClockBackwards` 를 읽고 돌려 확인.

### 그 밖의 고침 확인 (넓은 검정 3~7번)
- 3번: FCM 은 `404 && UNREGISTERED || 403 && SENDER_ID_MISMATCH` 일 때만 지움(`fcm.go`).
- 4번: `pruneLocked` 가 미래 항목(`now.Before(at)`)도 지움. Notify 의 묶기 확인은 `d >= 0` 일 때만 버리므로 미래 항목 기기도 보낸다.
- 5번: 넘침 갈래에서 잠금을 푼 뒤 `queue_full` 로그(1분 한 번), 종료 로그는 꽉 참 수(`full`)만.
- 6번: README "알림 켜기"에 프록시 환경 변수를 쓰지 않는다는 줄 있음.
- 7번: `handlePutPush` 가 `apns`·`apns_sandbox` 토큰만 소문자로 바꿔 저장(FCM 은 그대로 — 대소문자 구분 토큰).

## 로컬 검사 (2026-12-21, 합친 `8e31eea`)
- server: `go version` = go1.27.5, `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` 모든 패키지 통과, `GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build` 성공. govulncheck 는 이 환경에서 `vuln.go.dev` 에 나갈 수 없어 돌리지 못함(의존성 추가 없음 — CI 복구 뒤 CI 가 돌림).
- app(합친 S6a 코드 포함): `flutter gen-l10n` 뒤 `lib/src/l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 changed, `flutter analyze` 문제 없음, `flutter test` 412개 통과(~15 건너뜀은 기존 플랫폼 표시 시험).
- e2e: 서버를 빌드해 빈 포트(127.0.0.1:44173)에 `-config app/test/e2e/server-config.json -web-dir web` 로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **15개 통과**(S6a 대화 e2e 포함). 서버 로그: `알림: APNs 꺼짐, FCM 꺼짐`, 종료 순서 http → 배달 → 알림 → 청소 → DB 닫음. 값·ID 없음.
- web: `node --test web/test/*.test.mjs` 7개 통과.
- 이 PR 은 `app/android`·`app/ios` 를 건드리지 않아 Android/iOS 빌드 확인 대상이 아니다.

## 새로 찾은 것
- 높음 0 · 중간 0.
- 메모 1(낮음, 고치지 않아도 됨): DB 판이 3이 되어 예전 서버 실행파일로 되돌리면 시작하지 않는다(기존 설계). 서버 README 에 "예전 판으로 되돌리려면 DB 를 지우고 시작"을 언젠가 한 줄 적으면 좋다.
