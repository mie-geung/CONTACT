# S6b 넓은 검정 보고 (PR #11, 브랜치 `s6b-chat-ui`)

- 대상: `git diff origin/main...origin/s6b-chat-ui` (커밋 a54e25c, 27개 파일), 명세 `docs/stages/S6.md` S6b, 기준 `docs/verification/PERSPECTIVES.md`, 디자인 `contact-v2-english.png` 둘째·셋째, `contact-v2-2-대화-사진.png` 첫째, `contact-v2-1-시작-연결.png` 셋째(한국어 대화 목록).
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다. 검정용 코드·그림은 모두 /tmp 복사본(`/tmp/s6bv`, 그림 `/tmp/s6bv-px`)에서 만들고 돌렸으며 커밋하지 않았다.
- **CI 결제 문제**: 이 커밋의 GitHub Actions 는 `changes` 작업부터 "recent account payments have failed…"로 시작하지 못했다(코드 문제 아님, 다시 돌리지 않음). 대신 CI 와 같은 검사를 로컬에서 모두 돌렸다(복사본):
  - app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경(145 파일), `flutter analyze` 문제 없음, `flutter test` **462 통과**·15 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 명령(`-config app/test/e2e/server-config.json -web-dir web`, 빈 포트)으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **15개 통과**. (처음 18080 에서 돌렸을 때 `web_dir_serves_invite_page` 1개가 404 였는데, 그 포트를 이미 다른 작업자의 서버가 쓰고 있어 내 서버가 뜨지 못한 탓이었다 — 빈 포트에서 다시 돌려 모두 통과.)
  - web: `node --test web/test/*.test.mjs` 7개 통과.
  - 네이티브(android/·ios/) 변경 없음 → Android/iOS 빌드 미확인 항목 없음.
- 명세의 시험 이름(S6b 31개)이 모두 있는지 이름으로 대조했다 — 빠진 것 없음(`chats_time_label_today_yesterday_weekday_date_en_ko` 는 `time_label_test.dart` 의 group 이름).

## 디자인 대비 (픽셀)

Inter 글꼴(+ 한글은 시험 환경에 있는 WenQuanYi 를 대체 글꼴로)을 넣고 390×844(3배)로 화면 3·5 를 영·한으로 그려 디자인과 나란히 놓고 쟀다. 디자인 한 화면은 276.5px → 390pt 로 환산(±1pt).

| 항목 | 디자인 | 앱 | 판단 |
|---|---|---|---|
| 목록 줄 간격 | 약 75pt | 76 | 맞음 |
| 목록 링 지름 | 약 16pt | 16 | 맞음 |
| 시각·미리보기·사라진 대화 색 | gray2·gray1·gray2 | 같음 | 맞음 |
| 목록 링 설명 줄 | 가운데 두 줄(영) / **한 줄 "오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요."(한)** | 한: "작은 원은 다음 메시지가 사라질 때까지 남은 시간이에요." | **다름(문제 6)** |
| 제목 → 첫 줄 이름 | 약 58pt | 약 50pt | 8pt 차이(문제 7) |
| 마지막 줄 → 링 설명 | 약 63pt | 약 74pt | 10pt 차이(문제 7) |
| 말풍선 높이(한 줄) | 약 42pt | 39 | 3pt 차이(문제 7) |
| 말풍선 안쪽 좌우 여백 | 약 15pt | 12 | 3pt 차이(문제 7) |
| 말풍선 화면 가장자리 여백 | 약 20pt(좌·우 모두) | 16 | 4pt 차이(문제 7) |
| 같은 쪽 말풍선 사이 | 약 8.5pt | 8 | 맞음 |
| 보내기 원 | 약 37pt, 검은 원·흰 화살표 | 36 | 맞음 |
| 입력 칸 높이·색 | 약 39pt, #F4F4F4 | 40, #F4F4F4 | 맞음 |
| 흐린 말풍선 색 | 보낸 것 바탕 #B5B5B5(불투명도 ≈0.35)·흰 글자, 받은 것 바탕 #FBFBFB·글자 #B5B5B5(≈0.35) | 말풍선 전체 불투명도, 최저 0.4(#ABABAB) | 모양 같음, 최저값 조금 다름(문제 7) |
| 머리 링 | 약 20pt | 16 | 다름 — 이미 USER_TODO 에 적힘 |
| 머리 아래 1px 선, 이름·"Disappears after 24 hours" | 있음 | 있음 | 맞음 |
| 시각 구분 줄 "Yesterday 4:10 PM"/"어제 오후 4:10", "3:12 PM"/"오후 3:12" | 있음 | 같음(영어는 U+202F) | 맞음 |

## 직접 공격 시험

가짜 대화 엔진(`FakeChatService`)·가짜 시계로 위젯 시험, 실제 DB 엔진(`StorageChatService`)으로 성능을 쟀다.

| # | 공격 | 결과 |
|---|---|---|
| T1 | 기기 시계만 40초 앞으로(타이머는 아직 안 깸) → 입력으로 화면 다시 그림 | **만료된 말풍선 "secret" 이 그대로 그려짐**, 다음 타이머(최대 60초)에야 사라짐(문제 3) |
| T2 | 대화 목록에서 `chats()` 가 한 번 실패(DB 오류) | **그 뒤 10분 동안 다시 읽기 0번**(타이머가 다시 걸리지 않음), 미리보기 글 그대로(문제 1) |
| T3 | 4,000 한도에서 가운데에 한 글자 입력·붙여넣기 | 끝 글자가 조용히 잘림: 한도 5 에서 "abcde" 가운데 X → "aXbcd"(Flutter 기본 거르개는 입력을 거부해 "abcde")(문제 4) |
| T4 | 보내기가 끝나기 전에 입력 칸에 글을 더 씀 → 두 번째 누름 | 보내기는 한 번(좋음). 그러나 `queued` 가 오면 더 쓴 글까지 지워짐(문제 5) |
| T5 | 실패 한 줄 누르는 영역 | 높이 **24pt**(44·48 미만)(문제 2) |
| T6 | 메시지 1,000개 방 | 처음 그리기 55ms·말풍선 13개만 만듦(지연 생성), 위로 끌기 40번 예외 없음, 다시 읽기 21ms(가짜). 실제 DB 엔진 `messages()` 1,000개 **88ms**(데스크톱), `chat()` 4ms, `chats()` 3ms(문제 9) |
| T7 | 위로 올려 보는 중 새 메시지 도착 / 맨 아래에서 도착 | 끌어내리지 않음(offset 600 유지)·**보이던 글이 47px 위로 밀림**(문제 8) / 맨 아래면 새 글 보임 |
| T8 | 입력 중(포커스) 방이 `peerGone` 으로 바뀜 | "더 보낼 수 없어요" 한 줄, 입력 칸 사라짐, 키보드 닫힘, 예외 없음 |
| T9 | 길게 누르기: 받은 것 / 내 `sending` 글 / 지우기 `failed` / 뒤로 가기 | 메뉴 없음 / 메뉴(높이 48) / 말풍선 그대로 / 메뉴만 닫히고 방은 남음 |
| T10 | 글자 2.0배·320×568·한국어·긴 이름·실패 한 줄·300자 말풍선·메뉴·`peerGone` 줄 | 넘침 오류 없음, 메뉴는 화면 안(2~304) |
| T11 | 목록 한 줄 화면 읽기(남은 59초, 23시간) | 하나의 버튼: "Mia / 미리보기 / 3:12 PM / Time left until the next message disappears", 값 "Less than a minute"·"23 hours" |
| T12 | 만료 순간(타이머) | 다른 사건 없이 그 ms 에 말풍선이 빠지고 다시 읽기 없음(개발 시험과 같은 결과), 열린 메뉴도 닫힘 |
| T13 | 앱 뒤 → 앞 | `resumed` 에서 바로 다시 계산·다시 읽기(개발 시험 + 코드 확인) |

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 6개 × 120 = **720개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A17 앱 기기 DB·필드 암호화 | `chat(roomId)`·`_summary` 로 뺀 읽기, `_wipeMessage` | 10 | 110 |
| A18 앱 사라지기 엔진·Clock | 화면 다시 계산 타이머(`DeadlineTimer` 재사용), 엔진과 같은 시계, 만료 순간·시계 바뀜 | 30 | 90 |
| A22 앱 대화 목록 | `chats_screen`·`chat_row`, 시각 글자, 링, 다시 읽기 | 70 | 50 |
| A23 앱 대화방·보내기·받기·지우기 | `room_screen`·`room_controller`·`composer`·`delete_menu`·말풍선 | 80 | 40 |
| A29 앱 언어·디자인 값 | arb 19개 키, 토큰 3개, 디자인 대비 | 45 | 75 |
| A30 CI·빌드·의존성·문서 | 시험 이름, USER_TODO·S6.md, 새 패키지 없음 | 30 | 90 |
| **합계** | | **265** | **455** |

해당 없음의 대부분은 화면에 없는 것(서버·암호·네트워크 Q001~Q048 대부분, 플랫폼 Q105~Q112, 사진·알림)이다. 다른 부분(A01~A16, A19~A21, A24~A28)은 이번 변경이 영향을 주지 않아 보지 않았다(엔진 API 는 `chat()`·`clock` 만 더함).

## 문제 목록

심각도: 높음 0 · 중간 2 · 낮음 9

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A22-Q050, A22-Q076, A22-Q085, A18-Q071 | 중간 | app/lib/src/features/chats/chats_screen.dart:70-97(`_read`·`_arm`) | **목록 읽기가 한 번 실패하면 다시 그리기 타이머가 다시 걸리지 않는다.** `_arm` 은 `chats()` 가 성공했을 때만 부르고, 타이머 콜백이 바로 그 읽기라서, 실패(DB 잠김·일시 오류)를 `SerialReload` 가 삼키면 그 뒤 타이머가 없다. 그러면 만료된 메시지의 **미리보기 글**이 다른 사건(받기·앞으로 옴)이 올 때까지 목록에 남는다 — "정한 시간이 지나면 화면 어디에도 흔적이 없어야" 약속을 오류 경로에서 어긴다. 직접 확인(T2): 실패 뒤 10분 동안 다시 읽기 0번, 미리보기 그대로. 방 화면은 타이머가 `recompute`(메모리에서 거름)라 같은 문제가 없다. | 읽기 성공·실패와 상관없이 타이머를 다시 건다(`_read` 의 `finally`, 실패면 지금 + 짧은 간격 또는 `redrawEveryMs`). 실패했을 때 `earliestExpiresAt <= 지금` 인 줄은 미리보기를 비우거나(가장 이른 만료가 지났으면 미리보기 메시지가 지났을 수 있으므로) 줄 전체를 "사라진 대화" 모양으로. 시험 `chats_read_failure_keeps_timer`(가짜 `chats()` 가 던짐 → 1분 뒤 다시 읽음). || 고침 ac85341: `_read` 가 실패해도 `_arm(now, failed: true)` 로 1분 뒤 다시 읽기, 실패 때 "지금"을 새로 잡아 가장 이른 만료가 지난 줄은 `ChatRow` 가 미리보기·시각·링을 비움. 요약에 이미 지난 만료가 있으면 1초 뒤 다시 읽음(헛돌기 없음). 시험 `chats_read_failure_keeps_timer`·`chats_stale_summary_retries_soon_without_busy_loop`. |
| 2 | A23-Q103, A29-Q103, A23-Q101 | 중간 | app/lib/src/features/room/room_screen.dart:317-329(실패 한 줄) | "보내지 못했어요. 눌러서 다시" 한 줄의 누르는 영역이 글자 높이 + 위아래 4 = **약 24pt** 다(T5). 다시 보내기의 유일한 길인데 접근성 최소(44pt, 이 저장소 기준 48)의 절반이다. 보내기 원·지우기 메뉴는 48 을 지킴. | 보이는 모양은 그대로 두고 누르는 영역만 `ConstrainedBox(minHeight: AppShape.minTap)` + 오른쪽 맞춤(또는 `Padding` 을 늘리고 위 간격은 음수 없이 조정)으로 48 이상. 시험 `fail_line_tap_target_48`. || 고침 ac85341: 글자는 위 4 그대로, `ConstrainedBox(minHeight·minWidth: 48)` 로 누르는 영역만 늘림. 시험 `fail_line_tap_target_48`(늘린 자리 눌러도 다시 보냄). |
| 3 | A23-Q050, A18-Q057, A18-Q058 | 낮음 | app/lib/src/features/room/room_screen.dart:241·267, room_controller.dart:125-128·201-213 | 명세 "그리기 직전에도 `expiresAt <= now` 는 거른다"와 달리, 화면은 마지막 `recompute` 때 거른 목록과 그때의 `nowMs` 로 그린다. 기기 시계가 앞으로 바뀌거나(사용자·NTP) 타이머가 늦으면, 다음 타이머(최대 60초)까지 만료된 말풍선이 남고 그 사이 다른 이유로 다시 그려도(입력·스크롤·키보드) 그대로 그린다. 직접 확인(T1). 시계가 바뀌는 드문 경우라 낮음. | `build` 시작에서 `c.clock.now()` 가 가장 이른 `expiresAt` 이상이면 `recompute()` 를 부르거나(알림 없이 거르는 함수), `messages` getter 가 지금 시각으로 한 번 더 거른다. 시험: 시계만 넘기고 입력으로 다시 그림 → 말풍선 없음. || 고침 ac85341: `RoomController.messages` 가 지금 시계로 한 번 더 거르고, 화면 `build`·스크롤로 새로 그려지는 줄(`itemBuilder`)에서 만료를 보면 그린 뒤 `recompute`(참조 버림·링·타이머). 시험 `room_render_filters_expired_after_clock_jump`·`room_scroll_in_skips_expired`. |
| 4 | A23-Q019, A23-Q074 | 낮음 | app/lib/src/features/room/composer.dart:109-131(`CodePointLimitFormatter`) | 넘는 부분을 늘 **끝에서** 자른다. 그래서 한도에 찬 글의 가운데에 입력·붙여넣기를 하면 넣은 글은 들어가고 사용자가 이미 쓴 글의 끝이 조용히 사라진다(T3). Flutter 의 `LengthLimitingTextInputFormatter` 는 이미 한도면 입력을 거부한다. | 조합 중이 아니고 `oldValue` 가 한도 이하면: `oldValue` 가 이미 한도이고 선택이 접혀 있으면 `oldValue` 를 돌려주고, 아니면 새로 들어간 부분(앞뒤 같은 부분을 뺀 가운데)만 남는 만큼 자른다. 시험 `input_limit_middle_insert_keeps_tail`. || 고침 ac85341: 바뀌지 않은 앞·뒤를 뺀 새로 넣은 부분만 남는 만큼 자름, 이미 한도면 입력을 받지 않음(앞 값이 한도를 넘은 조합 끝은 예전처럼 끝에서). 시험 `input_limit_middle_insert_keeps_tail`. |
| 5 | A23-Q064, A23-Q074 | 낮음 | app/lib/src/features/room/room_screen.dart:127-135(`_send`) | 보내기를 기다리는 동안(엔진이 느릴 때) 더 쓴 글이 `queued` 결과에 `_text.clear()` 로 함께 지워진다(T4). | 보낸 글(`text`)과 지금 입력이 같을 때만 비우고, 다르면 보낸 앞부분만 빼거나 그대로 둔다. 시험 하나. || 고침 ac85341: `_clearSent` — 그대로면 비우고, 이어 썼으면 이어 쓴 부분만 남기고, 다르게 고쳤으면 그대로. 시험 `send_keeps_text_typed_while_waiting`. |
| 6 | A29-Q087, A29-Q098, A30-Q118 | 낮음 | app/lib/src/l10n/app_ko.arb:52(`chatsRingHint`), docs/USER_TODO.md:38, docs/stages/S6.md:218·237 | 한국어 디자인(`contact-v2-1-시작-연결.png` 셋째, 대화 목록)에 링 설명이 **있다**: "오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요." 앱은 다른 (제안) 문장을 쓰고, USER_TODO 와 S6.md 는 "디자인은 영어만"이라 적어 사용자 확인 목록이 사실과 다르다(S6b 계획이 `contact-v2-2` 만 봄). | `chatsRingHint`(ko)를 디자인 문장으로. `ringLabel`(ko)도 맞춰 "가장 먼저 사라질 메시지까지 남은 시간"을 검토. USER_TODO·S6.md 문구 고침. || 고침 ac85341: `chatsRingHint`(ko) = 디자인 문구 "오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요.", 영어는 디자인 문구 그대로. `ringLabel`(ko) "가장 먼저 사라질 메시지까지 남은 시간". USER_TODO·S6.md 고침. 시험 `chats_ring_hint_line`·`l10n_new_keys_en_ko` 갱신. |
| 7 | A22-Q087, A23-Q087, A29-Q087 | 낮음 | app/lib/src/features/room/room_screen.dart:274-279(가장자리 `s16`), app/lib/src/ui/tokens.dart(`bubblePadding`), room_controller.dart:32(`fadeMinOpacity`), chats_screen.dart(목록 위·설명 줄 여백) | 위 "디자인 대비" 표의 차이: 말풍선 가장자리 여백 약 20 대 16, 말풍선 안쪽 좌우 약 15 대 12·높이 약 42 대 39, 흐림 최저 약 0.35 대 0.4, 제목→첫 줄 약 58 대 50, 마지막 줄→설명 약 63 대 74. 모두 명세·S0 토큰을 따른 값이라 코드 잘못은 아니고, 디자인과 몇 pt 다르다. | 토큰을 디자인 값(가장자리 `s20`, 말풍선 여백 16·10 등)으로 맞추거나, USER_TODO 1 의 S6b 확인 목록에 "잰 값과 다른 점"으로 적어 사용자 확인을 받는다. || 고침 ac85341(사용자가 v2 디자인을 기준으로 정함 → 디자인 값으로): 말풍선 가장자리 `s20`, `bubblePadding` 좌우 15·위아래 10.5(한 줄 약 42), `fadeMinOpacity` 0.35, 목록 제목 아래 `s8`(약 58), 설명 위 `s20`(약 63)·좌우 `s20`(한국어 한 줄·영어 두 줄), 방 머리 링 `headerRingSize` 20. S0·S6·USER_TODO 고침. 시험 `chats_design_spacing`·`room_header_ring_design_size`·`room_bubbles_sent_received_style`·`room_fade_last_10_percent`·`tokens_test` 갱신. |
| 8 | A23-Q078, A23-Q059 | 낮음 | app/lib/src/features/room/room_screen.dart:269-280(`ListView(reverse: true)`) | 위로 올려 보는 중에 새 글이 오면(또는 맨 아래 글이 만료로 빠지면) 끌어내리지는 않지만 보이던 글이 그 말풍선 높이만큼 위(아래)로 밀린다(T7: 47px). 읽던 자리가 흔들림. 명세는 "끌어내리지 않는다"만 요구. | 맨 아래가 아닐 때 다시 읽기 전후 내용 높이 차이만큼 `offset` 을 보정하거나(`ScrollController.jumpTo(offset + Δ)`), 지금 동작을 USER_TODO 에 적고 둔다. || 고침 ac85341: 맨 아래가 아니면 바뀌기 전 보이는 영역 가운데에 가장 가까운 말풍선의 화면 위치를 적고, 그린 뒤 움직인 만큼 `jumpTo` 로 되돌림(맨 아래면 그대로 새 글이 보임). 시험 `scroll_up_keeps_position_on_new_message`(새 글 도착·아래 글 빠짐·맨 아래). |
| 9 | A23-Q063, A23-Q081, A23-Q080 | 낮음 | app/lib/src/features/room/room_controller.dart:186-194(`_load`) | `changes` 마다 방 전체를 다시 읽어 모든 글을 복호화한다. 실제 DB 엔진에서 1,000개 `messages()` 88ms(데스크톱 VM — 휴대폰은 몇 배), 글 하나 보낼 때 `sending`·`sent` 로 두 번 이상. 묶기(`SerialReload`)가 있어 폭주는 없고 화면 그리기는 지연 생성이라 문제 없음(T6). 지금 규모에서는 괜찮다. | 당장은 둠(보류 가능). 나중에 바뀐 메시지만 읽는 API 또는 최근 N개만 읽기. || 보류: 묶기(`SerialReload`)로 폭주가 없고 화면은 지연 생성이라 지금 규모(1,000개 88ms, 데스크톱)에서 사용자 체감 문제가 없다. 바뀐 메시지만 읽는 API 는 엔진(S6a) 계약을 바꾸는 큰 변경이라 화면 단계에서 하지 않고, 사진(S7)·성능 문제가 실제로 보이면 다시 본다. |
| 10 | A23-Q062, A29-Q087 | 낮음 | app/lib/src/features/room/room_screen.dart:172-174, room_controller.dart:140(`roomTtl` 기본 24시간) | 처음 읽기가 끝나기 전 첫 그림에서 머리 아래 글이 방 시간과 상관없이 "Disappears after 24 hours" 이다(1시간·7일 방에서 잠깐 틀린 글). 이름은 빈 칸. | `loaded` 전에는 시간 글을 비워 둔다(높이는 유지). || 고침 ac85341: 방을 읽기 전(`room == null`)에는 방 시간 글을 빈 글로(한 줄 높이 유지). 시험 `room_header_ttl_blank_before_load`. |
| 11 | A23-Q103, A29-Q103, A22-Q103 | 낮음 | app/lib/src/features/room/room_controller.dart:29-46(흐림), tokens.dart `caption`(#ADADAD) | 대비: 흐림 최저(0.4)에서 글자 대비 약 2.2:1, 시각 구분 줄·머리 "Disappears…"·링 설명·입력 힌트·"Chat cleared" 는 gray2(2.3:1). 디자인이 정한 모양이라 고칠 것은 아니나 USER_TODO 의 흐림 항목에 대비가 낮아진다는 점이 없다. 큰 글자·화면 읽기로는 문제 없음(T10·T11). | 보류 가능(디자인 의도). USER_TODO 흐림 항목에 "마지막에는 글자 대비가 약 2:1 로 낮아짐"을 덧붙인다. || 보류(디자인 의도): 흐림·`caption` 색은 디자인 그대로 둠. USER_TODO 흐림 항목에 "마지막에는 글자 대비가 약 2:1 로 낮아짐"을 덧붙임(ac85341). |

## 고침 결과 (②' 고침, 커밋 ac85341)

- 고침 9개(중간 2·낮음 7: 1·2·3·4·5·6·7·8·10), 보류 2개(9·11, 이유는 표). 시험 11개 더함(목록 3·방 8), 기존 시험은 바뀐 디자인 값·문구에 맞춤.
- 로컬 검사(CI 결제 문제로 CI 대신): app `flutter gen-l10n` 변경 없음·`dart format` 0 변경·`flutter analyze` 문제 없음·`flutter test` **473 통과**·15 건너뜀(e2e); server `gofmt`·`go vet`·`go test -race` 통과; e2e 빈 포트 서버(`-web-dir web`) **15 통과**; web `node --test` 7 통과. 네이티브 변경 없음.

## 공격 시험·읽기로 문제 없음을 확인한 것

- **만료 순간**: 다시 계산 타이머가 ① 1분 ② 가장 이른 만료 ③ `sendingSince + 30초` ④ 흐림 시작 중 가장 이른 때 깨고, 그때 `expiresAt <= 지금` 을 빼고 참조를 버린다(글을 컨트롤러에 남기지 않음, `dispose` 에서 `_alive` 비움). 엔진과 같은 `MonotonicClock` 을 씀(`ChatService.clock`, 시험 `chat_service_chat_by_room` 이 같은 객체 확인). 타이머가 1ms 일찍 깨도 1ms 뒤 다시 깸(헛돌기 없음). 열린 지우기 메뉴도 그 말풍선이 빠지면 닫힘.
- **타이머 누수**: 방·목록 모두 `dispose` 에서 `DeadlineTimer.cancel`·구독 취소·`SerialReload.close`, 비동기 결과는 `_disposed`/`mounted` 확인 뒤 버림. 메뉴는 방이 사라져도 `alive()` 가 false → 닫힘.
- **두 번 보내기**: 컨트롤러 `_sending` 이 await 전에 켜져 두 번째 누름은 무시(T4, 개발 시험). 실패 한 줄 연타는 `retry` 가 두 번 불리지만 엔진이 S6a 넓은 검정 3번 고침으로 다시 암호화하지 않음.
- **한글 조합**: `composing` 이 있으면 자르지 않고, 조합이 끝난 값에서 코드 포인트로 자름. 넘는 글은 `sendText` 가 `tooLong` 으로 막고 입력 글을 남김. 4,000 경계: 이모지 4,001개 → 4,000 코드 포인트, 이모지 조합이 잘려도 한도 안(개발 시험 + 읽기).
- **길게 누르기**: 내 말풍선만(상태 무관), 받은 말풍선은 아무것도 없음, `SelectableText` 없음, `peerGone` 방은 "Delete from this device", `failed` 결과면 그대로, 뒤로 가기는 메뉴만 닫음(T9). 메뉴는 흰 바탕·1px 선·그림자 없음·높이 48.
- **peerGone 방**: 입력 줄 대신 한 줄, 포커스 있으면 키보드 닫힘, 풀리면 입력 줄 돌아옴, 입력하던 글은 컨트롤러에 남음(T8).
- **실패 표시 30초**: `failed` 는 바로, `sending` 은 `sendingSince`(없으면 `createdAt`) + 30초에 다른 사건 없이 나타남, 다시 보내기 뒤 사라짐.
- **접근성**: 링은 `label`+`value`(내림, 59초·59분·47시간·48시간 경계), 메시지 없으면 읽지 않음, `liveRegion` 없음. 목록 한 줄은 버튼 하나로 이름·미리보기·시각·링이 차례로(T11). 보내기 원 `enabled` 는 글 있을 때만, 모양은 검은 원 그대로. 내 말풍선 `onLongPressHint`. 2.0배 글자 넘침 없음(T10, 개발 시험).
- **비밀**: 위젯 `Key` 는 메시지·방 id 만(`room.item/msg/sep/fail.<id>`, `chats.*.<roomId>`), `RoomController`·`ChatSummary`·`ChatChange` 의 `toString` 에 글 없음, 새 코드에 `print`·로그 없음. 엔진 `_summary` 는 미리보기를 만든 뒤 메시지 바이트를 0으로 덮음.
- **스크롤**: `reverse: true` 로 맨 아래 고정, 내가 보내면 `jumpTo(0)`, 맨 아래면 새 글 보임(T7).
- **많은 메시지**: 1,000개에서 지연 생성(13개만 그림), 끌기 예외 없음(T6).
- **백그라운드 복귀**: `resumed` 에서 `recompute` + `reload`(방), `_load`(목록).
- **문구**: 화면 글자는 모두 arb(en·ko 19개 키, 복수형·자리표시자 같음), 시각은 intl(영어 U+202F 처리), 달력 날짜 비교로 서머타임 안전(`time_label_calendar_days_not_24h`).
- **범위**: + 숨김, 톱니 숨김, 읽음 표시 없음, 새 패키지 없음, 엔진 API 는 `chat()`·`clock` 만 더함(S6.md 에 (제안)으로 적힘).

## 검정에 쓴 것 (커밋 안 함)
- `/tmp/s6bv/app/test/attack/s6b_attack_test.dart`(T1~T11), `render_test.dart`·`rects_test.dart`(디자인 대비 PNG·크기, 시험 환경용 한글 대체 글꼴을 테마 복사본에만 넣음), `/tmp/s6bv/app/test/chat/attack_perf_test.dart`(실제 DB 엔진 1,000개), 비교 그림 `/tmp/s6bv-px/cmp_*.png`.
