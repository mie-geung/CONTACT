# S4 최종 검정 (PR #6, 브랜치 `s4-onboarding`)

판정: **통과** — 머지한다.

- 대상 커밋: cf03b0a(넓은 검정 고침 04b97ec + main 합침) + 이 보고 커밋(테스트 주석 고침 포함).
- 검정자는 앞 작업자(개발·넓은 검정·고침)의 설명을 믿지 않고 코드와 실행 결과로 다시 확인했다.

## (a) S4.md 완료 기준

| 기준 | 확인 |
|---|---|
| 테스트·CI(e2e 포함) 초록 | 아래 (c)(d) |
| 서명 벡터가 Dart·Go 양쪽에서 같은 결과(한 파일) | `server/internal/auth/testdata/app_signature_vector.json` 하나를 Dart `signer_matches_protocol_bytes`와 Go `TestSignatureVectorFromApp`가 함께 읽음. 둘 다 통과 |
| 릴리스 매니페스트에 INTERNET 권한 | `app/src/main/AndroidManifest.xml`에 있음. 평문 허용(`usesCleartextTraffic`)은 debug 매니페스트에만. `manifest_has_internet_permission` 통과 |
| PROTOCOL 9장의 서버 시각 올리기/낮추기 문구가 구현과 같음 | 9장(2초 왕복, 10진수, 범위 2025-01-01~2100-01-01, 올리기 `t_srv > hw+5분`, 낮추기 `|t_dev−t_srv| ≤ 5분`·`hw > t_srv+10분`·`max(t_dev,t_srv,seen)`, 본문 읽은 뒤 차례로 처리, `t_srv` 그대로 비교)과 `app/lib/src/net/server_time.dart`의 `decideHighWater`·`canRecordServerSeen`·`parseServerNow`·`ServerTime.observe`가 같음 |

명세의 테스트 이름 목록(위젯 20·단위 15·Go 1·e2e 4)이 모두 있다.

## (b) 넓은 검정 문제(중간 2, 낮음 10)가 실제로 고쳐졌는지

- 1번(중간, 범위 밖 `X-Contact-Now`): `parseServerNow`가 13자리 + 범위 검사, `decideHighWater`·`observe`·`adoptSkewNow`·`clock_skew` 본문 `now`·`StorageSession.raiseTo/lowerTo/recordServerSeen/maxServerSeen` 모두 `isPlausibleServerNow` 검사, offset 계산 예외는 밖으로 나가지 않음. 테스트 `server_now_out_of_range_ignored`(순수·실제 저장소) 통과.
- 2번(중간, 이름 화면 넘침): `CustomScrollView` + `SliverFillRemaining(hasScrollBody: false)`. 테스트 `name_screen_no_overflow_large_text_keyboard` 통과.
- 3~12번(낮음): 각 고침을 코드에서 확인(`max_server_seen`, 제목 줄 `minHeight`, 입력 칸 높이, `AppText.error`, 재등록 쉬기 1분~1시간, 본문 뒤 observe·차례 처리, `RegisterError` 종류·429 대기, `ApiClient.close()`, `isValidHost`·`%` 거부, NFC 뒤 길이). 보고서에 적힌 테스트가 모두 있고 통과.

### 서버 시각 범위 하한을 2025-01-01로 둔 판단

넓은 검정은 하한 2026-01-01을 권했고, 고침은 테스트 기준 시각(1766307600000 = **2025-12-21**)이 범위 안에 들도록 2025-01-01로 정했다. 받아들인다:
- 범위 검사의 목적은 Dart `DateTime` 한계를 넘는 값·엉뚱한 값으로 앱 시계가 망가지는 것을 막는 것이고, 하한 1년 차이는 이 목적과 무관하다.
- 과거로 위조한 시각으로 할 수 있는 일은 이미 막혀 있다: 올리기는 `t_srv > hw + 5분`일 때만이라 과거 값으로는 일어나지 않고, 낮추기는 기기 시계와 5분 안으로 맞아야 하며 `max_server_seen` 아래로는 내려가지 않는다. 남는 것은 `clock_skew` 본문으로 offset을 과거로 돌려 요청이 실패하는 정도인데, 그건 서버가 요청을 거부하는 것과 같은 수준이다(다음 정상 응답에서 돌아옴).
- 실제 서버 시각이 2025-01-01보다 이를 일은 없다(오늘 2026-12-21).

### 테스트 기준 시각 주석 오류 (낮음, 이 커밋에서 고침)

`app/test/net/api_client_test.dart:18`의 `t0 = 1766307600000` 옆 주석이 "2026-12-21"이었으나 실제 값은 **2025-12-21 09:00 UTC**다. 넓은 검정 고침 기록("테스트 기준 시각이 2025-12")이 맞고 주석이 틀렸다. 주석만 고치고 `server_time_test.dart`의 같은 값에도 날짜 주석을 붙였다(동작 변화 없음). 참고로 위젯 가짜(`test/onboarding/fakes.dart`)의 기기 시계는 2026-12-21이라 두 기준이 1년 다르지만, 서로 섞어 쓰는 테스트가 없어 문제는 없다.

## (c) 로컬 재실행 (이 검정자가 직접)

- `cd app && dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음, `flutter test` **259개 통과·4개 건너뜀**(e2e, 서버 주소 없을 때).
- `cd server && gofmt -l .` 없음, `go vet ./...` 통과, `go test -race ./...` 모두 통과.
- 실제 Go 서버를 빌드해 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **4개 통과**(등록 201·멱등 200·서명 가져오기·`DELETE /v1/devices/me` 뒤 자동 재등록). 서버 로그에 내용·ID 없음.

## (d) CI

cf03b0a: changes·server·app·e2e·android-build·ios-build·ci-ok 모두 success. 이 보고 커밋의 CI도 초록을 확인한 뒤 머지한다.

## (e) 비밀·개인정보·디버그 코드

변경분에 `print`·`debugPrint`·`log(`·TODO·비밀 값·개인 정보 없음. 오류 `toString`은 종류만. e2e 서버 설정은 등록 한도만(`rate_devices_per_hour: 1000`, 테스트용).

## (f) 사용자 확정 사항

어긋남 없음. 새 화면·문구(빈 목록, 등록 실패 종류, 시작 실패·설정 오류 화면, 오류 한 줄 색 #757575, 큰 글자 스크롤)는 모두 (제안)이고 `docs/USER_TODO.md` 확인 목록에 있다. + ·톱니는 명세대로 숨김. 화면 글자는 arb에만. 암호 원시 연산 직접 구현 없음(`cryptography`·Go 표준만). 새 의존성은 `http`뿐(명세대로).

## 남은 낮음(머지를 막지 않음)

- 없음(주석 오류는 이 커밋에서 고침).
