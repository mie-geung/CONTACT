# S1a 최종 검정 (PR #2, 브랜치 `s1a-core`)

- 판정: **통과** — 머지한다.
- 대상: `git diff origin/main...origin/s1a-core` (머리 커밋 9ce92a5), 명세 `docs/stages/S1.md` [a], 넓은 검정 보고 `docs/verification/reports/S1a-wide.md`.
- 검정자는 앞 작업자(개발·넓은 검정·고침)의 설명을 믿지 않고 코드·테스트·CI를 직접 다시 확인했다.

## (a) S1.md [a] 완료 기준

| 항목 | 결과 |
|---|---|
| [a] 테스트 이름 61개(strict·auth·devices·envelopes·cleanup·ratelimit·기타) | 모두 있음(`func 이름(` 을 하나씩 grep). 퍼즈 3개 포함 |
| `go vet`, `gofmt` | 깨끗(직접 실행) |
| `govulncheck` | CI server 작업 로그 "No vulnerabilities found."(이 환경은 vuln.go.dev 에 닿지 않아 로컬 실행 불가 — CI 결과로 확인) |
| arm64 빌드 | 로컬 `GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build` 성공, CI 도 같은 단계 성공 |
| SQLite DSN·쓰기 1/읽기 4(query_only)·표 4개·색인 6개(+last_seen)·`user_version`=1·AUTOINCREMENT·BLOB 열 | 코드(`store.go`)로 확인 |
| 서명 미들웨어·등록 특례·`last_seen_day` 하루 한 번·배달 토큰 고정 가짜 해시 비교 | 코드(`auth.go`, `server.go`, `devices.go`)로 확인 |
| 봉투 보내기 순서(IP → 415/413 → 400 → 404 → 받는 사람 제한 → 507 대기 → 507 디스크 → 저장 → OnEnvelope) | `envelopes.go` 순서 일치(넓은 검정 2번의 바이트 한도가 400 과 404 사이에 들어감, PROTOCOL 3.2 에 적힘) |
| 청소(30초·10분 checkpoint·90일 기기, `CleanupOnce(now)`), 기기 삭제 한 트랜잭션 → 커밋 뒤 `OnDeviceDeleted` | 확인 |
| 요청 제한·`Retry-After`·표 상한 10만·5분 비우기·IP별 동시 처리 | 확인 |
| 종료 순서(Shutdown → 처리 중 요청 대기 → 청소 멈춤 → checkpoint → DB 닫기) | `run.go` 확인 |
| `OnEnvelope`/`OnDeviceDeleted(id, blobIDs)` 자리 | 있음(S1.md 에 모양 변경 (제안) 기록) |
| PROTOCOL 변경을 같은 PR 에서 문서화 | PROTOCOL 3.1·3.2·3.6·4.2·14 에 (제안) 으로 적힘 |

## (b) 넓은 검정 높음·중간 처리 확인(코드로)

| 번호 | 심각도 | 확인 |
|---|---|---|
| 1 가져오기 메모리 | 높음 | `store.FetchEnvelopes` maxBytes(1MiB, 첫 봉투 예외, `more`), `writeFetchResponse` 가 봉투마다 b64u 로 바로 씀, `fetchSlots` 서버 전체 32 + 5초 대기 뒤 429. `TestFetchByteCap`·`TestFetchByteCapPaging`·`TestFetchMemoryBounded`·`TestFetchInFlightLimit` 통과(직접 실행) |
| 2 IP 하나로 디스크 채우기 | 중간 | `allowIPTiers(… limEnvBytes48, limEnvBytes …)` 로 body 바이트를 /48·/64 별로 셈, `InsertEnvelope` 가 대기 body 합계 64MiB 검사. `TestEnvelopeByteLimitPerIP`·`TestMailboxBytesFull` 통과 |
| 3 IPv6 로 등록 한도 피하기 | 중간 | 등록이 /48(30) → IP(10) → 서버 전체(1,000) 순, 뒤에서 거절되면 `Refund`. `TestRegisterLimitIPv6Group48`·`TestRegisterLimitGlobal` 통과 |

낮음 8개도 보고서의 처리 결과대로 코드·문서에 반영된 것을 확인했다(4 `NonceTTL`=11분, 5 기기당 제한 → `RecordNonce` 순서, 7 `tightenFileModes`, 8 `DeleteInactiveDevice`, 9 루프백 검사, 10 `inflightCounter`, 6·11 PROTOCOL 문서화).

## (c) 로컬 재실행

- 서버(go1.27.5): `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 8개 패키지 모두 ok.
- 앱(PR 은 앱을 바꾸지 않음, 그래도 실행): `dart format --set-exit-if-changed` 0 changed, `flutter analyze` No issues, `flutter test` 27개 통과.

## (d) CI

- 9ce92a5: changes·server·ci-ok success, app·android-build·ios-build skipped(앱 변경 없음 — CI 설계대로).
- 이 보고서 커밋 뒤 CI 를 다시 확인하고 머지한다.

## (e) 비밀·개인정보·디버그 코드

- 추가된 줄에서 `fmt.Print`·`println`·`log.Print`·TODO/FIXME·`t.Skip`·비밀 키 모양·로컬 경로를 찾았으나 없음. 바뀐 파일은 `server/`·`docs/` 뿐. 커밋 작성자는 저장소 설정 값 하나.
- 로그는 시작·종료 단계·청소 개수·op 이름뿐(코드로 확인, `TestNoRequestLogging` 통과).

## (f) 사용자 확정 사항

- "서버: Go + SQLite, 출시도 라즈베리파이 (확정)" 그대로(cgo 없는 modernc.org/sqlite, arm64 빌드). PR 의 문서 변경은 모두 (제안) 표시이고 (확정) 항목을 바꾸지 않음.

## 새로 본 것 (모두 낮음 — 불통과 사유 아님, S1b 계획 확인에서 참고)

| 번호 | 심각도 | 파일 | 내용 | 제안 |
|---|---|---|---|---|
| F1 | 낮음 | server/internal/api/server.go (`allowIPTiers`), PROTOCOL 3.6 | IPv6 /48 묶음 한도(등록 30/시간, 봉투 바이트 128MiB/시간)는 이동통신사처럼 한 /48 을 많은 가입자가 나눠 쓰는 망에서는 남 한 명이 같은 /48 의 정상 사용자 등록을 한 시간 막을 수 있다. 받아들인 절충(문서에 적힘)이고 설정으로 바꿀 수 있다. | S12 운영 안내에 "등록 429 가 잦으면 `rate_devices_per_hour_48` 을 올림"을 적기 |
| F2 | 낮음 | server/internal/auth/nonce.go | nonce 캐시(100만)는 기기당 300회/분 × 11분 ≈ 3,300 이라 기기 약 300개를 가진 공격자는 캐시를 넘쳐 가장 오래된 nonce 를 밀어낼 수 있다. 그래도 재전송하려면 남의 요청 원문(TLS 안)이 필요해 실제 위험은 작다. | 넘쳐 버릴 때 가장 오래된 기록의 시각보다 이른 ts 의 요청을 거절하는 "바닥 시각"을 두는 방안을 S1b 에서 검토 |
| F3 | 낮음 | server/internal/api/server.go (`signed`) | 서명 요청은 기기당 제한이 서명 검증 뒤라, 없는 기기 ID·틀린 서명 요청은 IP당 횟수 제한 없이(동시 20개만) DB 조회·Ed25519 검증을 하게 한다(라즈베리파이 CPU). PROTOCOL 3.6 설계대로이며 Cloudflare 가 앞에 있다. | 필요하면 서명 실패(401)를 IP별로 세는 한도를 S1b·S12 에서 검토 |

## 결론

S1.md [a] 완료 기준 충족, 넓은 검정 높음 1·중간 2 모두 코드와 테스트로 고쳐짐, 로컬 검사·테스트 통과, CI 초록, 비밀·디버그 코드 없음, 확정 사항 위반 없음, 새 높음·중간 없음 → **통과, 스쿼시 머지**.
