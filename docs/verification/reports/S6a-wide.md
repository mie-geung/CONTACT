# S6a 넓은 검정 보고 (PR #9, 브랜치 `s6a-messaging`)

- 대상: `git diff origin/main...origin/s6a-messaging` (커밋 9fbd345, 26개 파일), 명세 `docs/stages/S6.md` S6a, `docs/PROTOCOL.md` 3.4·7·8·9·11·13장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다. 검정용 코드는 모두 /tmp 복사본(`/tmp/s6v`, main 복사본 `/tmp/s6main`)에서 돌렸고 커밋하지 않았다.
- **CI 결제 문제**: 이 커밋의 GitHub Actions 는 "recent account payments have failed…"로 시작하지 못했다(코드 문제 아님, 다시 돌리지 않음). 대신 CI 와 같은 검사를 로컬에서 모두 돌렸다(복사본):
  - app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경(133 파일), `flutter analyze` 문제 없음, `flutter test` **399 통과**·14 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 명령(`-config app/test/e2e/server-config.json -web-dir web`)으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080` **14개 통과**(S6a 6개 포함). 서버 로그는 시작·권한 경고만.
  - web: `node --test web/test/*.test.mjs` 7개 통과.
  - 네이티브(android/·ios/) 변경 없음 → Android/iOS 빌드 미확인 항목 없음.
- 명세의 시험 이름(단위 29개·e2e 6개)이 모두 있는지 이름으로 대조했다 — 빠진 것 없음.

## 직접 공격 시험 (실제 Go 서버)

두 개(필요하면 세 개)의 실제 저장소(sqflite ffi) + 실제 Go 서버(8080: CI 설정, 8081: 한도를 좁힌 설정 `max_pending_bytes 3000`·`rate_envelopes_recipient_per_hour 12`·`max_ws_per_ip 1`). 기기 시계는 대부분 실제 시계(SystemClock), 보내기 실패는 실제 클라이언트를 감싼 `FlakyApi`(실제로 보낸 뒤 응답만 잃기·네트워크·507·429·500 흉내).

| # | 공격 | 결과 |
|---|---|---|
| T1 | 두 기기 모두 실시간 연결, 번갈아 20통 | 20통 모두·한 번씩·각자 보낸 순서 유지, 편지함 0. 양쪽 화면 순서는 다름(각자 자기 글이 먼저 — 보낸 것 = 보낸 때, 받은 것 = 서버 시각, 설계대로. 문제 12) |
| T2 | 80통 동시 보내기 → 실시간 `new` 만으로 받기 | 80통·중복 없음·순서 그대로, 가져오기 3쪽(묶기 동작) |
| T3 | 서버가 저장한 뒤 응답만 잃음 → 같은 바이트 재전송 → 서버에 두 벌 | 받는 쪽 1통만 표시, 두 번째는 복호화 실패로 버리고 ack(편지함 0), 뒤 글도 정상. mk 재사용 없음 |
| T4 | 507 → `failed` → 다시 보내기(새 암호화) 두 번 연타 | outbox 1행(두 번째는 `sending` 경로로 묶임), 받는 쪽 1통. 받는 쪽 순서는 뒤로 감(문제 12) |
| T5 | 429·500·연결 실패 연속 | `sending` 유지, 1·2·4초 뒤 같은 바이트로 성공, 중복 없음 |
| T6 | B 가 A 의 모든 msg_id(A 자신이 보낸 것·C 방의 것·B 자신의 것)를 `delete` 로 보냄 | B 자신의 메시지만 지워짐. A 의 글·C 방 글 그대로 |
| T7 | A 가 B 를 차단(DB) → B 의 `delete`·새 글 | 둘 다 적용 안 됨, ack 됨(편지함 0) |
| T8 | B 서버에서 삭제 → A 보내기 404 → `gone`·`peer_gone`·outbox 비움, `retry` → recipientGone, 지우기 → 로컬만 | 맞음. **그러나 B 가 같은 열쇠·같은 토큰으로 재등록하고(PROTOCOL 3.1 "90일 미사용 → 재등록, 친구가 가진 토큰 그대로") A 에게 글을 보내 A 가 받아도 A 는 영영 보낼 수 없다** — 양쪽 모두 상대 카드를 `CardKnownFriend` 로 판정해 hello 가 다시 갈 길이 없다(문제 2) |
| T9 | 서버 프로세스 3초 정지(SIGSTOP) 중 보내기 → 재개 | 실시간 다시 연결·보내기 성공, 받는 쪽 1통 |
| T10 | 앞/뒤 전환 300번 폭주(가짜 연결, 지연 무작위) | 끝에 열린 연결 정확히 1개, 뒤로 가면 0개 |
| T11 | 보내기 직후 백엔드 닫기(앱 종료 흉내, 첫 보내기는 네트워크 실패) → 같은 저장소로 다시 열기 | outbox 1행 남음 → 다시 열어 보냄 → 받는 쪽 1통, 상태 `sent` |
| T12 | 20KiB·4,000 코드 포인트 경계 | 제어 문자 4,000자 → `tooLong`(outbox·세션 그대로), 4,001자 → `tooLong`, 이모지 4,000개·따옴표 4,000개·제어 문자 3,000개+1 → 보내짐·받는 쪽 길이 그대로 |
| T13 | **1판(main) 앱으로 만든 실제 DB**(실제 서버로 연결·받은 글 3·보내지 못한 outbox 2)를 2판 앱으로 열기 | 판 2, 열·색인 생김, 받은 글 ttl = 방 ttl·`sort_at = created`, outbox `seq` 1·2, 남은 outbox 보내기·C 가 받음, 2판에서 주고받기 정상. 같은 ms 에 저장된 1판 행은 순서가 무작위(문제 9) |
| T14 | 실제 507(편지함 가득) → 비운 뒤 다시 보내기 | 507 은 `failed`, 그 뒤 받는 사람 한도 429 는 `sending` 유지(올바른 구분) |
| T15 | 실시간 IP 한도(429 업그레이드) | 두 번째 기기: 업그레이드 실패마다 가져오기 1번 + 폴링 예비로 받음(12초에 연결 시도 4번 — 간격 늘어남) |
| T16 | 시계 차이 재고 나서 기기 시계 +10분 | 업그레이드 401 → 가져오기가 offset 고침 → 다시 연결 성공 |
| T17 | **같은 방에 2통이 쌓인 채 오프라인**(첫 통 네트워크 실패) | **3초 동안 시계 읽기 13,527번·보내기 2번** — 보내기 예약이 0ms 타이머로 끝없이 돈다(문제 1) |
| T18 | 서버가 `ready` 직후마다 끊음(가짜) | 6초에 연결 6번·가져오기 6번(문제 7) |

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 10개 × 120 = **1,200개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A09 서버 실시간 연결 | 앱이 서명 업그레이드·닫는 코드·IP 한도와 맞물리는 방식(서버 코드는 안 바뀜) | 25 | 95 |
| A15 앱 X3DH식 시작·Ratchet | hello 로 peer_gone 끄기, too_early F2, 다시 보내기의 새 ratchet 단계·mk 재사용 | 30 | 90 |
| A16 앱 봉투 직렬화·검증 | 먼저 encode 해 보기(20KiB), DeletePayload | 10 | 110 |
| A17 앱 기기 DB·필드 암호화 | DB 2판 이전, seq INSERT, 새 열·색인, markResending | 45 | 75 |
| A18 앱 사라지기 엔진·Clock | 서버 시각으로 줄이기, sort_at, 만료 경계, sweep 알림 | 40 | 80 |
| A19 앱 서버 클라이언트·실시간·재시도 | realtime.dart·sync_service·poller·envelope_sender | 70 | 50 |
| A21 앱 친구 연결 | pairing_service 의 실시간·ChatService 연결, 재연결 peer_gone | 15 | 105 |
| A22 앱 대화 목록 | `chats()` 요약·정렬·사라진 대화 | 25 | 95 |
| A23 앱 대화방·보내기·받기·지우기 | ChatService 전부, 받기 delete·차단·중복 | 75 | 45 |
| A30 CI·빌드·의존성·문서 | PROTOCOL·USER_TODO·S6.md 일치, 시험 이름, 새 의존성 없음 | 35 | 85 |
| **합계** | | **370** | **830** |

해당 없음의 대부분은 S6a 에 없는 것(화면·디자인·언어·접근성 Q087~Q104, 플랫폼 Q105~Q112, 사진·알림, 서버 내부)이다. 다른 부분(A01~A08, A10~A14, A20, A24~A29)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 1 · 중간 1 · 낮음 12

**②' 고침 결과**: 14건 중 13건 고침(12번은 문서로), 1건(13번) 보류 — S8 로 넘김. 로컬 검사(CI 결제 문제로 CI 대신): app gen-l10n 변경 없음·`dart format` 0 변경·`flutter analyze` 문제 없음·`flutter test` 412 통과(15 건너뜀=e2e), server `gofmt`·`go vet`·`go test -race` 통과, e2e(실제 서버 `-config app/test/e2e/server-config.json -web-dir web`, 빈 포트) 15 통과, web `node --test web/test/*.test.mjs` 7 통과. 네이티브(android/·ios/) 변경 없음.

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A19-Q073, A19-Q080, A23-Q078, A19-Q072 | 높음 | app/lib/src/net/envelope_sender.dart:249-266(`_schedule`), 112-135(`_flushOnce`) | **오프라인에서 한 방에 2통 이상 쌓이면 보내기가 0ms 타이머로 끝없이 돈다.** `_schedule` 은 outbox 전체의 가장 이른 `next_try` 로 타이머를 거는데, 같은 방의 앞 항목이 기다리는 중(다시 보내기 간격)이면 뒤 항목은 `next_try ≤ 지금` 이어도 `_flushOnce` 가 건너뛴다 → 타이머 0ms → 아무것도 안 보내고 다시 0ms … 앞 항목의 차례(최대 60초 간격)가 올 때까지 반복하고, 오프라인 동안 계속된다. 직접 확인(T17, 실제 서버): 3초 동안 시계 읽기 13,527번·DB 조회(outbox 두 번)·보내기 2번. Dart 루프가 UI isolate 에서 돌아 배터리·발열·화면 끊김. S5 에도 같은 식이 있었으나 그때 outbox 는 방마다 hello 하나뿐이라 드물었고, S6a 에서 "오프라인에서 글 두 통"이라는 가장 흔한 경우가 됐다. 단위 시험(`outbox_retry_same_bytes` 등)은 한 통만 다뤄 잡지 못함. | 깨어날 시각을 "실제로 보낼 수 있는 항목"으로만 정한다: 방마다 `seq` 가 가장 작은 살아 있는 항목(머리)의 `next_try` 중 가장 이른 것(뒤 항목은 머리가 나가야 보낼 수 있으므로). 또는 `_flushOnce` 가 막힌 방의 뒤 항목을 세지 않도록 `_schedule` 에 막힌 방 정보를 넘긴다. 시험 `sender_no_busy_loop_when_room_head_backing_off`(FakeAsync 또는 세는 Clock: 머리 실패 + 뒤 1통 → 머리 차례 전까지 `_flushOnce` 1회). || 고침 7ef3e8d — `_schedule` 이 방마다 맨 앞 항목의 `next_try` 로만 예약. 시험 `sender_no_busy_loop_when_room_head_backing_off`(실제 시간 0.7초: 고치기 전 876번 → 지금 2번 이하) |
| 2 | A23-Q066, A23-Q068, A19-Q085, A23-Q074, A30-Q118 | 중간 | app/lib/src/net/envelope_sender.dart:203-211(404 → peer_gone), app/lib/src/net/envelope_receiver.dart:477-(`_saveInSession`, peer_gone 끄지 않음), app/lib/src/features/pairing/pairing_service.dart:449-452(`CardKnownFriend`); docs/USER_TODO.md:48 | **`peer_gone` 이 한 번 켜지면 상대가 돌아와도 풀 길이 없다.** 끄는 곳은 "그 상대의 새 hello"뿐인데, 같은 신분의 친구는 서로의 카드를 찍어도 `CardKnownFriend`(hello 없이 방으로)라 hello 가 다시 오지 않는다. PROTOCOL 3.1 은 90일 미사용으로 지워진 기기가 **같은 열쇠·같은 토큰으로 재등록**하고 "친구가 가진 토큰은 그대로 쓸 수 있다"고 정해 두었으므로, 그 사이에 한 번이라도 404 를 받은 쪽은 영영 "더 보낼 수 없음"이 된다. 직접 확인(T8, 실제 서버): B 삭제 → A 404 → B 재등록(같은 토큰) → B 가 보낸 글을 A 가 받음 → A `sendText` = `recipientGone`, 양쪽 다시 찍기 = `CardKnownFriend`. USER_TODO 의 "상대가 다시 연결해 오면 풀림"도 같은 신분에는 사실이 아니다. | 상대의 세션에서 온 봉투를 저장하는 트랜잭션(`_saveInSession`, 차단이 아닐 때)에서도 `peer_gone = 0`(상대가 살아 돌아와 가져오기·재등록을 하고 있다는 증거). 또는 `peer_gone` 을 "보내기 금지"가 아니라 표시로만 두고, 사용자가 보내면 한 번 시도해 404 면 다시 켬. PROTOCOL 11장 보내기 4·USER_TODO 문구를 맞춘다. 시험 `peer_gone_cleared_when_peer_writes_again`(e2e: 삭제 → 재등록(같은 토큰) → B 가 보냄 → A 보내기 `queued`·B 받음). || 고침 7ef3e8d — `_saveInSession` 트랜잭션에서 차단이 아니면 `rooms.clearPeerGone`(+ 화면 알림). PROTOCOL 11·13장·USER_TODO 문구. 시험 `peer_gone_cleared_when_peer_writes_again`(단위: 차단이면 그대로 / e2e: 같은 토큰 재등록) |
| 3 | A23-Q072, A23-Q074, A17-Q061 | 낮음 | app/lib/src/features/room/chat_service.dart:384-393; app/lib/src/data/repos/message_repo.dart:374-389 | `retry` 가 `sending` 을 읽은 뒤 그사이 보내기가 성공해 outbox 행이 지워지면 `hasMsgId` 가 false → `_reencrypt` 로 같은 글을 한 번 더 새로 암호화해 보낸다. `markResending` 은 상태를 보지 않고 `sending` 으로 덮어 `sent` 가 잠깐 `sending` 으로 돌아간다. 받는 쪽은 같은 id 를 무시하므로 화면 중복은 없지만 쓸데없는 봉투·ratchet 단계. | `extra` 안(같은 트랜잭션)에서 상태를 다시 읽어 `failed`(또는 outbox 행이 없는 `sending`)일 때만 진행하고 `sent` 면 던져서 되돌린다. `markResending` 에 `AND status IN ('failed','sending')`. || 고침 7ef3e8d — `_reencrypt` 의 저장 트랜잭션에서 상태·outbox 를 다시 읽어 `sent`·다시 줄 섬이면 되돌리고 `queued`, `markResending` 은 `failed`·`sending` 만. 시험 `retry_race_with_send_success_does_not_reencrypt` |
| 4 | A23-Q074, A23-Q095 | 낮음 | app/lib/src/features/room/chat_service.dart:313(`createdAt: m.created`), docs/stages/S6.md S6a 보내기 "30초" | S6b 의 "`sending` 이 30초 넘으면 실패 한 줄"은 메시지 `created` 기준인데, 오래된 `failed` 를 다시 보내면 `created` 가 그대로라 다시 보내는 즉시 실패 한 줄이 다시 보인다(다시 보내기가 아무 일도 안 한 것처럼 보임). `sending` 다시 보내기도 같음. 엔진이 "마지막으로 보내기 시작한 때"를 주지 않아 S6b 가 고칠 수 없다. | `ChatMessage` 에 `sendingSince`(다시 보낼 때 갱신: 새 열 또는 outbox 행의 `created`/`next_try` 에서 읽음)를 더하고 30초 판단을 그것으로. 명세·S6b 에 반영. || 고침 7ef3e8d — `messages.send_started`(2판 열) + `ChatMessage.sendingSince`, 처음·다시 보내기마다 갱신. S6.md 30초 기준 고침. 시험 `sending_since_resets_on_retry` |
| 5 | A19-Q073, A10-Q041 | 낮음 | app/lib/src/net/envelope_sender.dart:172 | 429 `rate_limited` 의 `Retry-After`(ApiException.retryAfter)를 쓰지 않고 1·2·4…초로 다시 보낸다. 받는 사람 한도(시간 단위)에 걸리면 수십 번 헛요청. | `next = now + max(retryDelay(attempts), e.retryAfter ?? 0)`. || 고침 7ef3e8d — 다음 시도 = max(간격, Retry-After), 최대 1시간. 시험 `sender_honors_retry_after` |
| 6 | A19-Q076, A19-Q119 | 낮음 | app/lib/src/net/envelope_sender.dart:241-247(`_isFinal`); app/lib/src/net/api_client.dart:69-84 | 413 `too_large`·415 등 "다시 해도 같은" 4xx 는 코드 표에 없어 `other` → 마지막 실패로 보지 않고 같은 바이트를 봉투 만료(최대 7일)까지 60초마다 다시 보낸다(메시지는 계속 `sending`). 지금 글은 20KiB 검사로 413 이 나지 않지만 S7(사진 메시지)·서버 한도 변경에 대비가 없다. | 408·429·5xx·네트워크만 다시 보내고 그 밖 4xx 는 `failed`(또는 `too_large` 를 코드 표에 더해 마지막 실패로). 시험 하나. || 고침 7ef3e8d — 다시 하는 것은 네트워크·408·429·5xx·3xx 만, 그 밖 4xx 는 `failed`. 시험 `sender_final_on_other_4xx` |
| 7 | A19-Q073, A09-Q042 | 낮음 | app/lib/src/net/realtime.dart:236(`ready` 에서 `_attempt = 0`) | `ready` 를 받자마자 다시 연결 간격을 1초로 되돌리므로, 업그레이드는 되지만 곧 끊기는 서버(재시작 중, 같은 기기 연결 4000 을 주고받는 두 실행체 등)에서는 1초마다 연결 + 가져오기 + outbox 보내기를 끝없이 한다. 직접 확인(T18): 6초에 연결 6·가져오기 6. | 연결이 일정 시간(예: 30초) 살아 있거나 첫 `new` 를 받은 뒤에 간격을 되돌린다. PROTOCOL 3.4 문구도. || 고침 7ef3e8d — 간격은 연결이 30초(`realtimeStableAfter`) 살아 있을 때 되돌림. PROTOCOL 3.4. 시험 `realtime_backoff_grows_when_dropped_right_after_ready`(64초에 연결 7번 이하), `realtime_backoff` 갱신 |
| 8 | A23-Q060, A15-Q060, A23-Q050 | 낮음 | app/lib/src/net/envelope_sender.dart:213-224(`_onFailed`), 112-135 | 메시지 행이 없는 항목(hello)이 507·400 으로 빠지면 같은 방의 뒤 글은 계속 보내져 `sent` 가 되지만, 받는 쪽은 hello 가 없어 `too_early` 로 10분 뒤 버린다 → 보낸 쪽은 "보냄", 받는 쪽은 아무것도 없음(조용한 손실, 사용자는 다시 보낼 수도 없음). 상대 편지함이 가득 찬 순간에 연결하면 생김(드묾). | 메시지 행 없는 항목(hello·delete 등)의 507 은 버리지 말고 간격을 두고 다시(편지함은 비워지므로), 또는 hello 가 빠지면 그 방 뒤 항목을 `failed` 로. || 고침 7ef3e8d — 메시지 행 없는 항목의 507 은 빼지 않고 간격 두고 다시(뒤 글도 기다림). PROTOCOL 11장 4. 시험 `hello_full_keeps_order_no_silent_loss`, `sender_keeps_hello_when_full` |
| 9 | A17-Q086, A17-Q059, A17-Q063 | 낮음 | app/lib/src/data/db.dart:149-179(`_schemaV2`) | 1판에서 같은 ms 에 저장된 행(한 가져오기에서 받은 여러 통, 같은 ms 의 hello·글)은 `created, id`(무작위 id) 순으로 `seq` 가 매겨져 순서가 무작위로 굳는다. 직접 확인(T13, main 앱이 만든 실제 DB): 받은 글 0·1·2 → 2판 화면 2·0·1, 보내지 못한 글 0·1 → C 가 1·0 으로 받음. 1판도 같은 무작위였으므로 새 손실은 아니고 1판은 배포 전이라 낮음. 또 `COUNT(*)` 상관 하위 질의는 행 수의 제곱(열 때 한 트랜잭션). | 받은 행은 `server_ts`(있음)를 두 번째 기준으로 `seq`·`sort_at` 을 매긴다(예: `sort_at = created`, `seq` 는 `created, server_ts, id`). outbox 는 복구 불가 — 한계로 S6.md 에 적는다. || 고침 7ef3e8d — `messages.seq` 는 `created, server_ts, id` 순, 번호는 임시 표 자동 번호(제곱 없음). 보낸 글·outbox 의 같은 ms 순서는 1판에 정보가 없어 한계로 S6.md·PROTOCOL 13장에 적음. 시험 `db_migrate_received_same_ms_ordered_by_server_ts`(3,004행) |
| 10 | A19-Q071, A19-Q083, A09-Q042 | 낮음 | app/lib/src/net/realtime.dart:84-91(`IoRealtimeConnector.connect`) | `.timeout(15초)` 는 `WebSocket.connect` 를 취소하지 않는다. 15초 뒤에 업그레이드가 끝나면 그 소켓은 듣는 이 없이 열린 채 남는다(서버가 같은 기기의 새 연결로 4000 을 보내 닫을 때까지 연결 한 칸 차지). | 원래 Future 를 잡아 두고 시간 초과 때 `.then((ws) => ws.close(1000))` 를 달아 둔다. || 고침 7ef3e8d — 시간 초과 뒤 원래 연결 Future 에 닫기(1000)를 달아 둠. 시험 `io_connector_closes_late_socket_after_timeout`(실제 소켓) |
| 11 | A23-Q093, A23-Q076 | 낮음 | app/lib/src/features/room/chat_service.dart:494-507 | `deleteForEveryone` 은 `delete` 를 암호화·저장하지 못하면(세션 없음·저장 오류) 로컬만 지우고 `true` 를 돌려준다 — 사용자는 모두에게서 지운 줄 알지만 상대에게는 남는다. | 결과를 셋으로(모두·내 기기만·실패) 돌려주거나 저장 실패면 로컬도 지우지 않고 `false`. || 고침 7ef3e8d — `deleteForEveryone` → `DeleteResult{everyone, thisDeviceOnly, failed}`, 신호 저장 실패면 로컬도 지우지 않음. PROTOCOL 11장·S6.md. 시험 `delete_for_everyone_save_failure_keeps_local` |
| 12 | A23-Q059, A23-Q060, A30-Q118 | 낮음 | docs/PROTOCOL.md 9장 "화면 순서", app/lib/src/net/envelope_receiver.dart(`sortAt`), chat_service.dart `_reencrypt` | 두 기기의 화면 순서가 다를 수 있다: ① 거의 동시에 보낸 글은 각자 자기 글이 먼저(T1), ② 다시 보낸(새 암호화) 글은 보낸 쪽에서는 원래 자리, 받는 쪽에서는 뒤(T4: 보낸 쪽 x,y / 받는 쪽 y,x). 설계(보낸 것 = 보낸 때)에서 나오는 동작이라 고칠 것은 아니나 문서에 없다. | PROTOCOL 9장·USER_TODO 확인 목록에 "두 기기의 순서가 조금 다를 수 있음(동시에 보낸 글·다시 보낸 글)"을 적는다(또는 다시 보낼 때 `sort_at` 을 지금으로). || 고침(문서) 7ef3e8d — PROTOCOL 9장 "화면 순서" 아래와 USER_TODO 1 확인 목록에 적음(설계대로, 코드 변경 없음) |
| 13 | A23-Q050, A18-Q057 | 낮음 | app/lib/src/features/room/chat_service.dart:475-489 | `delete` 의 ttl·outbox 만료 = 지금 방 ttl. 대상이 더 긴 ttl 로 갔다면(S8 에서 방 시간이 줄어든 뒤) 상대가 그보다 오래 꺼져 있으면 `delete` 가 먼저 사라져 대상만 남는다. S6a 에는 방 시간 변경이 없어 지금은 생기지 않음 — S8 이 다룰 것. | `delete` ttl = 허용 값 중 대상 남은 시간 이상인 가장 작은 것(최대 7일). S8 명세에 적어 둔다. || 보류: S6a 에는 방 시간 변경이 없어 생기지 않음 → S8 명세(`docs/stages/S8.md` 세부 할 일)에 고칠 방법·시험 이름을 적어 넘김(7ef3e8d) |
| 14 | A23-Q057, A19-Q076, A15-Q060 | 낮음 | app/lib/src/net/envelope_receiver.dart:275-279 | 받은 글의 만료가 처리 시점에 이미 지났으면(서버 만료 직전에 받았고 offset 오차) `MessageRepo.insert` 가 `already_expired` 를 던지고, 이것이 "일시 실패"(`failed`)로 분류돼 ack 하지 않고 서버 만료까지 매 가져오기마다 다시 풀고, 그 가져오기의 `hadTransientFailure` 를 켜 F2 창 버리기도 막는다(짧은 동안). S5 부터 있던 분류지만 F2 와 맞물림. 코드 읽기로 확인. | `already_expired` 는 다시 해도 같으므로 ack(내용 없이 세션 상태·처리한 ID 만 저장)로. || 고침 7ef3e8d — `saveReceivedEnvelope` 가 `already_expired` 면 메시지만 빼고 세션·처리한 ID 저장(→ ack). 시험 `receive_already_expired_saves_session_without_message` |

## 공격 시험·읽기로 문제 없음을 확인한 것

- **mk 재사용**: outbox 는 저장한 바이트만 다시 보냄(재암호화 없음, T3·T5). `failed` 다시 보내기는 새 ratchet 단계(새 mk)로 새 행, 받는 쪽은 같은 msg id 중복 무시(T4). 같은 바이트의 중복 봉투는 받는 쪽에서 복호화 실패로 버리고 ack(T3).
- **순서**: outbox `seq` 는 같은 INSERT 안의 `MAX(seq)+1`(트랜잭션 안이라 경쟁 없음), 읽기는 `ORDER BY seq`. 같은 방의 앞 항목이 막히면 뒤 항목은 이번 차례에 보내지 않음(그러나 문제 1). 404 처리 중 같은 차례의 남은 항목은 `envelope == null` 로 빠져 보내지 않음. 받는 쪽 정렬 `sort_at, created, seq, id`.
- **지우기 권한**: `delete` 는 그 봉투를 보낸 상대의 방(`ctx.roomId`)에서 `from_me = 0` 인 msg_id 만 지움(T6). 차단 상대는 `saveReceivedEnvelope` 가 `extra` 를 부르지 않음(T7). 남의 것·없는 id 는 흔적 없이 무시. 지운 사진 파일은 커밋 뒤 file_trash.
- **모두에게서 지우기 경쟁**: 대상이 날아가는 중이면 대상 → `delete` 순서로 도착(같은 방 순서, `flush` 묶기의 "한 번 더"). 아직 안 나간 대상은 outbox 에서 빠지고 `delete` 만 감(받는 쪽 무시).
- **만료 경계**: 목록·메시지·링 모두 `expires_at > now`(SQL·Dart). 서버 시각 줄이기는 `isPlausibleServerNow` 범위 안에서만, 줄기만 함, 칸 번호 그대로(PROTOCOL 13장). 응답의 서버 시각은 `observe` 가 offset 을 고친 뒤에 `_onSent` 가 읽음(api_client 590행 await). 보낸 쪽 `at` 은 어디에도 안 씀.
- **F2**: 창 비교는 `serverNowMs − server_ts`, 일시 실패가 있던 가져오기는 창이 지난 것도 남김, 가져오기가 중간에 실패하면 버리기 자체를 안 함. 상한(opk 20·가져오기 50) 그대로.
- **실시간**: 업그레이드 서명(`GET /v1/ws`, 빈 본문), `Origin` 없음, 압축 끔, ping 30초, 프레임 1KiB·텍스트·JSON 모양 검사, 앱은 아무것도 보내지 않음, `ready.now` 안 씀. 앞/뒤 전환 폭주 뒤 연결 1개(T10), 업그레이드 실패 → 가져오기 → offset 고침(T16), IP 한도 429 → 폴링 예비(T15), 서버 정지·재개(T9). 실시간이 열려 있으면 폴링 타이머 없음, 끊기면 바로 한 번 가져오고 10초 폴링.
- **20KiB**: 먼저 `encode()` → 실패면 아무것도 저장 안 함(세션 상태 그대로, 단위 시험 + T12).
- **앱 종료 중**: 암호화·세션 상태·outbox·메시지가 한 트랜잭션, 커밋 뒤 보내기. 종료 뒤 다시 열면 outbox 를 보냄(T11). 서버 저장 뒤 응답 전에 죽으면 같은 바이트 재전송 → 받는 쪽 1통(T3).
- **DB 이전**: 실제 1판 DB(T13)와 단위 시험 모두 2판으로 오름, 2판 DB 를 1판 앱으로 열면 거부(시험 있음), 새 행 ttl 세 값 강제.
- **개인정보**: 새 코드에 로그 출력 없음, `toString` 은 값 없음(ChatChange·ChatSummary·ChatMessage·Realtime*), 서명 헤더·주소를 남기지 않음, 쓰고 난 글·토큰 바이트를 0으로 덮음(최선 노력).
- **문서**: PROTOCOL 3.4·7·8·9·11·13장 고침이 코드와 일치(문제 2·12 의 문구 제외). 새 패키지 없음(`dart:io` WebSocket).

## 검정에 쓴 것 (커밋 안 함)
- `/tmp/s6v/app/test/attack/s6a_attack_e2e_test.dart`(T1~T12), `s6a_limits_e2e_test.dart`(T14~T16, 8081 서버), `spin_test.dart`(T17), `realtime_storm_test.dart`(T10·T18), `mig_phase2_test.dart` + `/tmp/s6main/app/test/attack/mig_phase1_test.dart`(T13: main 앱으로 실제 1판 DB 를 만들고 2판으로 열기).
