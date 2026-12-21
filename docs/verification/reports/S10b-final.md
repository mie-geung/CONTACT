# S10b 최종 검정 (④) — PR #12 앱 알림

- 날짜: 2026-12-21
- 브랜치: `s10b-push-app` (검정한 커밋 47362a0, main 9318de0 과 합침 — main 이 그사이 바뀌지 않아 합칠 것 없음)
- 판정: **통과** (새로 찾은 높음·중간 문제 0)

## (a) S10.md 완료 기준 (S10b)
- 로컬 검사·e2e 모두 통과(아래 c), 네이티브 체크리스트 14항목은 넓은 검정 보고에서 줄마다 확인됐고 이번에 핵심 줄(아래 b, e)을 다시 읽었다.
- Firebase/Apple 값 없이도 앱 정상: Gradle 은 속성 넷 다 없으면 자원 없음 → `FirebaseApp.getApps` 비어 토큰 null → 등록기가 아무것도 하지 않음. iOS 는 환경 읽기 실패면 null.
- 화면 글자 변경 없음(arb 파일 안 건드림). 알림 문구·채널 이름은 OS 자원 파일(`strings.xml`·`Localizable.strings`) — CLAUDE.md 예외에 맞음.
- `PairingBackend` 인터페이스에 새 메서드 없음, `features/*`·`app.dart` 안 건드림(S6b 와 겹치지 않음).

## (b) 넓은 검정 7건이 실제로 고쳐졌는지 (코드·시험으로 직접 확인)
| 번호 | 확인 |
|---|---|
| 1 (중간) | `push_registrar.dart` `_once`: `permissionStatus()` 가 false 일 때만, 그리고 `push_last_hash` 가 있을 때만 `clearPush`. 허락된 채 `token()` 이 null 이면 그냥 돌아감(서버·저장 값 유지). 시험 `push_registrar_keeps_server_token_on_transient_null`·`push_registrar_deletes_when_permission_off`, e2e `push_registrar_real_server` 있음·통과. PROTOCOL 3.5 앱 쪽 둘째 줄이 코드와 같다. |
| 2 | `askIfNeeded`: 도는 중이면 `_askAgain`·`_askLatest` 를 남기고, `_askLoop` 가 `!_askDone` 동안 가장 새 판단으로 다시 돈다. 시험 `ask_rechecks_when_room_appears_during_check`. |
| 3 (제안) | `_once` 가 토큰을 받기 전에 `_asked()`(`push_asked`) 확인 — 친구가 없으면 Apple·Google 등록 없음. 이미 허락된 기기는 `_ask` 에서 창 없이 granted 로 치고 기록 후 `sync`. iOS `registerForRemoteNotifications` 는 `token`·`requestPermission`(허락 시) 안에서만 불리고 시작 때는 안 불림(AppDelegate 확인). Android 는 매니페스트 자동 시작 끔. 시험 `push_registrar_waits_for_first_friend`·`no_token_before_first_friend_even_if_granted`. PROTOCOL 3.5·S10.md 에 (제안)으로 적힘, 이번 검정에서 USER_TODO 2절 (제안) 확인 줄에 한 문장 보탬. |
| 4 | `ci.yaml` 세 매니페스트 검사 단계 모두 `[ -z "$files" ] … exit 1`. 시험 `ci_manifest_checks_fail_when_no_manifest`. |
| 5 | `PushService.kt`: `leftMs = minOf(ttlMs, message.sentTime + ttlMs - System.currentTimeMillis())`, `ttlMs = message.ttl * 1000L`(Long), 0 이하면 안 띄움, 7일로 자름, API 26+ `setTimeoutAfter`. 서버 FCM `ttl` 은 남은 ms 를 초로 올림(최대 1초 차이). `sentTime` 이 0 이면 음수 → 안 띄움(안전한 쪽). 시험 `android_push_service_rules` 가 이 줄을 글자로 확인. |
| 6 | `syncIfReregistered()`: 마지막 PUT 뒤 `registrationCount` 가 늘었을 때만 `sync`. `AppController.didChangeAppLifecycleState` 가 `paused`/`hidden` 에서 부름. 시험 2개 있음·통과. |
| 7 | `_running` 을 `_loop` 의 `finally` 에서 비움(마지막 `_again` 확인과 같은 동기 구간), `_asking` 도 같은 방식. 시험 `push_registrar_sync_during_finish_is_not_lost`. |

## (c) 로컬 검사 (CI 결제 문제로 직접 돌림)
- app: `flutter gen-l10n` 뒤 `git status` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 140개 파일 0 변경, `flutter analyze` 문제 없음, `flutter test` **458개 통과**(19개 건너뜀 = 서버 주소가 없을 때 건너뛰는 e2e).
- server: `gofmt -l .` 빈 결과, `go vet ./...` 통과, `go test -race ./...` 모든 패키지 ok.
- e2e: Go 서버를 빈 포트(34451)에 `-config app/test/e2e/server-config.json -web-dir web` 로 켜고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` → **19개 통과**. 서버 로그 8줄에 토큰·내용 없음(시작·종료·"알림: APNs 꺼짐, FCM 꺼짐" 뿐).
- web: `node --test web/test/*.test.mjs` 7개 통과.

## (d) CI
- 47362a0 의 체크: `changes` 작업이 "recent account payments have failed or your spending limit needs to be increased" 로 시작조차 못 했고 나머지는 그래서 건너뜀, `ci-ok` 실패. **결제 문제만의 실패이며 코드 때문에 실패한 작업은 없다** → roles.md 규칙대로 불통과 사유가 아니다.
- Android/iOS 빌드는 이 환경에서 할 수 없다. `docs/USER_TODO.md` 8절 "PR #12(S10b 앱 알림) Android/iOS 빌드 미확인" 줄이 있음을 확인했다.

## (e) 비밀·개인정보·디버그 코드
- 저장소에 실제 Firebase 값 없음(`AIza…`, `1:…:android:` 검색 빈 결과). Gradle 오류는 속성 이름만.
- 더한 Dart·Kotlin·Swift 줄에 `print`/`debugPrint`/`NSLog`/`Log.*` 없음. `PushToken.toString` 이 토큰을 숨김, 예외 문구에 값 없음.
- 기기 DB 에는 토큰 원문이 아니라 SHA-256 해시 b64u·시각·"1" 만.
- 알림에 내용·이름 없음: Android 는 데이터가 정확히 `{"k":"n"}` 일 때만 제목 없는 고정 문구, iOS 는 서버 상수 `loc-key` `NEW_MESSAGE`. 앱이 앞이면 띄우지 않음.

## (f) 사용자 확정 사항
- 시간 약속: Android 8+ 는 만료 때 스스로 사라짐, iOS·Android 7.x 는 앱을 열 때 지움(명세에 적힌 한계, PROTOCOL 3.5·S12 에 적힘). 서버는 연락 관계·로그를 남기지 않음(S10a 그대로).
- 디자인: 새 화면 없음. Figma 에 없는 것(알림 아이콘·문구·채널 이름·권한 묻는 때)은 USER_TODO 2절 (제안) 확인 목록에 있음.
- 암호 원시 연산 직접 구현 없음(해시는 `primitives.dart` 의 `cryptography` 감쌈 사용).

## 새로 본 것 (문제 아님, 참고)
- Firebase 값을 넣은 Android 빌드는 앱 시작 때 `FirebaseInitProvider` 가 `FirebaseApp` 만 만든다(토큰·기기 등록은 자동 시작 끔으로 막힘). 실기기에서 첫 친구 전 네트워크 요청이 없는지는 USER_TODO 6절 기기 확인 때 함께 보면 좋다.
- 앱을 닫을 때 등록기가 도는 중이면 그 요청은 실패로 조용히 끝난다(다음 실행 때 다시) — 문제 없음.

## 결론
넓은 검정의 중간 1·낮음 6 모두 코드와 시험으로 고쳐진 것을 확인했고, 새 높음·중간 문제는 없다. 로컬 검사·e2e·web 모두 통과. CI 실패는 결제 문제뿐. **통과 — squash 머지.**
