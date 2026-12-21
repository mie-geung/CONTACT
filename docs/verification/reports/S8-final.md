# S8 최종 검정 (PR #13, 브랜치 `s8-timer-change`)

**판정: 통과** (최종 검정에서 찾은 중간 문제 1개를 이 검정에서 고친 뒤 다시 검사함)

- 검정 전에 최신 `origin/main`(d83934a, S7 계획 확인 문서)을 브랜치에 합침(충돌 없음).
- 앞 작업자 설명을 믿지 않고 PR 전체 차이(`git diff origin/main...HEAD`, 27개 파일)를 다시 읽고, 의심 가는 것은 실제 DB 두 벌 + 가짜 서버 + 가짜 시계 시험으로 재현했다.

## 확인 항목

| 항목 | 결과 |
|---|---|
| (a) S8.md 완료 기준 | 명세 시험 이름 34개 모두 있음·통과. 동시 요청 두 기기 같은 결과(단위·e2e). DB 판 그대로(2, `pending_from_me = 2` 에 CHECK 없음) |
| (b) 넓은 검정 중간 3개 | 코드로 확인. 1번: `RoomRepo.extendMyPending` + `EnvelopeSender._onSent`(메시지 행 없는 요청 봉투만, 늘리기만, `now + ttl` 상한) — 받는 쪽 요청 줄과 같은 규칙. 2번: `deleteTtlFor(m.ttl)`(모르면 7일) — 지우기는 대상보다 늦게 올라가므로 서버에서 늘 대상 뒤에 사라짐. 3번: `debugBeforeTimerSave` 걸쇠로 `timer_raced` 경로를 실제로 타는 시험 4개. 낮음 6~13 도 코드로 확인 |
| (b') 보류 2개(4·5번) | **받아들일 만함**. 둘 다 드문 일이 겹쳐야 하고(취소 직후 새 요청 + 그 전에 이미 보낸 수락 / 동시 요청 + ms 사이 강제 종료), 결과는 방 머리 시간이 두 기기에서 다른 것뿐이며 각 메시지는 제 `ttl` 로 사라져 "흔적 없음" 약속은 지켜진다. 다음 수락으로 다시 맞는다. 막으려면 DB 판 올림(옛 `req` 열)이나 기록·다시 보내기 장치가 더 필요해 이 단계 범위에 비해 크다. PROTOCOL 10장 한계·USER_TODO 에 적혀 있음 |
| (c) 로컬 검사 | 아래 표 — 모두 통과 |
| (d) CI | GitHub Actions 결제 문제로 작업이 시작되지 않음(코드 문제 아님, roles.md 규칙). 코드 때문에 실패한 CI 작업 없음 → 결제 실패만으로 불통과시키지 않음 |
| (e) 비밀·개인정보·디버그 코드 | 없음(`print`·로그 없음, 시험용 걸쇠는 `@visibleForTesting` 이고 평소 null). 네이티브(android/·ios/) 변경 없음 → "Android/iOS 빌드 미확인" 항목 필요 없음 |
| (f) 사용자 확정 사항 | 줄이든 늘리든 상대 수락이 있어야 바뀜(`receiveAccept` 는 `req`·`to` 모두 내 요청과 같을 때만), 수락 뒤 보내는 글부터 새 시간(outbox 에서 기다리던 글은 옛 시간 — 시험), 요청·수락은 입력 줄 위 작은 한 줄 알약(큰 창 없음; 시트는 디자인 화면 8) — 지킴 |

## 공격 관점 점검 (요약)

- 강제·위조·재전송: `timer_*` 는 세션(ratchet)으로만 열리고 처리한 봉투 ID 로 두 번 처리하지 않음. 상대가 자기 요청을 스스로 수락할 수 없음(`fromMe` 확인). 다른 `to` 로 수락해도 무시. 아주 큰 `ep` 는 한 번에 +1 로 묶임. 차단한 상대 신호는 적용 안 됨. `peer_gone` 방은 시트·알약이 안 보이고 보내지 않음.
- 흔적: 숨은 내 요청은 원래 만료(올라간 때로 늘어난 것 포함, 상한 `지금 + ttl`)에 sweep 이 비움, 다음 타이머에 `pending_expires_at` 포함. 요청 줄은 화면 다시 계산 타이머로 그 순간 사라짐.
- 시계 어긋남: 받은 요청 줄 만료 = min(`server_ts − offset + ttl`, 처리한 때 + ttl), 요청한 쪽도 올라간 때 기준으로 맞춤. 트랜잭션 안 다시 판단은 새 시각.
- 지우기 신호 ttl: 대상 ttl — 늦게 올라간 대상·시간을 줄인 뒤에도 덮음(시험).
- PROTOCOL 8·10·11장과 코드가 맞음. (제안) 표시와 USER_TODO 확인 목록 있음.

## 이 검정에서 찾아 고친 것

| 번호 | 심각도 | 파일 | 무엇이 문제였는지 | 고침 |
|---|---|---|---|---|
| F1 | **중간** | `app/lib/src/features/timer/timer_state.dart` `acceptChange` | 수락 봉투 ttl = **새** 시간. 시간을 **줄이는** 요청(예: 24시간 → 1시간)을 상대가 곧 수락했는데 요청한 쪽이 새 시간(1시간)보다 오래 앱을 열지 않으면(흔함), 수락 봉투가 서버에서 먼저 사라져 요청한 쪽은 계속 24시간 방에 "1시간으로 바꾸자고 요청했어요 [취소]" 줄을 22시간 더 보이고, 그동안 그쪽이 보내는 글은 **합의(1시간)보다 오래(24시간) 상대 기기·서버에 남는다**. 재현: 24시간 방, A 요청 → B 1분 뒤 수락 → A 2시간 뒤 받기 → A ttl 86400, B ttl 3600. PROTOCOL 10장 한계("요청 만료보다 오래 꺼져 있을 때")에 들지 않는 경우 | 수락 봉투 ttl = max(옛 시간, 새 시간). 요청은 늦어도 "요청이 올라간 때 + 옛 시간"에 사라지고 수락은 그보다 늦게 올라가므로 요청이 살아 있는 동안 늘 닿는다(수락 봉투에는 글이 없음). 늘릴 때는 전과 같이 새 시간. 시험 `shrink_accept_reaches_requester_away_longer_than_new_ttl`(고치기 전 코드로 실패 확인), `grow_accept_envelope_uses_new_ttl`, 기존 시험 기대값 3곳 맞춤(`accept_applies_on_send`, `messages_after_accept_use_new_ttl`, `messages_in_flight_keep_old_ttl` — 수락 뒤 글은 새 시간인지 더 확인). PROTOCOL 10장·S8.md·USER_TODO (제안) |

새로 찾은 높음 0, 중간 1(고침), 낮음 0.

## 로컬 검사 (CI 결제 문제 동안 roles.md 규칙, F1 고친 뒤 다시 돌림)

| 검사 | 결과 |
|---|---|
| `flutter gen-l10n` 뒤 `lib/src/l10n` 변경 | 없음 |
| `dart format --output=none --set-exit-if-changed lib test integration_test` | 변경 없음 |
| `flutter analyze` | No issues found |
| `flutter test` | **588 통과**, 21 건너뜀(e2e) |
| server `gofmt -l .` / `go vet ./...` / `go test -race ./...` | 없음 / 통과 / 모두 통과 |
| e2e: 실제 Go 서버(`-config app/test/e2e/server-config.json -web-dir web`, 빈 포트 18131) + `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` | **21 통과**(`timer_e2e_test.dart` 포함) |
| web `node --test web/test/*.test.mjs` | 7 통과 |

## 사용자 확인 (USER_TODO 에 있음)

S8 (제안) 목록(시트 여는 위치, 요청 중 버튼 꺼짐 문구, "님이", 처음에 아무것도 안 고름, 알약 자리, 기본 시간 화면, 진 쪽 취소, 취소-수락 엇갈림, 지우기 신호 ttl, 한계)에 이번 F1 "줄일 때 수락 신호는 옛 시간 동안 서버에 남음" 한 줄을 더함.

## S7(PR #14)과 겹침

넓은 검정 보고 마지막 절 그대로 — 나중에 머지하는 S7 이 `chat_service.dart`·`envelope_receiver.dart`·`room_screen.dart`·arb·만들어진 l10n·`chat_fakes.dart`·PROTOCOL 11장과 충돌을 풀고, 사진 지우기도 `deleteTtlFor(대상 ttl)` 을 쓰는지 확인해야 한다.
