# S9b 최종 검정 (④) — PR #16 캡처 알림 한 줄

판정: **통과** (2026-12-22)

## 이번에 한 일
- 최신 main(S11a, aa95079)을 PR 브랜치에 합침(합침 커밋 071be5e). 부딪힌 곳은 둘 다 살림:
  - 방에 보이는 종류 = 글·사진·캡처 줄(S9b)·이름 바뀜 줄(S11a). 이어진 캡처 줄 묶기는 이름 바뀜 줄도 "다른 보이는 메시지"로 보고 끊는다.
  - 앱 바깥 감싸기: 보이는 방 따라가기(VisibleRoomScope) 안에 설정 기능(SettingsScope).
  - 화면 글자(arb) 두 쪽 다, gen-l10n 다시 만듦(변경 없음 확인). PROTOCOL 8장: `screenshot`·`profile` 줄과 두 설명을 모두 둠. USER_TODO: S9b 항목 + S11a 항목.
- S11a 최종 검정이 "다음 판"으로 바꿔 둔 처리방침(영어·한국어) iPhone 캡처 알림 문장을 실제 동작대로 고침: 대화방이나 그 방의 사진을 캡처하면 상대 방에 작은 한 줄이 보이고, 그 줄도 대화 시간이 지나면 사라지며 화면 내용은 담기지 않음. USER_TODO 의 "S9b 머지 뒤 원래 문장으로" 메모를 정리.

## 확인 (roles.md ④)
- (a) S9.md S9b 완료 기준: 시험·검사 통과, `docs/device_checklist.md` S9b 항목 있음. 충족.
- (b) 넓은 검정 문제(높음 0·중간 0·낮음 6): 1~5번 고침을 코드와 시험으로 확인 — `collapsedScreenshotIds`(머리 링도 가린 줄 뺌), `Elapsed`/`StopwatchElapsed` 로 10초 묶기, `whileVisibleRoomSuspended`(try/finally — 오류·취소에도 되돌림), 길 추적 시험, `didUpdateWidget` 에서 새 감시. 6번(글 색 대비)은 사용자 결정으로 보류(USER_TODO "(물음)").
- 적대적 검토(전체 PR 차이):
  - 내용 새지 않음: `screenshot` payload 는 id·at·ttl·ep 뿐. 받는 쪽 행은 body·photo_key 없는 표시 줄. 로그 없음.
  - 흔적 없음: 받는 쪽 만료 = 글과 같은 규칙, sweep 이 지움. 보낸 쪽은 메시지 행 없음(outbox 항목은 11장 규칙대로 만료). 메모리의 방 ID·마지막 때만 앱이 꺼지면 사라짐.
  - 차단·peer_gone: 보내기 전 + 저장 트랜잭션 안에서 다시 확인(`send_screenshot_refused_peer_gone_or_blocked`), 차단한 상대 것은 받지 않음(`receive_screenshot_from_blocked_dropped`). S11a 모두 지우기: 설정 화면에서 하므로 그때 보이는 방이 없고, 늦게 끝난 보내기는 오류를 삼킨다(reporter 의 catch) — 문제 없음. S11a 상대 메뉴 시트(PopupRoute)가 떠 있으면 아래 방이 보이는 방(시간 시트와 같음), 안전 번호·차단 목록·설정(PageRoute)에서는 보내지 않음.
  - 앞에 있을 때만(resumed), 준비 전(chat 없음)이면 보내지 않음.
  - v2 디자인: 가운데 작은 회색 카메라 + 한 줄, 장식 없음. (제안) 표시: 문구("님이"), 보낸 쪽 줄 없음, 묶기·도배 막기 모두 arb·PROTOCOL·USER_TODO 에 있음.
  - PROTOCOL 8장 "캡처 알림"이 코드와 맞음(보내는 조건·ttl/ep·받는 쪽 만료·같은 id 한 번·화면 묶기·한계).
- (c) 로컬 검사(합친 뒤, 직접): gen-l10n 변경 없음, dart format 변경 없음, flutter analyze 문제 없음, flutter test **721 통과**·27 건너뜀(e2e), 서버 gofmt 없음·go vet 통과·go test -race 전부 통과, e2e(실제 Go 서버 `-config app/test/e2e/server-config.json -web-dir web`, 빈 포트) **27 통과**(screenshot e2e 포함, 서버 로그엔 시작·종료 줄만), web `node --test web/test/*.test.mjs` **9 통과**.
- (d) CI: GitHub Actions 결제 문제로 작업이 시작되지 않으면 roles.md 규칙에 따라 위 로컬 검사로 대신한다(결제 실패만으로 불통과시키지 않음). 코드 때문에 실패한 CI 작업 없음.
- (e) 비밀·개인정보·디버그 출력 없음. 네이티브 파일(android/·ios/) 변경 없음 → 빌드 미확인 항목 추가 없음.
- (f) 사용자 확정 사항 어김 없음.

## 새로 찾은 문제
높음·중간 없음. 낮음 메모: 대화 목록 첫 만료 표시는 가린 캡처 줄도 센다(이미 PROTOCOL 에 한계로 적힘).

## 사용자 할 일
- USER_TODO "(물음) 캡처 알림 글 색" 결정.
- 기기 확인(device_checklist S9b): iPhone 에서 방·사진 보기 캡처 → 상대 방 한 줄, 목록·사진 고르기 창에서 캡처 → 없음.
- 처리방침의 바뀐 캡처 알림 문장 확인(초안 문구 최종 확인과 함께).
