# S6b 최종 검정 (PR #11, 브랜치 `s6b-chat-ui`, 커밋 6c07f79)

## 판정: **불통과** (머지하지 않음)

이유: 넓은 검정 8번 고침(위로 올려 보는 중 스크롤 위치를 `jumpTo` 로 되돌리기)이 **새 중간 문제 2개**를 만들었다. 둘 다 직접 위젯 시험으로 재현했다(시험 코드는 커밋하지 않음, `/tmp/s6bf-keep/`).

## 확인한 것

| 항목 | 결과 |
|---|---|
| (a) S6.md S6b 완료 기준 | 명세 시험 이름 모두 있음·초록. 다만 아래 F1 은 "맨 아래 유지"(명세 "목록은 맨 아래 유지") 동작을 깨뜨림 |
| (b) 넓은 검정 중간 1·2 고침 | 코드로 확인: 목록 읽기 실패 뒤 `_arm(failed: true)` 로 다시 걸림(1), 실패 한 줄 누르는 영역 `minTap` 48(2). 낮음 3·4·5·6·7·10 도 코드 확인. 보류 9·11 이유 타당 |
| (c) 로컬 검사 | app: `flutter gen-l10n` 변경 없음, `dart format` 0 변경, `flutter analyze` 문제 없음, `flutter test` **473 통과**·15 건너뜀(e2e). server: `gofmt -l` 없음, `go vet`·`go test -race ./...` 통과(서버 변경 없음). e2e·web 은 불통과가 정해져 다시 돌리지 않음(넓은 검정·고침 때 각각 15·7 통과 기록) |
| (d) CI | `changes` 가 결제 문제로 시작 못 함 → 나머지 skipped, `ci-ok` failure. 결제 문제는 판정 사유가 아님(코드 때문에 실패한 작업 없음) |
| (e) 비밀·디버그 | 새 `print`·로그 없음. `secret` 글자는 시험 데이터뿐. Key 는 id 만 |
| (f) 사용자 확정 사항 | 어긋남 없음. 디자인 값 변경(`bubblePadding`·`headerRingSize`·`fadeMinOpacity`)은 방 화면에서만 쓰임(`grep`), `RemainingRing` 기본값·크기 그대로 → S0·S4·S5 시험 모두 초록 |
| 입력 한도 거르개(4번 고침) | 선택 영역 바꿔 붙여넣기("abcde" 중 "bcd"→"XYZW" ⇒ "aXYZe"), 같은 글자 반복 가운데 붙여넣기, 이모지(서로게이트) 경계, 조합 끝 넘침(끝에서 자름), 한도에서 입력 거부(커서 그대로) — 모두 맞음 |
| 보내는 동안 이어 쓴 글(5번 고침) | `_clearSent`: 그대로면 비움·이어 쓰면 뒤만 남김·고치면 그대로. 새 문제 없음 |

## 새로 찾은 문제

| 번호 | 심각도 | 파일:줄 | 무엇이 문제인지 | 재현 | 고칠 방법 |
|---|---|---|---|---|---|
| F1 | **중간** | app/lib/src/features/room/room_screen.dart:114(`_atBottomSlack` 0.5 판단)·198(`_send` 의 `jumpTo(0)` 한 번) | **위로 올려 본 뒤 글을 보내면 그 뒤 상대 답장이 화면에 나타나지 않는다.** `jumpTo(0)` 한 번으로는 목록의 높이 추정이 바로잡히며 `pixels` 가 0 이 아닌 값(4~25)에 멈춘다. 사용자는 맨 아래(내 글)를 보고 있다고 느끼지만 화면은 "위로 올려 보는 중"(0.5 초과)으로 판단해, 새로 온 글마다 [_restore] 가 자리를 붙잡아 답장이 화면 아래 밖으로 밀린다(답장 3통 동안 79→150→221px 로 계속 멀어짐). 시간 제한 메시지라 못 본 채 사라질 수도 있다. 사이에 받은 글이 있으면 내가 보낸 글조차 일부 가려진다(아래 6.5px 잘림). 개발 시험 `scroll_up_keeps_position_on_new_message` 도 맨 아래에 닿으려면 `jumpTo(0)` 를 최대 5번 반복해야 한다고 적어 같은 현상을 보여 준다. 또 실제 엔진은 `sendText` 가 돌려주기 전에 변경을 알리므로(`chat_service.dart:415` `_emit`), 다시 읽기가 같은 그림 안에 끝나면 적어 둔 위치 복원이 `jumpTo(0)` 뒤에 돌아 맨 아래로 가지 않는다(가짜 엔진으로 재현: 60px 올려 보낸 뒤 114px) | `/tmp/s6bf-keep/final_attack2_test.dart` B1·B2, `final_attack_test.dart` A1·A2 | ① "맨 아래 따라가기" 상태를 따로 둔다: 보내기·사용자가 끝까지 내림 → 켬, 사용자가 위로 끌어 올림(`UserScrollNotification`) → 끔. 위치 복원은 이 상태가 꺼져 있을 때만. ② 맨 아래로 갈 때는 그린 뒤 `pixels > 0` 이면 다시 `jumpTo(0)`(몇 프레임 한도) 해 추정 보정이 끝날 때까지 맞춘다. ③ 보내기·맨 아래로 가기 때 이미 예약된 복원은 취소. ④ (권장) `ListView.builder` 에 `findChildIndexCallback`(메시지 id → 위치)을 넣어 새 글이 끼어도 기존 줄 요소를 재사용해 추정 오차 자체를 줄임. 시험: `send_while_scrolled_up_then_reply_visible`(올려 봄 → 받은 글 → 보냄 → 답장 3통 모두 보임, `pixels == 0`) |
| F2 | **중간** | app/lib/src/features/room/room_screen.dart:135-145(`_restore` 의 `jumpTo`) | **손가락으로 끄는 중이나 튕겨 미끄러지는 중에 새 글이 오면 스크롤이 멈춘다.** `ScrollPosition.jumpTo` 는 진행 중인 끌기·관성 동작을 취소한다. 끄는 중 글이 오면 그 뒤 손가락을 움직여도 목록이 따라오지 않고(50px 움직였는데 0px), 튕긴 관성도 그 자리에서 멈춘다. 대화가 오가는 중 지난 글을 훑을 때 흔히 생긴다(이번 고침이 만든 회귀) | `final_attack_test.dart` A3(p1=410 → 손가락 50 더 움직여도 p2=410), A4(관성 중 도착 → 그 자리 정지) | 끌기·관성 중(`position.isScrollingNotifier.value` 또는 활동이 `IdleScrollActivity` 가 아님)에는 `jumpTo` 하지 않는다: 복원을 미루고 스크롤이 멈출 때(`ScrollEndNotification`) 적용하거나, 그동안은 작은 밀림을 받아들인다. 시험: `incoming_during_drag_keeps_drag`(끄는 중 도착 → 손가락을 더 움직이면 그만큼 움직임), `incoming_during_fling_keeps_momentum` |

## 고칠 목록 (②' 고침에게)
1. F1 고침 + 시험 `send_while_scrolled_up_then_reply_visible`(받은 글 끼임·실제 엔진처럼 `sendText` 안에서 변경 알림 두 경우).
2. F2 고침 + 시험 `incoming_during_drag_keeps_drag`·`incoming_during_fling_keeps_momentum`.
3. 기존 `scroll_up_keeps_position_on_new_message` 의 `jumpTo(0)` 5번 반복은 F1 고침 뒤 한 번(또는 사용자의 끝까지 내리기 한 번)으로 맨 아래에 닿는지 확인하도록 바꾸는 것을 검토.
4. 고친 뒤 CLAUDE.md 검사·e2e(빈 포트, `-web-dir web`)·web 시험을 다시 돌려 보고서에 적기.

## 검정에 쓴 것 (커밋 안 함)
`/tmp/s6bf-keep/final_attack_test.dart`(A1~A6), `/tmp/s6bf-keep/final_attack2_test.dart`(B1~B3) — `app/test/attack/` 에 넣고 `flutter test` 로 돌림.
