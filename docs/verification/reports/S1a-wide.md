# S1a 넓은 검정 보고 (PR #2, 브랜치 `s1a-core`)

- 대상: `git diff origin/main...origin/s1a-core` (커밋 719713d), 명세 `docs/stages/S1.md` [a], `docs/PROTOCOL.md` 3·4장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명(PR 본문)을 믿지 않고 직접 확인했다. 임시 코드는 모두 `/tmp/s1a/`에만 두었고 커밋하지 않았다.
  - 로컬 재실행: `go version` = go1.27.5, `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 8개 패키지 모두 통과. S1.md 테스트 목록의 [a] 이름 61개가 모두 있음(grep으로 하나씩 확인).
  - CI(719713d): changes·server·ci-ok success(앱 쪽은 바뀐 것이 없어 skipped). server 로그에 `go1.27.5`, govulncheck "No vulnerabilities found."
  - **서버 실행 파일을 실제로 띄워 공격**(`-addr 127.0.0.1:18080`, 새 DB): 아래 "직접 공격한 것" 표.
  - 패키지 안 임시 시험(복사본 `/tmp/s1a/repo`에서): nonce 만료 경계 재전송, 429 요청의 nonce 기록, nonce 캐시 100만 개 메모리, 청소-활동 경쟁, 만료·기기 삭제 뒤 DB/WAL 흔적.

## 직접 공격한 것 (실제 서버)

| 공격 | 결과 |
|---|---|
| 서명 헤더 없음 / 같은 헤더 두 번 / 다른 URI로 서명 / 소문자 메서드로 서명 / 서명 0바이트 | 모두 401 `bad_signature` |
| 시각 ±298초 / ±302초 | 200 / 401 `clock_skew`+`now` |
| Ts `+1`·앞자리 0·`-1`·20자리 넘침 | 401 `bad_signature` |
| 같은 요청 두 번(조회·등록) | 둘째 401 `replay` |
| 같은 nonce를 다른 기기가 씀 | 둘 다 200(기기별, 정상) |
| 남의 기기로 봉투 보내기(내 토큰) / 없는 기기 | 404 `unknown_recipient`, 본문 같음 |
| A가 B의 봉투 ID로 ack (IDOR) | 200 `{"deleted":0}`, B의 봉투 그대로 |
| A가 가져오기 | B의 봉투 안 보임 |
| 지운 기기로 조회·다시 삭제 / 지운 기기에 보내기 | 401 `unknown_device` / 404 |
| ttl 0·3599·604801·-3600·`3600.0`·`"3600"`·`36e2` | 400 |
| body 0 / 65,536 / 65,537바이트 | 400 / 201 / 413 |
| 요청 90KiB+1 (Content-Length·chunked) / GET에 본문 1바이트 | 413 / 413 / 413 |
| 중복 키·`"TO"`·뒤 데이터·`\n`·패딩·정규형 아님(`eB`)·`[]`·`null`·빈 본문 | 모두 400 |
| Content-Type `charset=UTF-8` / 매개변수 두 번 / `text/plain` / `latin1` | 201 / 415 / 415 / 415 |
| 쿼리 `after=01`·중복·`limit=0/101`·모르는 이름·빈 값·`;`·`%31`·int64+1 | 400 (int64 최대는 200) |
| 절대 주소 형식 / `//v1/envelopes` | 400 / 404 |
| 알림 토큰 빈 값·NUL·비 ASCII·4,097 / 4,096 / `FCM` | 400 / 204 / 400 |
| 같은 기기 동시 등록 20개 | 201 1개, 200 4개, 429 15개(IP 제한), DB 한 줄 |
| 1분에 130번 보내기 | 120번 뒤 429 + `Retry-After: 1` |
| trust 꺼짐에서 `CF-Connecting-IP` 바꾸기 | 소용없음(여전히 429) |
| 느린 본문(0.1초에 1바이트)을 보내는 중 SIGTERM | 그 요청은 끝까지 처리 → "http 멈춤 → 청소 멈춤 → checkpoint 뒤 DB 닫음", `-wal` 파일 없어짐 |
| 로그(stdout/stderr) 전체 | 시작·종료 단계 문구뿐. 경로·IP·ID·토큰·nonce·본문 없음 |
| DB·WAL·SHM 권한(새로 만들 때) | 0600, 폴더 0700 |
| **봉투 100개(64KiB)를 둔 기기 하나로 가져오기 20개 동시 × 3번** | **서버 RSS 24MB → 483MB** (아래 1번) |
| 원래 0644인 DB 파일로 시작 | 시작됨, `-wal`·`-shm`도 0644 (아래 7번) |

## 확인한 부분과 관점 수

이번 PR이 건드린 부분 9개 × 120 = **1,080개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A01 서버 기기 등록·삭제 API | devices.go, store 기기 함수 | 62 | 58 |
| A02 서버 요청 서명 인증 | auth, signed() | 58 | 62 |
| A03 서버 봉투 보내기 | handleSendEnvelope, 디스크·대기 한도 | 64 | 56 |
| A04 서버 봉투 가져오기·확인 삭제 | handleFetch·handleAck | 58 | 62 |
| A05 서버 만료 청소 | cleanup.go | 50 | 70 |
| A10 서버 요청 수 제한·남용 막기 | ratelimit, 동시 처리 수 | 52 | 68 |
| A12 서버 SQLite 저장·이전 | store.go, pragma, 이전 | 48 | 72 |
| A13 서버 설정·시작·종료·배포 파일 | config, run.go | 55 | 65 |
| A30 CI·빌드·의존성·문서 | go.mod/go.sum(modernc), PROTOCOL·S1.md 수정 | 40 | 80 |
| **합계** | | **487** | **593** |

해당 없음은 대부분 앱 쪽 질문(Q069·Q070·Q074·Q075·Q077·Q078·Q080 앱 생명주기, Q087~Q112 디자인·언어·플랫폼)과 이번 PR에 없는 암호(Q022~Q025·Q029 래칫)다. A06(blob)·A07(초대)·A09(ws)·A11(알림)은 표와 `OnDeviceDeleted` 자리만 생겨, 표 모양과 기기 삭제 시 행 삭제만 A01·A12에서 함께 봤다.

## 문제 목록

심각도: 높음 1 · 중간 2 · 낮음 8

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 결과 |
|---|---|---|---|---|---|---|
| 1 | A04-Q063, A04-Q040, A10-Q041, A13-Q082 | 높음 | server/internal/api/envelopes.go:134-168, server/internal/api/server.go:248-257, server/internal/store/data.go:232 | **가져오기 한 번이 메모리를 크게 부풀린다.** limit=100 × body 64KiB = 원본 6.5MB를 행으로 읽고 → b64u 문자열(8.7MB) → `json.Marshal`(8.7MB) → `append(body,'\n')`(또 복사)까지 한 요청이 약 30MB를 잡는다. 아무나 기기를 등록해 자기에게 64KiB 봉투 100개를 보낸 뒤(한도 안), IP 하나에서 동시 가져오기 20개(동시 처리 한도)를 하면 **실제 서버 RSS가 24MB → 483MB**로 올랐다(직접 잼). S1b 배포 파일의 `MemoryMax=256M`이면 OOM으로 죽고, IP를 바꾸면(서버 전체 동시 처리 상한 없음) 더 커진다. ack하지 않으면 같은 봉투로 계속 되풀이할 수 있다. | (1) 한 페이지의 body 합계에 바이트 상한을 둔다(예: 1MiB, 최소 1개는 넣음, 넘으면 `more:true`) — PROTOCOL 3.2 `limit` 설명에 "바이트 상한에 닿으면 더 적게 올 수 있음" (제안)으로 적기. (2) 응답을 `json.NewEncoder(w)`로 바로 쓰고 `append` 복사를 없앤다. (3) (선택) `debug.SetMemoryLimit`·서버 전체 동시 처리 상한. 시험: 64KiB × 100개를 넣고 한 응답의 body 합계 ≤ 상한, `more`·페이지 넘김이 맞는지, `testing.AllocsPerRun`/할당 바이트가 상한 안인지. | **고침** 8ed776d — 페이지 body 합계 1MiB 상한(`store.FetchEnvelopes` maxBytes, 첫 봉투 예외, `more:true`), 응답을 봉투마다 b64u 로 바로 씀(`writeFetchResponse`, Marshal·append 없음), 서버 전체 동시 가져오기 32(5초 대기 뒤 429). 64KiB×100 기기 가져오기 1회 할당 ≈30MB → ≈2.3MB. 시험: `TestFetchByteCap`, `TestFetchByteCapPaging`, `TestFetchResponseBytesExact`, `TestFetchMemoryBounded`(≤4MiB), `TestFetchInFlightLimit`. PROTOCOL 3.2·14 (제안). (`debug.SetMemoryLimit`은 넣지 않음 — S1b 배포의 `MemoryMax` 와 함께 판단) |
| 2 | A03-Q041, A03-Q046, A10-Q041, A10-Q063 | 중간 | server/internal/api/envelopes.go:16-93, docs/PROTOCOL.md 3.6 | **IP 하나로 서버 디스크 전체(8GiB)를 채울 수 있다.** 보내는 사람은 익명이고 바이트 한도가 없다: IP당 120회/분 × 64KiB ≈ 시간당 470MB → IPv4 하나로 약 18시간, IPv6 /64를 바꿔 가면(Cloudflare 뒤에서 흔함) 몇 분. 받는 사람 한도(600회/시간·2,000개)는 공격자가 자기 기기 여러 개(등록 IP당 10/시간)를 쓰면 피한다. 차면 ttl(최대 7일) 동안 **모든 사용자의 보내기가 507 `server_full`**. | (제안, PROTOCOL 3.6에 적기) IP당 바이트 버킷(예: 시간당 64MiB, 토큰 = body 바이트), IPv6는 /64 말고 /48 묶음에도 넉넉한 두 번째 한도, 받는 사람별 대기 바이트 상한(예: 64MiB). 시험: 바이트 한도 초과 시 429, /48 묶음 한도. | **고침** 8ed776d — 봉투 body 바이트 한도: IP(/64)당 32MiB/시간, IPv6 /48당 128MiB/시간(토큰이 틀린 요청도 셈), 받는 사람별 대기 body 합계 64MiB(507 `mailbox_full`). 설정 키 `rate_envelope_bytes_per_hour(_48)`, `max_pending_bytes`. 시험: `TestEnvelopeByteLimitPerIP`, `TestMailboxBytesFull`, `TestPendingBytesLimit`, `TestAllowNBytes`, `TestIPKey48`. PROTOCOL 3.1·3.2·3.6·14 (제안). 남은 한계: IP 가 아주 많은 공격자는 여전히 디스크를 채울 수 있음(507, 문서에 적음). |
| 3 | A01-Q041, A10-Q041, A10-Q063 | 중간 | server/internal/api/devices.go:18, server/internal/ratelimit/ratelimit.go:68-79, 151-158 | **IPv6 주소를 바꿔 가며 등록 한도·기기 수 한도를 무력화.** 등록 한도는 /64당 10회/시간뿐이다. /48 하나(65,536개의 /64)면 시간당 65만 번 등록할 수 있어 `max_devices`(10만)를 몇 시간 안에 채우고, 이 기기들은 90일 동안 남는다 → 그동안 **새 사용자 모두 507 `server_full`**. 또 제한 표 10만 칸을 채우면(등록 칸은 다시 가득 차는 데 6분) 새 IP는 모두 429(PROTOCOL 3.6의 "표가 차면 새 열쇠 429")가 되어 전체 등록이 막힌다. | (제안, PROTOCOL 3.6) 등록에 /48 묶음 한도(예: 30/시간)와 서버 전체 등록 한도(예: 1,000/시간)를 더한다. (선택) 등록 뒤 한 번도 가져오기를 하지 않은 기기는 7일 뒤 지우기. 시험: 같은 /48 안 다른 /64 → 429, 전체 한도. | **고침** 8ed776d — 등록에 IPv6 /48 묶음 한도(30/시간)와 서버 전체 한도(1,000/시간). 넓은 것부터 보고 뒤 단계가 거절하면 앞 단계 몫을 돌려줌(`Limiter.Refund`) → IP 한도에 걸린 요청은 서버 전체 몫을 쓰지 않음. 설정 키 `rate_devices_per_hour_48`, `rate_devices_total_per_hour`. 시험: `TestRegisterLimitIPv6Group48`, `TestRegisterLimitGlobal`, `TestRefund`. PROTOCOL 3.6 (제안). (선택안 '가져오기 안 한 기기 7일 뒤 삭제'는 하지 않음 — S1b 계획 확인에서 판단) |
| 4 | A02-Q004, A02-Q057, A02-Q045 | 낮음 | server/internal/auth/nonce.go:58,78, server/internal/auth/auth.go:125 | **nonce 만료 경계에서 재전송이 통과한다.** nonce는 "기록한 서버 시각 + 10분"에 지워지고(`>=`), 시각 검사는 ±5분 경계 포함이다. ts = 지금+5분으로 서명한 요청을 기록 시각 + 정확히 10분에 다시 보내면 시각 검사도 통과하고 nonce도 지워져 **200**(임시 시험 `TestAtkReplayAtNonceExpiryBoundary`로 확인). 창은 1ms라 실제 위험은 작지만 경계 규칙이 맞지 않는다. | nonce를 "max(기록 시각, ts) + 5분"보다 오래(예: ts + MaxSkew + 1분까지) 기억하거나, 만료 비교를 `>`로 바꾸고 TTL을 10분+1초로. 시험: ts=+5분, +10분 정각 재전송 → 401 `replay`. | **고침** 8ed776d — `NonceTTL` = 2×MaxSkew + 1분(11분). 시험: `TestReplayAtNonceExpiryBoundary`(ts=+5분, +10분 정각 재전송 → replay), `TestNonceSeen`. PROTOCOL 3.1·4.2·14 (제안). |
| 5 | A02-Q004, A10-Q041, A13-Q082 | 낮음 | server/internal/api/server.go:357-364, server/internal/auth/nonce.go:52-66 | **429로 거절된 서명 요청도 nonce를 기록한다.** 1,000번 보내 300번 200·700번 429였는데 캐시는 1,000개 늘었다(직접 확인). 기기 하나가 10분에 100만 번(초당 약 1,700) 보내면 캐시가 가득 차 가장 오래된 nonce가 밀려나 → 그 사이 가로챈 남의 요청을 재전송할 틈이 생기고, 캐시만으로 힙 약 79MB(직접 잼, Pi 메모리 부담). | 기기당 제한(429)을 nonce 기록 **앞**에 둔다: 서명 검증 → 기기당 제한 → nonce 기록(검증 전 기록 금지 원칙은 그대로). PROTOCOL 4.2 순서 설명 고침. 시험: 429 요청은 캐시 크기를 늘리지 않음. | **고침** 8ed776d — `VerifySignature`(서명 + nonce 이미 쓰였는지만) → 기기당 제한(429) → `RecordNonce`. 429 는 캐시를 늘리지 않고, 재전송은 제한보다 먼저 401 이라 남의 한도를 쓰지 않음. 시험: `TestRateLimitedSignedDoesNotRecordNonce`, `TestReplayDoesNotConsumeDeviceLimit`, `TestVerifySignatureDoesNotRecord`. PROTOCOL 4.2 순서 고침. |
| 6 | A02-Q053, A03-Q053, A01-Q049 | 낮음 | server/internal/api/server.go:348-356 | **서명 없이 기기 존재 여부를 알 수 있다.** 등록된 ID + 아무 서명 → 401 `bad_signature`, 없는 ID → 401 `unknown_device`(직접 확인). PROTOCOL 3.1이 `unknown_recipient`에서 "없음과 토큰 틀림을 구분하지 않는다"며 숨기는 정보를 서명 경로에서는 누구나 알 수 있다(ID는 카드의 sign_pub으로 계산 가능 → 친구가 앱을 지웠는지 등). | 앱의 재등록 흐름(4.2) 때문에 `unknown_device`는 필요하므로, 고치기보다 PROTOCOL 3.1/4.2에 "기기 존재 여부는 서명 경로로 알 수 있다 — 받아들인 노출" (제안)으로 적고 `unknown_recipient` 설명의 숨김 범위를 정확히 한다. | **문서화(받아들인 노출)** 8ed776d — PROTOCOL 3.1 표 아래 "기기 존재 노출" (제안), `unknown_device`·`unknown_recipient` 설명의 숨김 범위를 정확히 함. 코드는 그대로(앱 재등록 흐름에 필요). |
| 7 | A12-Q036, A13-Q036 | 낮음 | server/internal/store/store.go:66, server/internal/config/config.go:207 | **이미 있는 DB 파일의 권한을 확인하지 않는다.** 0644인 DB로 시작하면 그대로 열리고 `-wal`·`-shm`도 0644로 만들어진다(직접 확인, WAL에는 봉투 본문이 잠시 들어 있음). 폴더는 "남이 쓰기"만 막아 0755(남이 읽기)도 통과. S1.md "DB·WAL·SHM 0600" 위반 가능(백업 복원·손으로 복사한 경우). | `store.Open`에서 DB(와 있으면 -wal·-shm) 권한이 `&0o077 != 0`이면 `chmod 0600`(또는 시작 거부), 폴더도 `&0o077`이면 경고/거부. 시험: 0644 DB로 열면 0600이 됨. | **고침** 8ed776d — `store.Open` 이 DB·-wal·-shm 중 있는 것의 권한이 `&0o077 ≠ 0` 이면 0600 으로 바꿈(보통 파일 아니면 거부). 폴더를 남이 읽을 수 있으면(쓰기는 기존대로 거부) 시작 때 경고(경로는 안 찍음). 시험: `TestOpenTightensExistingDBMode`, `TestTightenFileModesWalShm`, `TestLooseDir`, `TestLooseDirWarning`. |
| 8 | A05-Q047, A05-Q065, A01-Q065 | 낮음 | server/internal/store/cleanup.go:56-61, server/internal/store/data.go:118 | **청소가 막 활동한 기기를 지울 수 있다.** `InactiveDevices`로 고른 뒤 `DeleteDevice`가 다시 확인하지 않는다. 그 사이 기기가 요청해 `last_seen_day`가 오늘이 되어도 지운다(임시 시험 `TestAtkPurgeRace`로 확인). 앱은 `unknown_device` → 재등록으로 살아나지만 대기 봉투를 잃는다. | 트랜잭션 안에서 `last_seen_day < ?`를 다시 확인하는 `DeleteInactiveDevice(id, beforeDay)`(또는 `DELETE … WHERE id=? AND last_seen_day < ?`로 기기 행 먼저 지우고 0줄이면 롤백). 시험: 고른 뒤 touch → 지우지 않음. | **고침** 8ed776d — `store.DeleteInactiveDevice(id, beforeDay)`: 트랜잭션 안에서 `last_seen_day < ?` 를 다시 확인하고 아니면 지우지 않음. 청소가 이것을 씀. 시험: `TestPurgeSkipsDeviceTouchedAfterSelection`. |
| 9 | A13-Q039, A10-Q007 | 낮음 | server/cmd/contact-server/run.go:136, server/internal/ratelimit/ratelimit.go:84 | `trust_cf_header=true`인데 `addr`가 모든 네트워크(0.0.0.0 등)면 경고만 찍고 시작한다. 이때 Cloudflare를 거치지 않고 포트에 바로 붙는 누구나 `CF-Connecting-IP`를 바꿔 IP 한도를 모두 피한다. | `trust_cf_header`가 켜졌는데 주소가 루프백이 아니면 종료 코드 2로 거부(또는 아주 분명한 경고 + 문서). 시험: `TestConfig…` 에 조합 추가. | **고침** 8ed776d — `config.Validate`: `trust_cf_header=true` 인데 `addr` 가 루프백(127.0.0.0/8·::1·localhost)이 아니면 종료 코드 2. 시험: `TestTrustCFHeaderNeedsLoopback`, `TestTrustCFHeaderRequiresLoopback`. PROTOCOL 3.6 (제안). |
| 10 | A13-Q048, A12-Q046 | 낮음 | server/cmd/contact-server/run.go:202-209 | `Shutdown`이 10초 안에 못 끝나 `srv.Close()`로 가면, Close는 처리 함수가 끝나기를 기다리지 않는다. 바로 `closeStore`가 DB를 닫아 아직 도는 처리 함수가 "database is closed" 오류(500)를 내고, checkpoint와 겹칠 수 있다. 데이터가 깨지지는 않음(쓰기 연결 1개). | 처리 중 요청 수를 세는 미들웨어(`sync.WaitGroup`)를 두고 `closeStore` 전에 짧게(예: 5초) 기다린다. 또는 주석으로 받아들임을 적는다. | **고침** 8ed776d — 처리 중 요청 수를 세는 `inflightCounter` 로 감싸고, http 멈춤 뒤 DB 닫기 전에 5초까지 기다림(못 끝나면 경고 한 줄). 시험: `TestInflightCounterWait`(panic 에도 수가 내려감). |
| 11 | A04-Q053, A03-Q053 | 낮음 | server/internal/store/store.go:115, docs/PROTOCOL.md 3.2 | `seq`가 서버 전체에서 늘어나는 번호라 받는 사람은 가져오기 사이의 `seq` 차이로 **서버 전체 메시지 양**(다른 사람들의 통신량)을 알 수 있다. PROTOCOL에 정한 설계(AUTOINCREMENT)라 코드 버그는 아님. | PROTOCOL 3.2에 "seq 차이로 서버 전체 양이 보임 — 받아들인 메타데이터" (제안)으로 적거나, 응답에서 seq 대신 받는 사람별로 의미 없는 커서(예: seq를 시작 비밀로 HMAC하지 않고, `after`를 봉투 ID로)로 바꾸는 것을 다음 단계 계획에서 판단. | **문서화(받아들인 메타데이터)** 8ed776d — PROTOCOL 3.2 세부 규칙에 "`seq` 메타데이터" (제안). 받는 사람별 커서로 바꿀지는 S1b 계획 확인에서 판단(보류: 응답 모양·앱 계약이 바뀌는 프로토콜 변경이라 이번 고침 범위 밖). |

## 처리 요약 (②' 고침, 커밋 8ed776d)

- 고침 9개(높음 1, 중간 2, 낮음 6: 4·5·7·8·9·10), 문서화로 처리 2개(낮음 6·11, PROTOCOL에 (제안)). 보류 없음(11번의 "커서로 바꾸기" 선택안만 S1b 계획 확인으로 넘김).
- 로컬: `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 8개 패키지 통과. 새 시험 27개.

## 문제 없음으로 확인한 주요 항목 (요약)

- **인증(A02)**: 서명 바이트가 PROTOCOL 4.2와 같음(메서드·`RequestURI` 그대로·Ts/nonce 헤더 글자 그대로·본문 SHA-256 소문자 hex). 헤더 각 1번만, b64u 길이·글자·정규형 검사, Ts 앞자리 0·부호·넘침 거절, ±5분 경계 포함, 검증 실패 시 nonce 기록 안 함(`TestNonceNotStoredBeforeVerify` + 직접), Ed25519는 표준 `crypto/ed25519`(비정규 S 거절). 등록은 ID = SHA-256(sign_pub)[0:16] 확인 뒤 본문 열쇠로 검증, 같은 ID 다른 열쇠 401.
- **IDOR(A01·A04)**: 삭제·알림 토큰·가져오기·ack 모두 서명한 기기 ID로만 SQL 조건을 건다(요청 값으로 남의 ID를 고를 길 없음). 남의 봉투 ack는 0개.
- **배달 토큰(A03)**: 형식 틀림 400(기기 존재와 무관), 없는 기기는 고정 가짜 해시와 `subtle.ConstantTimeCompare`, 없는 기기·틀린 토큰 응답 바이트가 같음. 받는 사람 한도는 토큰이 맞은 뒤에만 셈.
- **입력(Q011~Q020)**: 모든 SQL 매개변수 바인딩(PRAGMA 상수만 예외), JSON 사전 검사(중복·대소문자·깊이 3·최상위 객체·뒤 데이터·UTF-8), 깊은 중첩 90KiB도 깊이 4에서 바로 끊김, 쿼리 엄격 해석, 경로 정리 안 된 것 404·절대 주소 400. 이스케이프된 키(`"t\u006f"`)는 풀면 정확히 `to`라 받아들임 — 문제 아님.
- **경쟁 상태(Q047·Q065)**: 쓰기 연결 1개 + `_txlock=immediate`로 대기 수·기기 수 검사와 저장이 한 트랜잭션 안에서 직렬화. 같은 기기 동시 등록 20개 → 행 1개. 기기 삭제와 봉투 저장이 겹쳐도 저장 쪽 트랜잭션이 기기 존재를 다시 보고(외래 키도 켜짐) 404.
- **만료 경계(Q057)**: 가져오기 `expires_at > now`, 대기 수 `expires_at > server_ts`, 청소 `expires_at <= now` — 서로 맞음. `expires_at = server_ts + ttl×1000` 실제 응답으로 확인.
- **흔적(Q037·Q050)**: `secure_delete(1)`이 모든 연결에 걸림. ack뿐 아니라 **만료 청소·기기 삭제 뒤에도** checkpoint 후 DB·WAL·SHM에 본문 무늬가 없음(임시 시험으로 넘침 페이지 크기까지 확인). 종료 시 WAL 0바이트로 정리되고 파일 삭제됨.
- **로그(Q028·Q035)**: 실제 실행 로그에 시작·종료 단계뿐. `ErrorLog`는 고정 문구, panic은 "panic"+스택만, 내부 오류는 op 이름만.
- **요청 제한(A10)**: HMAC(시작 비밀) 열쇠로 IP를 그대로 담지 않음, IPv6 /64 묶음, IPv4-mapped 처리, CF 헤더는 켰을 때만·정확히 1개·올바른 IP일 때만, `Retry-After` 1 이상 정수, 동시 처리 수 줄이기는 `defer`로 panic에서도 풀림, 표 크기 상한.
- **설정·시작·종료(A13)**: 엄격 JSON(모르는 필드 종료 2), 플래그는 준 것만 덮음, 숫자 1 이상·경로 `?#`·NUL 거부, 시계 확인(빌드 시각), umask 0077, 폴더 0700 생성·남이 쓰기면 거부, 기본 주소 127.0.0.1, 종료 순서 실제 확인.
- **SQLite(A12)**: 표 4개 + 색인 6개(+ `devices_last_seen`), BLOB 열, `user_version`=1, 새 판 DB 거부, 읽기 연결 `query_only`, 트랜잭션 안 파일 입출력 없음(디스크 사용량은 트랜잭션 밖에서 잼 — 동시 요청 몇 개만큼 한도를 살짝 넘을 수 있으나 64KiB 단위라 무시 가능).
- **의존성(A30)**: `modernc.org/sqlite v1.64.0` 하나(cgo 없음), go.sum 고정, govulncheck 깨끗, PROTOCOL·S1.md의 (제안) 변경이 코드와 같음.
