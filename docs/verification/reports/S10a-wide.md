# S10a 넓은 검정 보고 (PR #10, 브랜치 `s10a-push-server`)

- 대상: `git diff origin/main...origin/s10a-push-server` (커밋 e57efeb, 23개 파일), 명세 `docs/stages/S10.md` S10a, `docs/PROTOCOL.md` 3.2·3.5, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 코드를 고치지 않았다. `server/internal/push/`(push·apns·fcm·jwt·client·secret)·`config.go`·`store/data.go`·`run.go`·`contact-server.service`·`deploy/README.md`·PROTOCOL 차이는 한 줄씩 읽었고, 시험 파일 9개는 이름과 확인 내용을 명세와 대조했다.
- **로컬 재실행**(CI 가 결제 문제로 작업을 시작하지 못함 — `changes` 작업 주석: "recent account payments have failed…", 나머지는 건너뜀 → `ci-ok` 실패. 코드 실패 아님):
  - server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` **모든 패키지 통과**(push·config·store·cmd 포함).
  - e2e: 서버를 직접 빌드해 **빈 포트**(127.0.0.1:58283)에 `-web-dir web`·`app/test/e2e/server-config.json` 으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **8개 통과**. 서버 로그에 `알림: APNs 꺼짐, FCM 꺼짐` 한 줄(값 없음) 확인.
  - web: `node --test web/test/*.test.mjs` 7개 통과(이번 PR 은 web 을 건드리지 않음).
  - app: 이번 PR 은 `app/` 을 건드리지 않아 CI 경로 필터상 app 작업은 돌지 않는다(e2e 로 서버-앱 연동만 확인). 네이티브 파일 변경 없음 → Android/iOS 빌드 확인 대상 아님.
- 명세 시험 이름 대조: S10a 시험 31개 모두 있음(`TestAPNsRequestShape` … `TestDeployServiceHardening`). 보탬: `TestFCMOAuthFailureKeepsToken`, `TestClearPushIfOnlySameToken`, `TestRunPushStartupLog`, `TestRunPushBadSecretExit2`.
- **직접 짠 확인 시험**(`/tmp/s10a-probe`, 저장소 사본, 커밋하지 않음): 인증 실패 되풀이, 오류 응답 14가지(APNs·FCM), `.p8` 모양 4가지, 대기열 넘침, 시계 뒤로 가기·튐, 10만 기기 `SetPush` 시간.

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 5개 × 120 = **600개 관점**.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A11 서버 알림 발송(APNs/FCM) | 이번 PR 의 본체 | 82 | 38 |
| A13 서버 설정·시작·종료·배포 파일 | 설정 확인 규칙, `${CREDENTIALS_DIRECTORY}`, 시작·종료 순서, systemd 두 줄 삭제, README | 44 | 76 |
| A12 서버 SQLite 저장·이전 | `SetPush` 트랜잭션·`ClearPushIf` 조건부 지우기 | 18 | 102 |
| A01 서버 기기 등록·삭제 API | `PUT /v1/devices/me/push` 동작 바뀜(같은 토큰 다른 기기 지움) | 16 | 104 |
| A09 서버 실시간 연결(WebSocket) | 배달 고루틴이 부르는 Notify 가 막히지 않아야 함 | 10 | 110 |
| **합계** | | **170** | **430** |

해당 없음의 대부분은 앱 화면·디자인·언어·스토어 질문(Q087~Q112)과, 이번 변경에 없는 봉투·blob·초대 경로다.

## 요청받은 항목별 확인 결과(요약)

| 항목 | 결과 |
|---|---|
| 알림 본문에 내용·보낸 사람·기기 ID 없음 | APNs 본문은 상수 `{"aps":{"alert":{"loc-key":"NEW_MESSAGE"},"sound":"default"}}`, 헤더 7개(authorization·topic·push-type·priority·collapse-id·expiration·content-type)에 ID 없음, 주소에는 기기 **푸시** 토큰(16진 확인)만. FCM 본문은 `token`·`data{"k":"n"}`·`android{priority,ttl,collapse_key}` 뿐, `notification` 없음. `apns-id` 안 보냄. 시험 `TestPushPayloadHasNoIDs` 확인. 문제 없음. |
| JWT 서명(ES256, 키 형식) | `ecdsa.SignASN1` → ASN.1 풀기 → r·s 각 32바이트 `FillBytes`(256비트 넘음·0 이하 검사 있어 panic 없음). 열쇠는 PEM 블록 정확히 하나·헤더 없음·뒤에 다른 내용 없음 → PKCS#8 → P-256 만. CRLF·끝 줄바꿈 없음·앞 빈 줄은 통과, BOM 은 거절(알맞은 오류 문구). RS256 은 `rsa.SignPKCS1v15`, RSA 2048비트 이상. kid·iss 는 설정에서 대문자·숫자 10자로 확인되어 JSON 에 그대로 들어가도 안전. 원시 연산 직접 구현 없음. |
| 비밀 파일 권한·경로 확장 | `Stat`→`Open`→`f.Stat`+`SameFile` 로 바꿔치기 확인, 일반 파일·64KiB·o 비트 실패·g 비트 경고, 오류에 경로 없음(필드 이름·권한 숫자만). `${CREDENTIALS_DIRECTORY}` 는 **맨 앞 한 번만** 바꾸고 다른 변수·`$CREDENTIALS_DIRECTORY`(괄호 없음)·중간 위치는 바꾸지 않음, 바꾼 값을 다시 확장하지 않음, 변수가 비면 시작 실패. NUL 확인은 확장 전 값에(환경 변수에는 NUL 이 들어갈 수 없어 충분). 설정 파일은 root 소유라 `../` 는 관리자 입력 — 문제 아님. |
| token_uri 고정 | 있으면 `https://oauth2.googleapis.com/token` 과 정확히 같아야 하고, 실제 요청 주소와 `aud` 는 코드 상수만 씀(설정 값 따라가지 않음). 시험 `TestTokenURIMustBeGoogle`. 문제 없음. |
| 무효 토큰 지우기 경쟁(ClearPushIf) | `UPDATE … WHERE id=? AND push_kind=? AND push_token=?` 한 문장 — 그 사이 새 토큰이 들어오면 지우지 않음. 시험 `TestClearOnlySameToken`(보내는 중 새 토큰)·`TestClearPushIfOnlySameToken`. 문제 없음. 단 FCM 은 HTTP 상태와 상관없이 이유 낱말로 지움(3번). |
| 같은 토큰 다른 기기 | `SetPush` 한 트랜잭션에서 다른 기기의 같은 토큰을 지운 뒤 내 것을 넣음(PROTOCOL 3.2 반영). 색인이 없어 전체 훑기(2번), 대소문자 다른 APNs 토큰은 같은 것으로 보지 않음(7번), 남의 토큰을 알면 지울 수 있음(8번). |
| Notify 가 막히지 않음 | 잠금 안에서 최대 64개 정리 + 넘침 하나 지우기 + `select default` 넣기뿐. 붙잡힌 가짜 APNs·일꾼 1·대기열 2 에서 Notify 100번이 0.27ms, 97개 버림. 시험 `TestNotifyDoesNotBlock`(Dispatcher 의 ws `new` 늦지 않음) 확인. |
| 대기열 넘침 | 꽉 차면 버리고 `dropped` 를 센다. 버린 것은 묶기 지도에 넣지 않아 다음 봉투에서 다시 시도된다(좋음). 다만 넘침이 돌아가는 동안에는 로그가 없고 종료 때만 한 번 남는다(5번). |
| 다시 보내기 폭주 | 일반 오류는 다시 보내지 않음(확인). **그러나 인증 실패가 계속되면 일마다 JWT 를 새로 만들거나 OAuth 를 다시 부른다**(1번, 중간): `InvalidProviderToken` 이 계속 오면 일 10개 → APNs 요청 20번·서로 다른 JWT 11개; OAuth 가 계속 실패하면 일 10개 → OAuth 10번; FCM 이 계속 401 이면 일 10개 → OAuth 11번·FCM 20번. |
| 로그 노출 | 실패 로그는 고정 종류 낱말 + 상태 + 이유(영문·숫자·`_.-` 만, 40자). 줄바꿈·ESC 를 넣은 이유 응답도 `abc31mZZZ…` 로 걸러짐(확인 시험). 연결 오류는 종류 낱말로만(주소 든 오류 문자열 안 찍음). 같은 종류 1분에 한 번. 토큰·ID·JWT·본문 없음 — `TestPushLogsNoSecrets`. 시작 줄 `알림: APNs …, FCM …` 값 없음. topic 경고에 값 없음. 문제 없음. |
| 종료 순서 | 정상: Shutdown → CloseRealtime → **배달 고루틴 Stop → push Stop** → 청소 멈춤 → DB 닫기. 서버 오류로 끝날 때도 같은 순서. `push.New` 는 Listen 전이라 설정이 틀리면 포트를 열지 않고 종료 코드 2. Stop 은 `stopped` 표시 → ctx 취소(보내는 중 요청·OAuth 기다림도 취소) → `wg.Wait` → 쉬는 연결 닫기, 여러 번 불러도 됨. `defer svc.Stop()` 은 이른 오류 반환 때 DB 닫기(먼저 등록된 defer)보다 먼저 돈다. 문제 없음. |
| systemd 변경 | `IPAddressAllow`·`IPAddressDeny` 삭제, 까닭·나가는 곳 세 곳을 주석에 적음, `RestrictAddressFamilies` 그대로, `LoadCredential` 은 본문에 없음(시험이 확인). README drop-in 예·확인 명령·알림을 안 쓸 때 다시 막는 예 있음. 서버 빌드는 `CGO_ENABLED=0` 이라 Go 순수 이름 찾기(AF_INET/6 UDP·TCP)만 써서 `RestrictAddressFamilies` 와 충돌 없음. 알림을 안 켜는 사람도 기본으로 나가는 연결이 열리는 것은 명세가 받아들인 결정. 문제 없음. |
| `Proxy: nil` 결정의 타당성 | **타당하다.** systemd 서비스는 `/etc/environment` 를 읽지 않아 기본값(`ProxyFromEnvironment`)이어도 실제로는 같은 동작이고, TLS 인증서 확인을 하므로 프록시가 있어도 내용을 바꿀 수는 없다. 대신 "나가는 곳은 코드 상수뿐"을 환경 변수로도 못 바꾸게 못 박아 메타데이터(어느 기기에 언제)가 엉뚱한 프록시로 가는 길을 막는다. 손해는 HTTP 프록시가 꼭 필요한 망에서 알림이 안 되는 것뿐 — README 에 한 줄 적기를 권함(6번). |
| 가짜 APNs/FCM 오류 응답 전부 | APNs: 410(본문 없음 포함) 지움, 400 `BadDeviceToken`·`DeviceTokenNotForTopic` 지움, 400 `TopicDisallowed`·413·429·500 남김, 403 `ExpiredProviderToken` 두 번이면 요청 2번 후 남김, 64KiB 넘는 본문은 잘려 이유를 못 읽어 남김(안전한 쪽). FCM: 404+`UNREGISTERED` 지움, 403+`SENDER_ID_MISMATCH` 지움, 404 본문 없음·`NOT_FOUND` 만 남김, 400 `INVALID_ARGUMENT`·403 `PERMISSION_DENIED`·429 `QUOTA_EXCEEDED`·302 남김(302 는 따라가지 않음), **500 + `UNREGISTERED` 도 지움**(3번). |
| 시계 | `clock.Real` 은 `time.Now().UTC()` 라 단조 시계 값이 빠진다(UTC() 가 지움). 그래서 벽시계가 바뀌면 그대로 영향: JWT 는 거꾸로 가면 새로 만듦(좋음), FCM 접근 토큰은 401 한 번으로 회복, 로그 1분 제한은 거꾸로 가면 찍음(무해). 묶기 지도는 4번. |

## 문제 목록

심각도: 높음 0 · 중간 1 · 낮음 7

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A11-Q073, A11-Q085, A11-Q041 | 중간 | server/internal/push/apns.go:108-111; server/internal/push/fcm.go:66-80, 199-202 | **인증이 계속 실패하면 알림마다 인증 토큰을 새로 만들고 요청을 두 배로 보낸다(다시 보내기 폭주).** (가) APNs 403 `InvalidProviderToken`(키 폐기·Key ID/Team ID 잘못)·`ExpiredProviderToken`(서버 시계가 1시간 넘게 늦음)이 계속 오면 일마다 `invalidate` → 새 JWT → 다시 보냄. 확인 시험: 일 10개 → APNs 요청 20번, 서로 다른 JWT 11개. Apple 은 "20분보다 자주 바꾸지 말 것"이고 어기면 429 `TooManyProviderTokenUpdates` 로 막는다(명세에도 같은 규칙). (나) OAuth 가 실패(키 폐기 `invalid_grant`, 시계 틀림)하면 실패를 기억하지 않아 **일마다** Google OAuth 를 부른다(일 10개 → OAuth 10번). (다) FCM 이 계속 401 이면 일마다 접근 토큰을 버리고 다시 받는다(일 10개 → OAuth 11번·FCM 20번). 어느 쪽이든 알림은 어차피 안 가는데, 이용이 많은 때 Apple·Google 에 짧은 간격의 되풀이 요청을 쏟아 공급자 쪽 차단을 부를 수 있다. | (가) APNs: 403 인증 오류 때 **지금 JWT 가 20분 넘게 됐을 때만** 새로 만들어 한 번 다시 보내고, 아니면 다시 보내지 않는다. 그리고 "인증 쉬기"(예: 1분, 실패가 이어지면 두 배·최대 20분)를 두어 그동안 APNs 일은 요청 없이 끝낸다(로그 종류 `apns_auth_paused`, 1분 한 번). (나) OAuth 실패를 기억해 같은 쉬기 동안 다시 받지 않는다. (다) FCM 401 은 접근 토큰을 받은 지 1분이 넘었을 때만 버리고 다시 받는다. 시험: `TestAPNsInvalidProviderTokenDoesNotChurn`(일 10개 → JWT 2개 이하·요청 11 이하), `TestOAuthFailureBacksOff`(일 10개 → OAuth 1번, 쉬기 지나면 다시), `TestFCM401DoesNotChurn`. PROTOCOL 3.5 "다시 보내기" 줄에 쉬기를 적는다. || 고침 4fad69c — APNs: JWT 20분 넘었을 때만 새로 만들어 한 번 다시(`refreshAfterAuthError`), FCM: 접근 토큰 1분 넘었을 때만(`refreshAfter401`), 인증 오류·OAuth 실패 때 공급자별 쉬기 1분→두 배→최대 20분(`pause.go`, 로그 `apns_auth_paused`·`fcm_auth_paused`). 시험 `TestAPNsInvalidProviderTokenDoesNotChurn`(일 10개 → 요청 1·JWT 1), `TestOAuthFailureBacksOff`(일 10개 → OAuth 1), `TestFCM401DoesNotChurn`(일 10개 → OAuth 1·FCM 1), `TestAuthPauseClockBackwards`; 기존 `TestAPNsExpiredProviderTokenRetriesOnce`·`TestFCM401RefreshesOnce` 는 "오래된 토큰일 때 한 번 다시"로 맞춤. PROTOCOL 3.5·S10.md 적음. |
| 2 | A12-Q081, A01-Q041, A12-Q082 | 낮음 | server/internal/store/data.go:126 | `SetPush` 의 "같은 토큰 다른 기기 지우기"가 색인 없이 `devices` 전체를 훑으며 **쓰기 잠금을 잡고 있다**. 10만 기기 × 4KiB 토큰(최대 허용치)에서 PUT 한 번에 106~123ms(이 개발 기계, 캐시 따뜻함. 라즈베리파이는 몇 배)이며 그동안 봉투 보내기 등 모든 쓰기가 기다린다. 실제 토큰은 짧고(APNs 64자, FCM ~160자) 등록이 IP당 시간당 10개라 그 상태를 만들기 어려워 낮음. 명세의 "기기 수가 작다" 가정은 기본 `max_devices` 100,000 과 맞지 않는다. | `CREATE INDEX devices_push_token ON devices(push_token)`(판 3 이전, 기존 DB 도 이전 경로로) — 지우는 쿼리가 색인을 타게. 또는 지금처럼 두되 S10.md·PROTOCOL 에 "최악 경우 PUT 한 번 ≈ 전체 훑기"를 적고 보류. || 고침 4fad69c — DB 판 3: `CREATE INDEX devices_push_token ON devices(push_token) WHERE push_token IS NOT NULL`(기존 DB 는 2→3 이전). 시험 `TestSetPushUsesTokenIndex`(EXPLAIN QUERY PLAN 이 색인을 탐), `TestMigrateV2ToV3`, `TestSchema` 색인 목록. S10.md "색인 안 만듦" 고침. |
| 3 | A11-Q118, A11-Q113 | 낮음 | server/internal/push/fcm.go:203-206 | FCM 토큰 지우기를 **HTTP 상태와 상관없이** 이유 낱말만 보고 정한다. 확인 시험: 500 + `errorCode: UNREGISTERED` → 지움. PROTOCOL 3.5·명세는 "`UNREGISTERED`(404)·`SENDER_ID_MISMATCH`(403)". Google 서버 고장·중간 장비가 이상한 본문을 줄 때 멀쩡한 토큰을 지울 여지가 있다. | `clear := status == 404 && code == "UNREGISTERED" \|\| status == 403 && code == "SENDER_ID_MISMATCH"`. 시험 `TestFCM500WithUnregisteredKeepsToken`. || 고침 4fad69c — `404 && UNREGISTERED \|\| 403 && SENDER_ID_MISMATCH` 일 때만 지움. 시험 `TestFCM500WithUnregisteredKeepsToken`. PROTOCOL 3.5 적음. |
| 4 | A11-Q045, A11-Q058, A11-Q082 | 낮음 | server/internal/push/push.go:241-246, 270-278 | 벽시계가 뒤로 가면(`clock.Real` 은 단조 시계 값이 없음 — `UTC()` 가 지움; 라즈베리파이는 RTC 가 없어 NTP 가 시각을 밀 수 있음) 묶기 지도 앞쪽에 "미래" 항목이 남는다. `pruneLocked` 는 맨 앞이 30초 안 지났으면 멈추므로, 그 항목 시각까지 정리가 멈춰 지도가 `max_devices`(기본 10만, 수 MB)까지 자란다(확인 시험: 시계를 하루 앞으로 → 다시 뒤로 → 198개 넣은 뒤 정리 안 됨, 크기 199). 크기 한도가 있어 메모리는 묶이고, 미래 항목 기기도 `d < 0` 이라 다시 보내지므로 알림 손실은 없다. | `pruneLocked` 와 Notify 의 확인에서 `now.Before(e.at)`(미래 항목)이면 지난 것으로 보고 지운다/덮어쓴다. 시험: `Fake.Set` 으로 앞으로 튄 뒤 돌아와도 30초 뒤 지도 크기가 줄어듦. || 고침 4fad69c — `pruneLocked` 가 미래 항목(`now.Before(at)`)도 지움(Notify 는 이미 미래 항목을 묶지 않고 덮어씀). 시험 `TestCoalesceFutureEntriesPruned`. |
| 5 | A11-Q076, A11-Q085 | 낮음 | server/internal/push/push.go:251-254, 305-307 | 대기열이 꽉 차 알림을 버려도 **돌아가는 동안에는 로그가 없다**(종료 때 개수 한 줄만). 일꾼이 Apple/Google 지연으로 막혀 알림이 계속 버려져도 운영자가 `journalctl` 로 알 수 없다. 종료 로그 문구 "꽉 차 버린"에는 멈춘 뒤 버린 수도 섞인다. | Notify 의 넘침 갈래에서 `logFailure(result{kind: "queue_full"})`(이미 1분 한 번 제한, 잠금 짧음)를 부르거나, 일꾼이 1분마다 `dropped` 가 늘었으면 한 줄 찍는다. 멈춘 뒤 버림은 따로 센다. || 고침 4fad69c — 넘침 갈래에서 `queue_full` 로그(1분 한 번, 잠금 밖), 꽉 참 수(`full`)와 멈춘 뒤 버림을 따로 세어 종료 로그는 꽉 참만. 시험 `TestQueueFullLoggedWhileRunning`. PROTOCOL 3.5·README 적음. |
| 6 | A13-Q118, A13-Q119 | 낮음 | server/internal/push/client.go:169; server/deploy/README.md("알림 켜기" 절) | `Proxy: nil` 로 `HTTPS_PROXY` 등을 일부러 무시하는데(결정 자체는 타당 — 위 표) README 에 그 사실이 없다. 나가는 연결을 프록시로만 허용하는 망에서는 로그에 `apns_connect_failed`·`oauth_connect_failed` 만 남아 원인을 찾기 어렵다. | README "알림 켜기" 끝에 "서버는 프록시 환경 변수를 쓰지 않는다(나가는 곳을 코드 상수로 고정). 직접 인터넷에 나갈 수 있어야 한다" 한 줄. || 고침 4fad69c — README "알림 켜기"에 프록시 환경 변수를 쓰지 않는다·직접 나갈 수 있어야 한다·증상 한 줄. |
| 7 | A01-Q061, A01-Q017, A11-Q059 | 낮음 | server/internal/store/data.go:126; server/internal/push/push.go:403-409 | APNs 토큰은 16진이라 대소문자가 다른 같은 토큰(`AB…` / `ab…`)이 가능하고 서버는 둘 다 받는다(`validAPNsToken`). 앱을 다시 깐 iPhone 이 옛 기기와 다른 대소문자로 보내면 "같은 토큰 다른 기기 지우기"가 걸리지 않아 고치려던 문제(옛 친구 봉투로 읽을 수 없는 알림)가 남는다. 지금은 앱(S10b)이 없어 실제로는 안 생긴다. | `handlePutPush` 에서 kind 가 `apns`·`apns_sandbox` 면 토큰을 소문자로 바꿔 저장(또는 소문자 16진만 허용)하고 PROTOCOL 3.2 에 적는다. S10b 명세에 "APNs 토큰은 소문자 16진" 한 줄. || 고침 4fad69c — `handlePutPush` 가 kind `apns`·`apns_sandbox` 면 소문자로 저장. 시험 `TestAPNsTokenLowercased`(대소문자 다른 같은 토큰이 옛 기기 것을 지움, FCM 은 그대로). PROTOCOL 3.2 적음(S10b 명세는 이미 "소문자 16진"). |
| 8 | A01-Q002, A01-Q007 | 낮음 | server/internal/store/data.go:126; docs/PROTOCOL.md 3.2 | 등록된 아무 기기나 **남의 푸시 토큰을 알면** 자기 기기에 PUT 해서 그 사람 기기의 토큰을 지울 수 있다(그 사람은 앱이 다시 등록할 때까지 알림을 못 받음). 푸시 토큰은 서버가 어디에도 내주지 않고 Apple/Google·그 기기만 알아 실제 위험은 작다. 이 PR 로 새로 생긴 동작이다. | 코드 그대로 두고 PROTOCOL 3.2 줄 끝 또는 THREAT_MODEL(S10b 에서 쓰는 곳)에 "푸시 토큰을 아는 사람은 그 기기의 알림을 끌 수 있음 — 토큰은 서버가 내주지 않으므로 받아들임"을 적는다. S10b 는 앱을 열 때마다 토큰을 다시 PUT 하므로 자연히 회복됨을 함께 적는다. || 문서로 처리 4fad69c — PROTOCOL 3.2 PUT 줄과 `SetPush` 주석에 "토큰을 아는 기기는 알림을 끌 수 있음 — 서버가 토큰을 내주지 않고 앱이 열릴 때마다 다시 넣으므로 받아들임(제안)". 코드는 그대로. |

## 그 밖에 확인한 것(문제 아님)

- HTTP 클라이언트: TLS 1.2 이상, 시스템 인증서(시험만 비공개 필드로 가짜 인증서), `ForceAttemptHTTP2`(가짜 서버에서 `HTTP/2.0` 확인 시험 있음), 리다이렉트 오류, 응답 64KiB, 접속 5초·TLS 5초·요청 10초(`Client.Timeout` + ctx). 주소는 코드 상수, 설정으로 못 바꿈.
- 접근 토큰은 0x21~0x7E·4,096자 이하만 받아 헤더 주입 불가, `expires_in` 은 24시간으로 상한, 받기 시작 시각 기준 만료(안전한 쪽). 동시 갱신은 크기 1 세마포어 + 다시 확인 — `TestFCMTokenRefresh` 에서 동시 요청에 OAuth 한 번.
- `apns-expiration` = `expires_at ÷ 1000` 내림, FCM `ttl` = 남은 ms 올림 초 — PROTOCOL 과 같음. 남은 시간 0 이하는 Notify 와 일꾼 두 곳에서 거름.
- 설정: APNs 넷 모두/없음/일부(실패, 빠진 이름만), Key ID·Team ID 대문자·숫자 10자, topic 모양(헤더 주입 막음)·권장값 아니면 값 없는 경고, FCM `project_id` 모양(주소 경로에 들어가므로 엄격), 설정 값과 JSON 값이 다르면 실패. 오류 문구는 고칠 방법을 말한다(chmod 600, 네 값 모두 비우기, LoadCredential 로 띄우기).
- 알림 시각 메타데이터(Apple·Google 이 언제 알림이 갔는지 앎)는 S10b 명세에 THREAT_MODEL 할 일로 이미 있다. 받은 뒤 잠금 화면에 남는 알림(만료 뒤 흔적)은 S10 의 "백그라운드 청소 안 함" 결정과 S10b 알림 지우기 범위.
- 실시간 연결이 열려 있으면 알림을 보내지 않는데, 앱이 강제 종료되면 서버가 최대 90초(ping 30초 + 60초) 동안 연결이 있다고 보아 그 사이 알림이 빠질 수 있다. 앱은 뒤로 갈 때 연결을 닫으므로(S6a) 정상 경로에서는 생기지 않는다 — 기록만.
- 의존성 추가 없음(go.mod 변경 없음), 표준 라이브러리만.

## 고침 결과 (②' 고침, 커밋 4fad69c)

- 8건 모두 처리: 고침 7(중간 1·낮음 6), 문서로 처리 1(8번, 지시대로). 보류 0.
- 로컬 재실행(CI 는 결제 문제로 작업을 시작하지 못함 — 코드 실패 아님):
  - server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` 모든 패키지 통과. push 패키지는 `-count=3` 으로도 통과.
  - e2e: 서버를 빌드해 빈 포트(127.0.0.1:44333)에 `-web-dir web`·`app/test/e2e/server-config.json` 으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **8개 통과**. 서버 로그 `알림: APNs 꺼짐, FCM 꺼짐`.
  - web: `node --test web/test/*.test.mjs`(CI 명령) 7개 통과.
  - app·네이티브 파일은 바꾸지 않음.

