# S6a 최종 검정 (PR #9, 브랜치 `s6a-messaging`)

- 판정: **통과** — 머지한다.
- 대상 커밋: e25a041 (넓은 검정 보고·고침 반영 뒤). 이 판정 보고 커밋이 마지막 커밋이다.
- 앞 작업자(개발·넓은 검정·고침)의 설명을 그대로 믿지 않고 아래를 직접 다시 확인했다.

## (a) 명세 완료 기준 (docs/stages/S6.md S6a)
- 두 기기 대화 e2e 초록(실시간 경로 포함): `chat_two_devices_text_roundtrip` 은 폴링 간격을 1시간으로 두어 실시간 `new` 만으로 받는지 확인한다 — 통과.
- DB 이전 시험(`db_migrate_v1_to_v2`, `db_migrate_received_same_ms_ordered_by_server_ts`)·만료 경계 시험(`send_success_shortens_expiry_by_server_ts`, `expiry_uses_min_server_and_local`, `sender_clock_ignored_for_expiry`) 초록.
- F1(`outbox_same_ms_keeps_insert_order`)·F2(`too_early_kept_when_fetch_had_transient_failure`, `too_early_window_uses_server_now`) 초록.
- 명세에 적힌 시험 이름 48개(단위 29·e2e 6·넓은 검정 고침 13)를 이름으로 모두 찾았다. 빠진 것 없음. e2e 외에 건너뛰는(skip) 단위 시험 없음.
- PROTOCOL 3.4·7·8·9·11·13장 고침이 같은 PR 에 있다. 새 패키지 없음(`dart:io` WebSocket).

## (b) 넓은 검정의 높음·중간이 코드로 고쳐졌는지
- 1번(높음, 0ms 타이머 헛돌기): `envelope_sender.dart` `_schedule` 이 방마다 맨 앞(seq 가장 작은) 항목의 `next_try` 로만 예약하고, `_flushOnce` 는 막힌 방의 뒤 항목을 건너뛴다 — 두 규칙이 맞물려 머리가 기다리는 동안 깨어나지 않는다. 시험 `sender_no_busy_loop_when_room_head_backing_off` 통과.
- 2번(중간, peer_gone 이 풀리지 않음): `envelope_receiver.dart` 의 저장 트랜잭션(`extra`)에서 `rooms.clearPeerGone` 을 부른다. `envelope_store.dart` 는 차단 상대면 `extra` 를 부르지 않으므로 차단 상대의 봉투로는 풀리지 않는다. 단위·e2e(같은 토큰 재등록) `peer_gone_cleared_when_peer_writes_again` 통과.
- 낮음 12건 고침·1건(13번) 보류(S8 명세로 넘김, S6a 에는 방 시간 변경이 없어 생기지 않음) — 보류 이유 타당.

## (c) 로컬 검사 (직접 다시 돌림, 이 작업 폴더)
- app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 변경(133 파일), `flutter analyze` 문제 없음, `flutter test` **412 통과**·15 건너뜀(전부 e2e, 서버 주소 없을 때).
- server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race ./...` 전부 통과.
- e2e: CI 워크플로와 같은 명령으로 서버를 빈 포트(127.0.0.1:43135)에 `-config app/test/e2e/server-config.json -web-dir web` 로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **15개 모두 통과**. 서버 로그는 시작·폴더 권한 경고뿐(내용·ID 없음).
- web: `node --test web/test/*.test.mjs` 7개 통과.

## (d) CI
- 이 PR 의 GitHub Actions 는 "recent account payments have failed or your spending limit needs to be increased" 로 작업을 시작하지 못했다(`changes` 실패, 나머지 건너뜀). 코드 때문에 실패한 작업은 없다.
- 규칙(docs 의 "CI가 결제 문제로 멈춘 동안의 규칙")에 따라 위 (c) 로컬 검사로 대신했고, CI 결제 실패만으로 불통과시키지 않는다.
- 네이티브(android/·ios/) 파일 변경 없음 → Android/iOS 빌드 미확인 항목 없음.

## (e) 비밀·개인정보·디버그 코드
- 새 코드에 `print`·`debugPrint`·`log` 없음, TODO/FIXME 없음. 서명 헤더·주소를 로그에 남기지 않고 `toString` 에 값이 없다(`IoRealtimeConnector`·`RealtimeSocket`·`RealtimeClient` 등). 비밀 값·열쇠 파일 없음.

## (f) 사용자 확정 사항
- 읽음 표시 없음, 화면 글자 추가 없음(S6a 는 화면 없음), 서버 코드·저장 항목 변경 없음, 암호 원시 연산 직접 구현 없음. 어긋나는 것 없음.

## 새로 발견한 문제
- 높음·중간 없음.
