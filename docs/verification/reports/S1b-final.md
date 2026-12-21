# S1b 최종 검정 (PR #5, 브랜치 `s1b-blob-invite-ws`)

- 판정: **통과** — 머지한다.
- 대상: `git diff origin/main...origin/s1b-blob-invite-ws` (머리 커밋 ac43c7c, 48개 파일), 명세 `docs/stages/S1.md` [b]와 "S1b 계획 확인에서 보탬·정함", 넓은 검정 보고 `docs/verification/reports/S1b-wide.md`.
- 검정자는 앞 작업자(개발·넓은 검정·고침)의 설명을 믿지 않고 코드·테스트·CI를 직접 다시 확인했다.

## (a) S1.md [b] 완료 기준

| 항목 | 결과 |
|---|---|
| [b] 테스트 이름(blobs 11·invites 6·ws 13·계획 확인 보탬 15) | 모두 있음(`func 이름(`을 하나씩 grep). `TestWSClosedOnShutdown`은 `cmd/contact-server`, API 쪽은 `TestWSClosedOnShutdownAPI`. `TestWSCountsTowardConcurrentPerIP`는 넓은 검정 1번에서 규칙이 바뀌어 `TestWSNotCountedInConcurrentPerIP`·`TestWSPerIPLimit`로 바뀜(S1.md·PROTOCOL 3.4·3.6에 (제안)으로 적힘) |
| `go vet`, `gofmt` | 깨끗(직접 실행) |
| `govulncheck` | CI server 작업 성공(이 환경은 vuln.go.dev에 닿지 않아 CI 결과로 확인, `coder/websocket v1.8.17` 포함) |
| arm64 빌드 | 로컬 `GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build ./cmd/contact-server` 성공, CI도 같은 단계 성공 |
| blob 올리기 순서·예약·임시 파일→fsync→rename·폴더 0700·서버 무작위 ID | `api/blobs.go`, `blob/blob.go` 확인. 행 저장 전 기기가 지워지면 파일 `Discard` 후 404 |
| blob 받기·지우기(받는 사람만, 404 `not_found` 구분 없음, `Content-Length` + `LimitReader`, 행 삭제 커밋 → 파일 삭제) | 확인 |
| 경로별 기한(blob 5분, ws 업그레이드 전 기한 지움) | `extendIODeadlines`, `handleWS`의 `SetReadDeadline(time.Time{})` 확인 |
| 초대(멱등·409·20개 429·claim 한 문장 DELETE) | `invites.go`·`store` 확인 |
| ws(서명 → Origin 400 → 업그레이드 머리 400 → IP별 429 → 전체 429, 압축 끔, 읽기 한도 1KiB, 기기당 2개, ping 30/60초) | `realtime.go`, `ws/hub.go` 확인 |
| `OnEnvelope` 배달 고루틴(1,024 채널, 꽉 차면 버림), 종료 순서 http → 배달 → 청소 → checkpoint → DB | `ws/dispatch.go`, `run.go` 확인 |
| 받는 사람별 seq·DB 판 2 이전, 약한 `sign_pub` 거부, 서명 실패 한도, nonce 넘침 경고, blob 바이트 한도 | 코드·해당 시험으로 확인 |
| 배포 파일(systemd 강화·`StateDirectoryMode=0700`·`GOMEMLIMIT`·`MemoryMax=512M`, 예시 설정 루프백 + `trust_cf_header`, cloudflared 주소, README 경고·메모리 표) | 확인. `TestDeployServiceHardening`·`TestDeployConfigExampleValid` 통과 |
| PROTOCOL 3·4장 변경을 같은 PR에서 문서화, 표 줄 ↔ 시험 연결 | PROTOCOL 3.1·3.2·3.4·3.6·4.2·4.3에 (제안)으로 적힘, PR 설명에 연결 표 있음 |

## (b) 넓은 검정 중간·낮음 처리 확인(코드로)

| 번호 | 심각도 | 확인 |
|---|---|---|
| 1 열린 ws가 IP 동시 처리 자리를 차지 | 중간 | `handleWS`가 업그레이드 뒤 `releaseConcSlot(r)`(`sync.Once`라 두 번 돌려주지 않음)으로 자리를 돌려주고, `wsPerIP`(기본 50)를 `defer Release`로 연결 끝까지 셈. `TestWSNotCountedInConcurrentPerIP`·`TestWSPerIPLimit` 통과(직접 5번 반복) |
| 2 기기 삭제와 ws 연결 경쟁 | 낮음 | `Hub.Serve`가 목록에 넣은 직후 `stillExists`로 DB 재확인 → 없으면 4001. 삭제는 커밋 뒤 `CloseDevice`라 빈틈 없음. `TestWSDeleteRaceClosesConn` 통과 |
| 3 닫는 코드 시험이 -1 허용 | 낮음 | `ws_raw_test.go` 날 프레임 클라이언트로 1008·1009·4000·4001·1001·1000을 정확히 비교 |
| 4 systemd 보호 줄 | 낮음 | 서비스 파일에 모두 있음. `@resources`에 Go 런타임이 꼭 쓰는 호출(prlimit64 등)은 없고 `SystemCallErrorNumber=EPERM`이라 걸려도 죽지 않음(`systemd-analyze syscall-filter @resources`로 확인). 실제 기기 확인은 USER_TODO |
| 5 PR 설명 표 연결 | 낮음 | PR 설명에 있음 |
| 6 ping 문구 | 낮음 | PROTOCOL 3.4 고침 |

## (c) 로컬 재실행

- 서버(go1.27.5): `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 10개 패키지 모두 ok.
- 흔들림 확인: `go test -race -count=5 -run 'TestWS|TestBlobConcurrentQuota|TestInviteConcurrentClaimOneWins|TestShutdownStopsDispatcher|TestAuthFailure'` (api·cmd) 모두 ok.
- 앱은 이 PR에서 바뀌지 않았다(CI의 app 작업도 건너뜀).

## (d) CI

- ac43c7c: changes·server·ci-ok success, app·android-build·ios-build skipped(앱 변경 없음). 이 보고서 커밋 뒤 다시 확인하고 머지한다.

## (e) 비밀·개인정보·디버그 코드

- 바뀐 비시험 코드에서 `fmt.Print`·`println`·`log.Print`·TODO·비밀 문자열 없음. 새 로그는 단계 이름·개수·오류 종류뿐(경로·IP·ID·토큰·nonce·본문 없음). 예시 설정·서비스 파일에 비밀 없음.

## (f) 사용자 확정 사항

- (확정) 항목은 바뀌지 않았다. 새로 정한 것은 모두 (제안)으로 S1.md·PROTOCOL에 적힘. 외부 의존은 명세에 있던 `coder/websocket v1.8.17` 하나뿐. 서버는 이름·전화번호·연락 관계·접속 로그를 저장하지 않는다(blob·초대 행은 ID·크기·만료만).

## 새로 발견한 문제

- 높음·중간: 없음.
- 참고(낮음, 고치지 않아도 됨): 서비스 파일의 `RestrictAddressFamilies`가 명세의 `AF_INET AF_INET6 AF_UNIX`보다 좁다(`AF_UNIX` 뺌). 서버는 TCP만 쓰므로 문제없고, S10에서 나가는 연결을 열 때 함께 본다.
