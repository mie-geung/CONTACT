# S1b 넓은 검정 보고 (PR #5, 브랜치 `s1b-blob-invite-ws`)

- 대상: `git diff origin/main...origin/s1b-blob-invite-ws` (커밋 13a6aad, 42개 파일), 명세 `docs/stages/S1.md` [b]와 "S1b 계획 확인에서 보탬·정함", `docs/PROTOCOL.md` 3·4장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 PR 설명을 믿지 않고 직접 확인했다. 임시 코드는 모두 `/tmp/s1b/`에만 두었고 커밋하지 않았다(이 보고서만 커밋).
  - 로컬 다시 돌림: `go version` = go1.27.5, `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 10개 패키지 모두 통과.
  - CI(13a6aad): changes·server·ci-ok success(앱 쪽은 바뀐 것이 없어 skipped). server 로그에 go1.27.5, arm64 빌드, govulncheck "No vulnerabilities found." (`coder/websocket v1.8.17` 포함).
  - **서버 실행 파일을 실제로 띄워 공격**: PR 브랜치를 빌드한 `/tmp/s1b/srv`와 main(S1a)을 빌드한 `/tmp/s1b/srv_main`을 새 폴더·새 설정으로 띄우고, 직접 짠 클라이언트(서명·배달 토큰·**날 TCP로 쓴 WebSocket 프레임 읽기/쓰기**)로 아래 표의 공격을 했다.
  - 패키지 안 임시 시험(복사본에서): ws 닫는 코드 분포(160번), 기기 삭제와 ws 연결 경쟁(150번).
  - systemd: `systemd-analyze verify`·`systemd-analyze security --offline=yes`로 서비스 파일을 검사했다. 이 작업 환경은 systemd가 PID 1이 아니라 **서비스로 실제로 띄워 보지는 못했다**(아래 4번, 실제 라즈베리파이 설치 때 확인 필요).

## 직접 공격한 것 (실제 서버)

| 공격 | 결과 |
|---|---|
| **blob 경로 조작**: `GET /v1/blobs/..%2F..%2Fdb%2Fcontact.db`, `%2e%2e`, `../db/contact.db`, `tmp`, `ID%00`, `ID/`, 소문자 ID, `%41` 섞기 | 모두 404 `not_found`(정리 안 된 경로는 S1a 규칙으로 404). 쿼리 붙임 400 |
| blob `to=../../x`, `to` 두 번, `to=…%3D`, `ttl=3601` | 400. 파일 이름은 늘 서버가 만든 무작위 ID |
| 남이 받기·남이 지우기(IDOR) | 404 `not_found` / 204 인데 파일·행 그대로(받는 사람은 다시 200) |
| Content-Type `; charset=x`·없음·`image/jpeg` / 대문자 | 415 / 201 |
| chunked / Content-Length+chunked 둘 다 / 10MiB+1 | 411 / 411 / 413(본문 읽기 전) |
| 본문을 반만 보내고 끊음 / Content-Length보다 길게(뒤에 다음 요청처럼 보이는 쓰레기) | 400, 임시 파일 0개 / 201(정확히 CL만 저장) + 뒤 쓰레기는 다음 요청으로 해석되어 400 |
| 파일·폴더 권한 | `blobs`·`blobs/tmp`·`db` 0700, blob 파일 0600 |
| HEAD / Range | 405 / Range 무시하고 200 전체 |
| **디스크 채우기 + 동시 올리기**: `disk_limit_bytes`=40MiB, 5MiB × 30개 동시 | 201 정확히 7개(35MiB), 507 `server_full` 23개 — 예약으로 한도를 넘지 못함 |
| 느린 올리기 2개(10MiB 예약)를 잡아 둔 채 6MiB 올리기 / 봉투 보내기(한도 25MiB) | 507 `server_full` / 201. 끊으면 예약이 풀려 다시 정상 |
| 올리기 도중 SIGTERM | 10초 뒤 강제 종료(S1a 규칙), 임시 파일 0개, 다음 시작 정상 |
| 느린 올리기 40초(5KB/s) / 느린 받기 88초(30KB/s, 2MiB) | 둘 다 끝까지 성공(서버 30·60초 기한에 안 끊김) |
| **초대 claim 경쟁**: 같은 초대에 동시 claim 200개 × 5번 | 매번 200 정확히 1개, 404 199개 |
| 두 기기가 같은 ID로 동시에 만들기 × 5번 | 늘 201 1개 + 같은 주인 200 + 다른 주인 409 |
| 한 기기가 초대 60개 동시 만들기 | 201 정확히 20개, 429 `too_many_invites` 40개 |
| claim 본문 변형(모르는 키·`"ID"`·패딩·`[]`·빈 본문·쿼리) / 지운 기기의 초대 claim | 400 / 404 |
| claim 기본 한도 | 20번 뒤 429 |
| **ws 인증**: 서명 없음 / 없는 기기 / 같은 업그레이드 머리 재전송 / POST | 401 JSON `bad_signature` / 401 `unknown_device` / 둘째 401 `replay` / 405 |
| `Origin` 있음(빈 값 포함) / `Sec-WebSocket-Version: 8` / `Upgrade` 없음 | 모두 400 JSON(`application/json`) |
| `permessage-deflate` 요청 | 101인데 압축 안 함(정상) |
| **닫는 코드(날 프레임으로 확인)**: 앱이 데이터 보냄 / 1KiB 넘는 프레임 / 정확히 1,024바이트 / 같은 기기 셋째 연결 / 기기 삭제 / 서버 종료 / 앱이 먼저 닫음 | 1008 / 1009 / 1008 / 가장 오래된 것 4000 / 4001(두 연결 모두) / 1001 / 1000 되돌려 줌 — PROTOCOL 3.4와 같음 |
| 닫기 인사에 답하지 않음 | 닫기 프레임 뒤 정확히 2.0초에 TCP 끊김 |
| 서버 전체 한도 3에서 5개 연결 | 101 3개, 429 JSON 2개 |
| **느린 클라이언트**: 전혀 읽지 않고 pong 도 안 함 + 그 기기로 봉투 200개 동시 | 봉투 200개 69ms(막히지 않음), 연결은 90초 뒤 닫힘(30초 ping + 60초 대기) |
| **서버 종료**: ws 3개(닫기에 답함·답 안 함·아예 안 읽음) 중 SIGTERM | 모두 1001, 답 안 한 것도 2초 뒤 끊김, 전체 종료 2.01초, 로그 순서 http → 배달 → 청소 → checkpoint |
| **한 IP에서 ws 20개 연 뒤** 21번째 ws / ws 가진 기기의 가져오기 / 그 기기로 봉투 / `/healthz` | **모두 429** (아래 1번) |
| **기기 삭제와 ws 연결을 동시에** 150번 | **6번은 지운 기기의 ws가 열린 채 남음** (아래 2번) |
| **서명 실패 한도**: 틀린 서명 65번 → 같은 IP의 올바른 서명 요청 | 401 60번, 429 5번 → 올바른 요청도 429 `Retry-After: 1`(설계대로). 서명 없는 봉투 보내기는 201 |
| 시각 1시간 틀린 요청 80번 → 올바른 요청 | 모두 401 `clock_skew`, 올바른 요청 200(세지 않음) |
| **약한 열쇠 등록** 12가지(작은 위수 점 × 부호 비트, `ec…7f`/`ec…ff`, y=p, y=p+1, y=0 부호 1). 항등원 계열은 `ed25519.Verify`가 실제로 위조 서명(`01 00…‖0…`)을 **받아들이는 것을 확인**한 뒤 보냄 | 12개 모두 400 `bad_request`, 기기 안 생김 |
| **DB 판 1 → 2**: main(S1a) 서버로 봉투 6개(서버 전체 seq 1~6) 만든 DB를 S1b로 엶 | user_version 2, 가져오기 seq 그대로(a=[1 3 5], b=[2 4 6]), 새 봉투 a=7·b=7(받는 사람별), 새 기기 c=939,120,852,076(무작위 시작). 색인 `envelopes_to_rseq` UNIQUE, `envelopes_to_seq` 없음 |
| 판 2 DB를 S1a 서버로 엶 | "이 서버보다 새 판의 DB"로 종료 1 |
| **고아 파일 정리**: 행 없는 파일, 파일 없는 행, 크기 다른 파일, 행 있는 이름을 바깥 파일 심볼릭 링크로, 행 없는 이름의 링크, 낯선 이름, ID 모양 폴더, tmp 안 파일·깊은 폴더 | 고아 파일·크기 다른 파일 지움, 그 행들 지움(GET 404), 링크·낯선 이름·폴더는 건드리지 않고 "개수=5" 경고만, **바깥 파일 무사**, tmp 비움, 정상 blob 200 |
| `blobs/tmp`를 바깥 폴더 링크로 바꾸고 시작 | 링크만 지우고 0700 폴더로 다시 만듦, 바깥 폴더 내용 무사 |
| 로그 전체(위 모든 실행) | 시작·종료 단계·경고 문구와 개수뿐. 경로·IP·ID·토큰·nonce·본문 없음 |

## 확인한 부분과 관점 수

이번 PR이 건드린 부분 13개 × 120 = **1,560개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A01 서버 기기 등록·삭제 API | 약한 열쇠, 삭제 때 ws·blob 정리 | 60 | 60 |
| A02 서버 요청 서명 인증 | 서명 실패 한도, nonce 넘침 경고 | 58 | 62 |
| A03 서버 봉투 보내기 | 받는 사람별 seq, 디스크에 blob 더함, 배달 대기열 | 56 | 64 |
| A04 서버 봉투 가져오기·확인 삭제 | rseq 가져오기 | 46 | 74 |
| A05 서버 만료 청소 | blob 행+파일·초대 청소 | 50 | 70 |
| A06 서버 사진 blob | 새로 만듦 | 72 | 48 |
| A07 서버 초대 만들기·사용 | 새로 만듦 | 58 | 62 |
| A09 서버 실시간 연결(WebSocket) | 새로 만듦 | 70 | 50 |
| A10 서버 요청 수 제한·남용 막기 | blob 바이트·서명 실패·Peek/Charge·ws 동시 수 | 56 | 64 |
| A11 서버 알림 발송(APNs/FCM) | `push.Notifier`·Noop·배달 고루틴 | 30 | 90 |
| A12 서버 SQLite 저장·이전 | 판 1→2 이전, blobs·invites 함수 | 52 | 68 |
| A13 서버 설정·시작·종료·배포 파일 | 새 설정 키, 시작 정리, 종료 순서, systemd·cloudflared·README | 62 | 58 |
| A30 CI·빌드·의존성·문서 | `coder/websocket`, PROTOCOL·S1.md 고침 | 40 | 80 |
| **합계** | | **760** | **800** |

해당 없음은 대부분 앱 쪽 질문(Q069·Q070·Q074·Q075·Q077·Q078·Q080, Q087~Q112 디자인·언어·플랫폼)과 이번 PR에 없는 암호(Q022~Q025·Q029·Q030 래칫·봉인)다. A08(초대 웹 페이지)은 S5 몫이라 이번 PR이 건드리지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 1 · 낮음 5

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A09-Q042, A10-Q041, A10-Q065, A09-Q063 | 중간 | server/internal/api/server.go:373-383, server/internal/api/realtime.go:44-75, docs/PROTOCOL.md 3.4(148줄)·3.6(169·185줄), server/deploy/config.example.json | **열린 ws가 IP별 동시 처리 수(20)를 계속 차지해서, 같은 IP 뒤 사용자 20명이 앱을 열어 두면 그 IP의 모든 요청이 429가 된다.** 실제 서버에서 한 IP로 ws 20개를 연 뒤 21번째 ws, **ws를 가진 기기 자신의 가져오기**, 그 기기로 봉투 보내기, `/healthz`까지 모두 429였다. 그래서 `ready`/`new`를 받고도 가져오기를 못 한다. IPv4 이동통신 CGNAT·회사·학교 와이파이처럼 많은 사람이 공인 IP 하나를 나눠 쓰는 곳에서 생긴다(`trust_cf_header`로 보는 IP가 그 공인 IP). 같은 망의 한 사람이 기기 10개 × 2연결로 그 IP의 모든 CONTACT 사용자를 막을 수도 있다. 명세(PROTOCOL 3.6 "열린 실시간 연결 수 포함")를 그대로 구현한 것이라, 코드 버그라기보다 명세의 결함이다. | (제안, PROTOCOL 3.4·3.6·S1.md 고침) ws는 요청 동시 처리 수에서 빼고 **따로** 센다: 업그레이드가 성공하면 `conc` 자리를 돌려주고, Hub에 IP별 ws 수 한도(새 설정 `max_ws_per_ip`, 기본은 예: 20~50)를 두어 넘으면 업그레이드 전에 429. 이러면 ws가 많아도 가져오기·보내기는 그대로 되고, ws 남용은 ws 한도와 서버 전체 `max_ws_total`이 막는다. 시험: 한 IP에서 ws 20개 연 뒤 가져오기 200, `max_ws_per_ip`+1번째 ws 429, ws 닫으면 자리 돌아옴. `TestWSCountsTowardConcurrentPerIP`는 새 규칙에 맞게 바꿈. |
| 2 | A09-Q008, A09-Q065, A01-Q064 | 낮음 | server/internal/api/realtime.go:57-74, server/internal/ws/hub.go:157-185·322-331, server/internal/api/server.go `DeviceDeleted` | **기기 삭제와 ws 연결이 겹치면 지운 기기의 ws가 남는다.** `signed`가 기기를 확인한 뒤 `hub.Serve`가 목록에 넣기 전에 `DELETE /v1/devices/me`(또는 90일 청소)가 `CloseDevice`를 부르면, 그때는 목록에 없어 닫지 못하고 뒤이어 연결이 등록된다. 임시 시험에서 150번 중 6번 지운 기기의 연결이 열린 채 남았다(앱이 pong을 하는 한 계속). PROTOCOL 3.2 "실시간 연결을 닫음"과 다르다. 내용이 새지는 않음(지운 기기에는 봉투가 오지 않음) — ws 자리·IP 동시 수 자리만 차지. | `Hub`가 `CloseDevice`한 ID를 잠깐(예: 1분) 기억하고 `Serve`가 목록에 넣을 때 그 ID면 바로 4001로 닫거나, `handleWS`가 `Serve`로 등록한 직후 `getDevice`로 다시 확인해 없으면 `CloseDevice`. 시험: 서명 확인과 `Serve` 사이에 갈고리를 넣어 그 사이 기기를 지우면 연결이 4001로 닫힘. |
| 3 | A09-Q113, A30-Q113, A30-Q120 | 낮음 | server/internal/api/ws_test.go:93-112(`expectClosed`), 244, 255-272, 297-308, 317 | **ws 닫는 코드 시험이 실제 결함을 가릴 수 있다.** `expectClosed`가 코드 -1(닫기 프레임 없이 끊김과 같은 값)을 받아들여, `TestWSClientMessageCloses`·`TestWSClosedOnShutdownAPI`는 서버가 닫는 인사 없이 TCP만 끊어도 통과한다. PROTOCOL 3.4의 1009·4000·4001은 어느 시험도 코드를 확인하지 않는다(`TestWSMaxTwoConnections`·`TestWSClosedOnDeviceDelete`·1KiB 프레임은 닫혔는지만 봄). **지금 코드는 맞다**: 날 프레임으로 1008·1009·4000·4001·1001·1000을 모두 직접 확인했고, 라이브러리 클라이언트로도 160번 중 -1은 한 번도 나오지 않았다. 앞으로 바뀌면 시험이 잡지 못한다는 문제다. | 시험에 날 프레임 읽기 도우미(TCP로 업그레이드 → 프레임 머리 해석 → 닫기 프레임 코드 반환)를 두고 1008·1009·4000·4001·1001을 정확히 비교한다. -1 허용은 없앤다(날 프레임은 라이브러리의 `net.ErrClosed` 바꿔치기가 없음). |
| 4 | A13-Q007, A13-Q036, A13-Q082 | 낮음 | server/deploy/contact-server.service:31-46 | systemd 보호 설정은 명세의 줄을 모두 갖췄고 `systemd-analyze security` 노출 2.1(OK)이다. 다만 Go 서버에 필요 없는 권한이 몇 개 남았다: `SystemCallArchitectures=native` 없음(다른 ABI 시스템 호출), `ProtectClock`·`ProtectKernelLogs`·`ProtectHostname`·`ProtectProc=invisible`·`ProcSubset=pid`·`MemoryDenyWriteExecute` 없음, `SystemCallFilter`에 `@privileged`·`@resources`가 들어 있음, `RestrictAddressFamilies`의 `AF_UNIX`. 또 허용 목록 밖 시스템 호출은 기본이 **프로세스 강제 종료(SIGSYS)**라, 라즈베리파이의 systemd 판의 `@system-service` 목록과 Go 1.27 런타임이 맞지 않으면 서버가 바로 죽는다. 이 환경에서는 서비스로 띄워 보지 못했다. | 위 줄들을 더한다: `SystemCallArchitectures=native`, `SystemCallFilter=~@privileged @resources`, `SystemCallErrorNumber=EPERM`(죽지 않고 EPERM), `ProtectClock=yes`, `ProtectKernelLogs=yes`, `ProtectHostname=yes`, `ProtectProc=invisible`, `ProcSubset=pid`, `MemoryDenyWriteExecute=yes`, (Go 표준 라이브러리만 쓰면) `RestrictAddressFamilies=AF_INET AF_INET6`. S10 전까지는 `IPAddressAllow=localhost` + `IPAddressDeny=any`도 가능(S10에서 APNs/FCM 나가는 연결 때 풀기). `TestDeployServiceHardening`에 줄 추가. README에 "설치 뒤 `systemd-analyze security contact-server`와 `journalctl`로 SIGSYS 없는지 확인"을 적고, 실제 Pi 확인은 사용자 할 일(S12)로. |
| 5 | A30-Q118 | 낮음 | PR #5 설명, docs/stages/S1.md "완료 기준" | 완료 기준 "PROTOCOL 3·4장의 모든 경로·오류 코드·제한이 테스트로 덮임(**표의 각 줄에 테스트 이름 연결을 PR 설명에 적음**, S1b가 나머지)"인데 PR 설명은 명세 시험 이름 목록만 있고 표 줄 ↔ 시험 연결이 없다. 검정자가 grep으로 보니 3.1·3.2·3.6 표의 S1b 줄은 시험이 있었으나, 3.4의 닫는 코드(1009·4000·4001)는 시험이 없다(3번). | PR 설명에 PROTOCOL 3.1(오류 코드)·3.2(경로)·3.4(닫는 코드)·3.6(제한) 표의 S1b 줄마다 시험 이름을 적은 표를 더한다. 3번을 고치면 3.4 줄도 채워진다. |
| 6 | A09-Q118 | 낮음 | docs/PROTOCOL.md 3.4(145줄), server/internal/ws/hub.go(run의 ping) | 문서 "서버가 30초마다 ping, 60초 응답 없으면 닫음"을 읽으면 마지막 응답 뒤 60초 안에 닫힐 것 같지만, 실제로는 ping을 30초 뒤에 보내고 그때부터 60초를 기다려 **최대 90초** 뒤에 닫는다(실제 서버로 90.0초 확인, 닫는 코드 1000). 또 규약 위반 프레임(마스크 없음)은 1002가 아니라 1000으로 닫힌다(PROTOCOL의 "그 밖 1000"과는 맞음). 동작은 문제없고 문서가 모호하다. | PROTOCOL 3.4를 "30초마다 ping을 보내고, 그 ping에 60초 안에 응답이 없으면 닫음(조용한 연결은 최대 90초 뒤 닫힘), 닫는 코드 1000"으로 정확히 적는다(제안). 앱 재연결 판단(S4)이 이 값을 쓴다. |

## 처리 결과 (②' 고침)

고친 수 6 · 보류 0. 모두 커밋 `d71c492`.

| 번호 | 처리 | 무엇을 했나 | 시험 |
|---|---|---|---|
| 1 | 고침 (`d71c492`) | 업그레이드가 끝나면 IP별 동시 처리 자리를 돌려주고(`releaseConcSlot`, `server/internal/api/server.go`), 열린 연결은 새 한도 `max_ws_per_ip`(기본 50, IP(/64)당)로 따로 셈(`handleWS`, `wsPerIP`). 순서: Origin 400 → 업그레이드 머리 400 → IP별 ws 429 → 서버 전체 429. PROTOCOL 3.4·3.6, S1.md, `config.example.json`, README 운영 안내 고침. | `TestWSNotCountedInConcurrentPerIP`(동시 처리 한도 2에서 ws 3개 연 뒤 `/healthz`·그 기기의 가져오기 200), `TestWSPerIPLimit`(한도+1번째 429 `Retry-After: 1`, 서버 전체 자리를 쓰지 않음, 닫으면 자리 돌아옴), `TestLimitsFromWSPerIP`, 설정 기본값 시험. 옛 `TestWSCountsTowardConcurrentPerIP`는 새 규칙과 반대라 지움. |
| 2 | 고침 (`d71c492`) | `Hub.Serve(c, dev, stillExists)`: 목록에 넣은 직후 DB에서 기기를 다시 확인해 없으면 `ready` 없이 4001. 삭제는 DB 커밋 뒤 `CloseDevice`를 부르므로, 목록에 넣은 뒤 기기가 있으면 그 뒤의 삭제가 이 연결을 닫는다. DB 오류면 닫지 않음. | `TestWSDeleteRaceClosesConn`(시험 갈고리 `beforeWSServe`로 서명 확인 뒤·목록에 넣기 전에 기기를 지움 → 4001). 고치기 전 코드로 돌리면 실패하는 것을 확인. |
| 3 | 고침 (`d71c492`) | 시험용 날 프레임 클라이언트 `server/internal/api/ws_raw_test.go`(손으로 업그레이드, 프레임 머리 해석, 닫기 프레임 코드 비교, 코드 없는 닫기·끊김은 실패). `expectClosed`(-1 허용)를 없앰. | `TestWSClientMessageCloses`(1008, 정확히 1,024바이트 1008, 1,025바이트 1009), `TestWSClientCloseEchoed`(1000), `TestWSMaxTwoConnections`(4000), `TestWSClosedOnDeviceDelete`(두 연결 모두 4001), `TestDeleteDeviceRemovesEverything`(4001), `TestWSDeleteRaceClosesConn`(4001), `TestWSClosedOnShutdownAPI`(1001). 각 15번 반복 race 통과. |
| 4 | 고침 (`d71c492`) | 서비스 파일에 `SystemCallArchitectures=native`, `SystemCallFilter=~@privileged @resources`, `SystemCallErrorNumber=EPERM`, `ProtectClock`·`ProtectKernelLogs`·`ProtectHostname`, `ProtectProc=invisible`, `ProcSubset=pid`, `MemoryDenyWriteExecute`, `RestrictAddressFamilies=AF_INET AF_INET6`, `IPAddressAllow=localhost`+`IPAddressDeny=any`. `systemd-analyze security --offline=yes` 노출 2.1 → 1.1. README에 설치 뒤 확인 명령, USER_TODO에 사용자 확인, S10.md에 "나가는 연결 생기면 IP 줄 풀기". | `TestDeployServiceHardening`에 새 줄 모두 + `SystemCallFilter` 두 줄 순서 확인. 실제 systemd로 띄우는 확인은 여전히 사용자 할 일(이 환경에 systemd 없음). |
| 5 | 고침 | PR #5 설명에 PROTOCOL 3.1·3.2·3.4·3.6 표의 S1b 줄 ↔ 시험 이름 연결 표를 더함. | — |
| 6 | 고침 (`d71c492`) | PROTOCOL 3.4를 "30초마다 ping, 그 ping에 60초 안에 응답 없으면 닫음(코드 1000), 조용한 연결은 최대 90초"로 고침. `ws/hub.go` 꾸러미 설명도 같게. | 동작은 그대로(`TestWSPingTimeoutCloses`). |

## 문제 없음으로 확인한 주요 항목 (요약)

- **blob(A06)**: 파일 이름은 `randomID()` 16바이트의 b64u만, `{id}`는 `strict.B64u(…,16)`라 폴더 밖으로 못 나감(직접 공격 10가지 404). 쓰기 순서 임시 파일(0600) → `io.CopyN` → 남은 바이트 확인 → fsync → rename → 폴더 fsync, 실패 시 임시 파일 삭제(끊김·짧음·서버 종료 모두 tmp 0개). 예약은 `Reserve`(잠금 안에서 DB 측정)·`Commit`(잠금 안에서 행 저장 후 합계로 옮김)·`Release`(defer)로 두 번 세기·덜 세기 없음, 동시 30개에서 한도까지 정확히 7개. `Remove`는 `Lstat` 후 링크 자체만 지우고 보통 파일만 합계에서 뺌. 받기는 행(받는 사람·만료) 확인 → 파일 열기 → `Stat` 보통 파일·크기 같은지 → `Content-Length` + `LimitReader`. 오류 순서(PROTOCOL 3.6)는 코드와 `TestBlobErrorOrder`가 같음. 봉투 디스크 계산에 `Blobs.Used()`(파일+예약) 더함. 남은 디스크를 예약만 잡아 막는 공격은 실제로 파일을 채우는 것(S1a에서 받아들인 한계)보다 비싸 새 위험이 아님(IP당 20개 × 5분 상한, /64·/48 바이트 한도).
- **청소·시작 정리(A05·A06)**: 만료 blob은 행 삭제 커밋 → 파일 삭제, 초대는 `expires_at <= now` 삭제, 청소 로그는 개수만. 시작 때 tmp 통째로 비우고 다시 만들기(심볼릭 링크여도 링크만 지움), 고아 파일·크기 다른 파일 삭제, 낯선 항목은 개수만 경고. 기기 삭제·90일 청소 둘 다 `DeviceDeleted`(ws 닫기 + blob 파일 삭제).
- **초대(A07)**: claim 한 문장 `DELETE … WHERE id=? AND expires_at>?` — 동시 200개 × 5번 모두 정확히 1개 성공. 만들기는 쓰기 연결 1개 + `_txlock=immediate` 트랜잭션 안에서 주인·개수 확인이라 동시 60개에서 정확히 20개, 같은 ID 경쟁도 201/200/409가 맞음. claim은 인증 없이 IP 20회/시간, 응답은 있음·없음·만료·이미 씀을 구분하지 않음.
- **ws(A09)**: 업그레이드 전 서명(401 JSON)·Origin(400)·업그레이드 머리(400 JSON)·전체 한도(429) 순서, 압축 끔, `SetReadLimit(1024)`, 읽기 고루틴이 데이터 프레임이면 1008, 쓰기·ping 맥락을 연결 맥락과 분리(닫는 인사 보장), 닫기 인사 2초, http.Server 기한 지우기(느린 클라이언트 90초까지 정상), 기기당 2개, `RegisterOnShutdown` + `inflightCounter`로 종료 2초. 느린(안 읽는) 클라이언트가 봉투 보내기를 막지 않음(배달 대기열 1,024, 넘치면 버림). `new`/`ready`에 내용·보낸 사람 없음.
- **서명 실패 한도(A02·A10)**: 헤더 형식 오류·`unknown_device`·`bad_signature`·`replay`만 `Charge`, `clock_skew`·성공은 안 셈, `Peek`는 칸을 만들지 않음, DB·Ed25519 전에 429. 공유 IP(NAT)에서 한 사람이 틀린 요청 60번으로 같은 IP의 서명 요청을 1분 막을 수 있는 것은 명세가 정한 받아들인 동작(README에 안내).
- **약한 열쇠(A01·A02)**: 작은 위수 y 5개 × 부호 비트, y ≥ p 모두 거부, 서명 검증·ID 비교 전 400. 위조 서명이 실제로 `ed25519.Verify`를 통과하는 열쇠도 등록되지 않음을 실제 서버로 확인.
- **seq·이전(A03·A04·A12)**: 판마다 한 트랜잭션, 새 DB도 0→1→2 경로, 판 3 이상 거부, 옛 봉투 `rseq = seq`, 옛 기기 `next_seq` = 지금까지 가장 큰 seq(그 기기에는 무작위가 아니지만 이전 시점 정보만이라 받아들일 만함), 새 기기는 `crypto/rand` 40비트 무작위 시작, 봉투 저장 트랜잭션 안 `UPDATE … RETURNING`이라 같은 기기 안에서 겹치거나 줄지 않음. 바뀐 색인으로도 받는 사람 조건 쿼리는 `envelopes_to_rseq` 앞부분을 씀.
- **배달 고루틴(A11)**: `Enqueue`는 막히지 않음(꽉 차면 버린 수만), 종료 순서 http → 배달 → 청소 → checkpoint → DB 닫기를 실제 로그로 확인, Notifier 오류는 종류만 로그.
- **설정·배포(A13)**: 새 설정 키 3개 1 이상 검사, 예시 설정이 `config` 검증 통과(루프백 + `trust_cf_header`), cloudflared 주소 일치, README에 같은 기계의 다른 프로그램이 `CF-Connecting-IP`를 꾸밀 수 있다는 경고, 메모리 어림 표, 백업하지 말 것. 서비스 파일 `StateDirectoryMode=0700`·`UMask=0077`·`DynamicUser`·`GOMEMLIMIT=384MiB`·`MemoryMax=512M`·`TimeoutStopSec=30`(최악 종료 ≈ 10 + 5 + 2초보다 김).
- **의존성(A30)**: `github.com/coder/websocket v1.8.17` 하나 더함(외부 의존 없음), go.sum 고정, govulncheck 깨끗, PROTOCOL 3.1·3.2·3.3·3.4·3.6·4.2·4.3과 S1.md의 (제안) 변경이 코드와 같음(위 6번 표현만 모호).
- **로그(Q028·Q035)**: 모든 실제 실행 로그에 경로·IP·ID·토큰·nonce·본문 없음. 새 경고(`nonce 캐시 넘침`, `배달 대기열`, `blob 폴더 낯선 항목`)는 개수만.

## 사용자 확인이 필요한 것
- 4번: 실제 라즈베리파이에 서비스로 설치한 뒤 `systemd-analyze security contact-server`, `journalctl -u contact-server`(SIGSYS·권한 오류 없음), `/var/lib/contact` 0700 확인 — 이 작업 환경에는 systemd가 없어 확인하지 못했다(S12 설치 안내 때).
