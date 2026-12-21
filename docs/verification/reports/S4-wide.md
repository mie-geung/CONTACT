# S4 넓은 검정 보고 (PR #6, 브랜치 `s4-onboarding`)

- 대상: `git diff origin/main...origin/s4-onboarding` (커밋 41fb0fd), 명세 `docs/stages/S4.md`, `docs/PROTOCOL.md` 3·4·9장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다(검정용 코드는 모두 /tmp 복사본, 커밋 안 함):
  - **로컬 재실행**(복사본): `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` 232개 통과·4개 건너뜀(e2e). 서버 `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과(`TestSignatureVectorFromApp` 포함 — 서버의 실제 `SigningBytes` 로 비교함을 코드로 확인).
  - **실제 Go 서버로 e2e**: 서버를 직접 빌드해 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` 4개 통과. CI(41fb0fd): changes·server·app·e2e·android-build·ios-build·ci-ok 모두 success.
  - **명세 테스트 이름 대조**: S4.md 테스트 목록 41개 이름이 모두 있다.
  - **직접 공격 테스트**(복사본 `test/attack/`): 실제 Go 서버, 일부러 나쁘게 만든 `HttpServer`(악의적 서버), 실제 Bootstrap(sqflite ffi)+`StorageSession`+`ServerTime` 조합, 화면 크기·글자 크기·키보드 높이를 바꾼 위젯 테스트, 설정 주소 퍼징. 결과는 아래 "공격 테스트 결과"에 있고, 문제로 이어진 것은 문제 목록에 적었다.
  - **디자인 대조**: `contact-v2-1-시작-연결.png` 1·2·3번째, `contact-v2-english.png` 1·2번째 화면과 비교.

## 확인한 부분과 관점 수

이번 PR이 건드린 부분과 영향받는 부분 9개 × 120 = **1,080개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A01 서버 기기 등록·삭제 API | 앱의 등록·재등록·`DELETE /v1/devices/me` 가 서버 규칙과 맞는지(실제 서버로) | 12 | 108 |
| A02 서버 요청 서명 인증 | 공통 서명 벡터 파일·Go 테스트 | 10 | 110 |
| A14 앱 열쇠 만들기·보관 | 시작하기 순서(열쇠·토큰 저장 → 등록), 토큰·열쇠 지우기 | 20 | 100 |
| A18 앱 사라지기 엔진·Clock | 서버 시각으로 최고 시각 올리기/낮추기, 생명주기 연결 | 25 | 95 |
| A19 앱 서버 클라이언트·재시도 | signer·HttpApiClient·server_time·config | 70 | 50 |
| A20 앱 처음 켜기 화면 | 화면 1·2, 시작 실패 화면, 상태 기계 | 55 | 65 |
| A22 앱 대화 목록 | 빈 대화 목록(화면 3) | 15 | 105 |
| A29 앱 언어·디자인 값 | arb 새 문구, `AppText.input` | 25 | 95 |
| A30 CI·빌드·의존성·문서 | CI e2e 작업, `http` 의존성, 매니페스트, PROTOCOL·USER_TODO | 25 | 95 |
| **합계** | | **257** | **823** |

해당 없음의 대부분은 S4에 없는 것(봉투 암호·Ratchet Q021~Q030 대부분, 사진·알림·딥 링크·스토어 Q105~Q110, 서버 쪽 저장·청소)이다. 다른 부분(A03~A13, A15~A17, A21, A23~A28)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 2 · 낮음 10

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A19-Q016, A19-Q045, A18-Q016, A19-Q076 | 중간 | app/lib/src/net/server_time.dart:107-110, 158-183; app/lib/src/app_state.dart:150-154 | **`X-Contact-Now` 한 줄로 앱 시계가 망가진다.** `parseServerNow`는 16자리(최대 9,999,999,999,999,999)까지 받지만 Dart `DateTime`의 한계는 8,640,000,000,000,000이다. 직접 확인(H1, 실제 Bootstrap): 서버가 `9999999999999999`를 보내면 `raiseHighWaterTo`가 메모리 최고 시각을 그 값으로 올린 뒤 `highWater.save()`의 `clock.now()`가 `RangeError` → `observe`의 catch 뒤 offset 계산의 `clock.now()`가 다시 `RangeError`를 **밖으로** 던진다(ApiException 이 아님). 그 뒤로는 `serverNowMs()`(서명 시각)가 매번 `RangeError`라 **어떤 요청도 보낼 수 없어** 정상 서버 시각으로 고칠 기회도 없고, 만료 엔진·1분 저장 타이머의 `clock.now()`도 모두 실패한다(앱을 다시 켜야 풀림 — 저장은 실패해서 DB엔 남지 않음). 범위 안의 큰 값(`8640000000000000`, H2)은 저장까지 되어 다시 켜도 남는다(다음 정상 응답의 낮추기로 풀리긴 함). S6에서 `만료 = now + ttl` 계산이 범위를 넘을 수 있다. | `parseServerNow`(또는 `observe` 입구)에서 상식 범위만 받는다: 예) `2026-01-01 ≤ t_srv ≤ 2100-01-01`(ms 상수) 밖이면 무시. `raiseTo`/`lowerTo`에도 같은 범위 검사. `observe`의 마지막 offset 계산은 예외가 새지 않게. 테스트 `server_now_out_of_range_ignored`(16자리·`8640000000000000`·0 → 최고 시각 그대로, 다음 요청 정상). || 고침 04b97ec — 범위 2025-01-01~2100-01-01(테스트 기준 시각이 2025-12라 2026 대신 2025로), `parseServerNow`·`decideHighWater`·`observe`·`adoptSkewNow`·`StorageSession.raiseTo/lowerTo/recordServerSeen` 검사, offset 계산 예외 차단. 테스트 `server_now_out_of_range_ignored`(순수·실제 저장소), api_client `범위 밖 X-Contact-Now·clock_skew now` |
| 2 | A20-Q102, A20-Q100, A29-Q102 | 중간 | app/lib/src/features/onboarding/name_screen.dart:137-208 | **이름 화면이 키보드가 뜨면 넘쳐서 시작하기 버튼이 가려진다.** Column(+Spacer)이 스크롤되지 않는다. 직접 확인(키보드 높이 = 화면의 42%): 320×568(iPhone SE 1세대급)에서 글자 크기 **1.0에서도** 23px 넘침, 375×667에서 1.3배 25px·2.0배 212px, 360×640에서 1.3배 21px. 키보드 없이도 3.0배에서 245px 넘침. 버튼과 오류 한 줄이 잘려 보이지 않는다(키보드 "완료"로만 제출 가능). | `LayoutBuilder` + `SingleChildScrollView` + `ConstrainedBox(minHeight: 화면 높이)` + `IntrinsicHeight`(또는 `CustomScrollView` + `SliverFillRemaining(hasScrollBody: false)`)로 감싸 넘치면 스크롤되게 하고 버튼은 평소처럼 맨 아래에 둔다. 테스트 `name_screen_no_overflow_large_text_keyboard`(320×568, 글자 1.0·2.0배, 키보드 inset). || 고침 04b97ec — `CustomScrollView`+`SliverFillRemaining(hasScrollBody: false)`. 테스트 `name_screen_no_overflow_large_text_keyboard`(320×568 ×1.0/×2.0, 375×667 ×1.3/×2.0, 360×640 ×1.3, 키보드 42%; 320×568 ×3.0 키보드 없음) — 버튼까지 스크롤해 눌러 등록 |
| 3 | A18-Q058, A19-Q045, A18-Q050 | 낮음 | app/lib/src/net/server_time.dart:100-102; docs/PROTOCOL.md 9장 | **위조한 과거 서버 시각으로 최고 시각을 낮춰 메시지 수명을 늘릴 수 있다.** 직접 확인(H3): 1시간짜리 메시지, 30분 뒤 기기 시계를 30일 되감고 서버 응답을 위조(`X-Contact-Now` = 되감은 시각) → 낮추기 조건(`|t_dev − t_srv| ≤ 5분`, `hw > t_srv + 10분`)을 만족해 최고 시각이 30일 전으로 내려가고, 실제 2.5시간 뒤에도 메시지가 남아 있다. 이미 지워진 행은 되살아나지 않는다. TLS 가로채기(인증서 고정 없음 — iOS는 사용자가 설치한 루트 인증서를 앱도 믿게 할 수 있음)나 디버그 http가 필요하고, "되감기 + 비행기 모드"로도 비슷한 연장이 가능해(PROTOCOL 9장이 받아들인 한계) 더해지는 위험은 작다. 다만 PROTOCOL 9장의 "한계(받아들임)"는 미래 시각(일찍 사라짐)만 적고 과거 시각(늦게 사라짐)은 적지 않았다. | 앱이 지금까지 본 가장 큰 `t_srv`(왕복 2초 이하)를 settings에 저장해 두고 **그 값보다 아래로는 낮추지 않는다**(`lower = max(t_dev, t_srv, 본 적 있는 최대 서버 시각)`). 정상적인 "기기 시계가 앞으로 튀었다 돌아온" 경우에는 영향 없음. PROTOCOL 9장 한계에 과거 시각도 적는다. 테스트 `lower_never_below_max_seen_server_time`. || 고침 04b97ec — settings `max_server_seen`(기기 시계와 5분 안·왕복 2초 이하일 때만 기록 — 미래 위조 값이 낮추기를 영영 막지 않게), 낮출 곳 = max(t_dev, t_srv, seen). PROTOCOL 9장 한계에 과거 시각 추가. 테스트 `lower_never_below_max_seen_server_time`, `max_server_seen_persisted_and_bounds_lowering`(실제 저장소, 다시 켜도 남음) |
| 4 | A22-Q102, A29-Q102 | 낮음 | app/lib/src/features/chats/chats_screen.dart:35-38 | 제목 줄이 `SizedBox(height: 48)` 고정이라 글자 크기를 키우면 "대화"/"Chats" 제목이 잘린다(직접 확인: 2.0배에서 제목 상자 높이 48로 묶임, 필요한 높이 약 68). | `ConstrainedBox(constraints: BoxConstraints(minHeight: 48))`로 바꿔 최소 높이만 지킨다. 테스트(2.0배에서 제목 높이 ≥ 글자 높이). || 고침 04b97ec — `ConstrainedBox(minHeight: 48)` + 제목 `Flexible`, 본문 스크롤. 테스트 `chats_header_grows_with_large_text` |
| 5 | A20-Q103 | 낮음 | app/lib/src/features/onboarding/name_screen.dart:177-186 | 이름 입력 칸의 터치 높이가 45px(`isDense` + 아래 여백 12)로 Android 기준 48 미만(`meetsGuideline(androidTapTargetGuideline)` 실패; iOS 44 기준은 통과). | `contentPadding`의 위쪽 여백을 늘리거나 `ConstrainedBox(minHeight: 48)`. 테스트에 `androidTapTargetGuideline` 추가. || 고침 04b97ec — 위 여백 4 더함. 테스트 `name_field_tap_target_48`(android·iOS 기준) |
| 6 | A20-Q103, A29-Q103 | 낮음 | app/lib/src/features/onboarding/name_screen.dart:199-204; boot_failure_screen.dart:180-185 | 등록 실패·지우기 실패 한 줄이 `AppText.caption`(#ADADAD, 흰 바탕 대비 약 2.3:1)이라 정작 읽어야 할 오류가 가장 흐리다(WCAG 4.5:1 미만). | 오류 한 줄은 `gray1`(#757575, 약 4.6:1)로(디자인의 회색 범위 안). 토큰에 `AppText.error`(작은 크기·gray1)를 두고 두 화면이 쓴다. || 고침 04b97ec — `AppText.error`(11, #757575 ≈ 4.6:1; 디자인 회색 안). USER_TODO (제안) 확인 목록에 올림. 테스트 `오류 한 줄은 흰 바탕 대비 4.5:1 이상` |
| 7 | A19-Q073, A10-Q041 | 낮음 | app/lib/src/net/api_client.dart:361-385 | 재등록에 쉬는 시간이 없다. 동시 요청은 한 번으로 묶이지만(직접 확인 R1: 실제 서버, 동시 30개 → 등록 1번), 서버가 등록 뒤에도 계속 `unknown_device`를 주거나 등록이 429/5xx로 실패하면 **요청마다** 등록을 한 번씩 한다(직접 확인 E2: 연달아 10번 가져오기 → 등록 10번, 요청 30개). S6의 주기적 가져오기·재시도와 겹치면 서버의 IP당 등록 한도(시간당 10)를 금방 다 쓴다. | 마지막 재등록 실패(또는 재등록 직후 다시 `unknown_device`) 시각을 기억해 1분부터 두 배씩(최대 1시간) 재등록을 건너뛰고 `unknownDevice` 오류를 그대로 돌려준다. 테스트 `reregister_backs_off_after_failure`. || 고침 04b97ec — 1분부터 두 배(최대 1시간), 재등록 실패·재등록 직후 `unknown_device` 모두. PROTOCOL 3장 적음. 테스트 `reregister_backs_off_after_failure`, `재등록 직후에도 unknown_device 면 쉰다` |
| 8 | A19-Q040, A19-Q075 | 낮음 | app/lib/src/net/api_client.dart:413-428 | `observe`(최고 시각 올리기 → 저장 → **sweep**)를 응답 본문을 읽기 **전**, 15초 끊기 타이머 안에서 기다린다. sweep이 길면(DB·보관함 지우기가 많을 때) 서버가 이미 처리한 요청(등록 201, ack)이 앱에선 `network` 오류가 된다. 등록·ack는 멱등이라 피해는 작지만 사용자에게 "연결하지 못했어요"가 뜰 수 있다. | 응답 머리의 시각만 기록하고 최고 시각 고치기는 본문을 다 읽은 뒤(또는 요청과 떼어 순서대로 한 번에 하나씩) 한다. 테스트(느린 `raiseTo` 가짜로 요청이 성공하는지). || 고침 04b97ec — 본문을 다 읽고 끊기 타이머를 끈 뒤 observe, ServerTime 안에서 하나씩 차례로. 테스트 `느린 최고 시각 고치기(sweep)가 요청을 시간 초과로 만들지 않는다`(실제 HttpServer, 고치기 전 코드에서는 network 로 실패함을 확인), `동시에 온 observe 는 하나씩 차례로` |
| 9 | A20-Q119, A20-Q096 | 낮음 | app/lib/src/app_state.dart:415-430 | 등록 실패는 모두 "연결하지 못했어요. 다시 시도해 주세요." 한 줄 — 저장 실패(열쇠 저장 오류)에도, 429(`retryAfter` 무시)에도 같다. 429 때 사용자가 바로 다시 누르면 한도만 더 쓴다. | 429면 `retryAfter` 동안 버튼을 잠시 비활성(문구는 그대로 한 줄)으로 두고, 저장 오류는 종류만 구분해 두었다가 S11/S12에서 문구를 정한다. || 고침 04b97ec — `RegisterError`(network/rateLimited/storage) 별 문구, 429 는 `Retry-After`(없으면 30초, 최대 10분) 동안 버튼 끔. 문구 (제안) USER_TODO. 테스트 `register_429_waits_retry_after`, `429 에 Retry-After 가 없으면…`, `저장 실패는 다른 한 줄`, `실패 문구 한국어` |
| 10 | A19-Q071 | 낮음 | app/lib/src/app_state.dart:448-455 | 앱 위젯이 사라질 때 저장소는 닫지만 `HttpApiClient`(`http.Client`, 연결 유지 소켓)는 닫지 않는다. | `ApiClient`에 `close()`를 두고 `shutdown`에서 부른다. || 고침 04b97ec — `ApiClient.close()`, `shutdown`에서 부름. 테스트 `shutdown_closes_api_client` |
| 11 | A19-Q019, A30-Q118 | 낮음 | app/lib/src/config.dart:82-105 | 서버 주소의 **호스트 글자**를 검사하지 않는다(직접 확인: `https://example.com;x`, `https://exa_mple.com`, `https://-bad-.com`, `https://a..b` 통과, `https://例え.jp`는 `https://%e4%be%8b…jp`로 바뀌어 통과). 빌드 설정 실수가 "설정 오류" 화면이 아니라 모든 요청의 `network` 오류("연결하지 못했어요")로 나타난다. | 호스트는 소문자 영문·숫자·`-`·`.`(punycode, 라벨 1~63자, 앞뒤 `-` 없음) 또는 IP 리터럴만 받는다. 테스트 케이스 추가. || 고침 04b97ec — `isValidHost`(라벨 1~63자·앞뒤 `-` 없음·253자, 끝 라벨 숫자만 거부, IPv4/IPv6 검사) + 주소에 `%` 거부(Uri 가 `%41` 을 풀어 받음). 웹 주소도 같음. 테스트 `config_rejects_bad_host_chars` |
| 12 | A20-Q017, A20-Q019 | 낮음 | app/lib/src/features/onboarding/name_screen.dart:59-71 | 입력 자르기가 **정리(NFC) 전** 코드 포인트로 센다. NFC가 글자를 늘리는 문자(예: U+0958 20개 → 40 코드 포인트)는 30자 안으로 보이는데 버튼만 꺼지고 이유가 없다. NFD로 붙여 넣은 한글은 자모 단위로 잘려 경계에서 음절이 바뀔 수 있다(예: "각"의 받침이 잘려 "가"). 드문 경우. | 자르기 판단을 `canonicalizeName` 결과 길이로 하고(넘는 부분만 원문에서 뒤에서부터 덜어 냄), NFD 입력은 먼저 NFC로 바꿔 넣는다. 또는 보류하고 사유 기록. || 고침 04b97ec — 정리(NFC)한 길이로 판단해 뒤에서부터 덜어 냄, 조합 중이 아니면 NFD 를 NFC 로 합쳐 넣음. 테스트 `name_length_counted_after_nfc` |

## 고침 결과 (②' 고침)

- 12건 모두 고침(보류 0). 고침 커밋 04b97ec, 각 문제 줄의 "처리" 칸에 테스트 이름을 적었다.
- 로컬: `dart format` 변경 없음, `flutter analyze` 문제 없음, `flutter test` 259개 통과·4개 건너뜀(e2e), 실제 Go 서버로 `test/e2e` 4개 통과.

## 공격 테스트 결과 (문제 없음으로 확인한 것)

- **서명 바이트 일치(실제 서버)**: 등록·서명 GET·ack·`DELETE /v1/devices/me` 모두 서버가 받음. `after`=0·1·2^53−1, `limit`=1·100 조합 6개 모두 서명 통과(경로+쿼리 문자열을 그대로 보냄). 공통 벡터는 Dart 테스트와 Go `TestSignatureVectorFromApp`(서버의 실제 `SigningBytes`)가 같은 파일을 읽는다.
- **재등록 폭주(실제 서버)**: 등록 → `DELETE /v1/devices/me` → 동시에 서명 GET 30개 → `POST /v1/devices` **정확히 1번**, 30개 모두 성공(요청 61개 = 30 + 등록 1 + 다시 보내기 30). 다시 보낸 요청이 또 `unknown_device`면 오류로 끝남(반복 없음, E2). 등록 요청·삭제 요청에는 재등록하지 않음.
- **clock_skew(실제 서버)**: 기기 시계 +2시간·−2시간·+400일·−400일에서 등록이 모두 요청 2개(처음 + 한 번 다시)로 성공하고 이어진 서명 GET도 성공. 악의적 서버가 늘 `clock_skew`를 주면 요청 정확히 2개 뒤 `clockSkew` 오류(E1, 반복 없음). 다시 보낼 때 nonce·ts 새로 만듦(서버가 replay로 막지 않음).
- **리디렉트**: 307 + `Location: 다른 서버` → 따라가지 않고 `badResponse`, 다른 서버에 요청 0개(E3).
- **응답 상한**: 3MiB(Content-Length 있음/없음 chunked) → 약 40ms 안에 `badResponse`(E4). **gzip 폭탄**(압축 300KB → 풀면 300MiB, `Content-Encoding: gzip`; dart:io가 `Accept-Encoding: gzip`을 보내고 자동으로 풂) → 풀린 바이트 기준 2MiB에서 끊겨 `badResponse`, 메모리 증가 약 17MiB(G1).
- **느린 서버**: 머리를 안 보냄 → 끊기 시간에 `network`(E6). 머리 뒤 본문을 0.5초마다 1바이트 → 전체 끊기 시간(3초 설정) 안에 `network`(E5 — 머리·본문 합쳐 한 번의 한도).
- **`X-Contact-Now` 모양**: 두 번 온 헤더(`1, 2`)·`+5`·`0x10`·17자리 → 무시(E7). 왕복 2초 넘는 응답은 쓰지 않음(기존 테스트 확인).
- **악의적 서버 시각으로 일찍 지우기**: 미래 시각(범위 안)으로 최고 시각을 올리면 모든 메시지가 바로 지워진다(H2) — 명세·PROTOCOL 9장이 받아들인 한계("서버는 어차피 봉투를 지울 수 있음") 그대로. 다음 정상 응답(기기 시계가 서버와 5분 안)에서 낮추기로 돌아온다(H2 확인). 범위 밖 값은 문제 1.
- **등록 도중 앱 종료**: 코드 순서 확인 — ① 열쇠 저장 ② 이름·토큰 저장(`registered=false`) ③ `POST` ④ `registered=true`. ①과 ② 사이에 꺼지면 다음 부팅에서 "열쇠만 있음" → 새 열쇠·토큰(서버엔 아직 아무것도 없음). ②~④ 사이에 꺼지면 이름을 미리 채우고 같은 열쇠·같은 토큰으로 다시 등록(서버 200, 같은 device_id — 실제 서버 `register_idempotent_real_server`). 이름을 바꾸면 저장 뒤 같은 열쇠로 등록. 두 번 누르기·등록 중 다시 시도는 `_registering`으로 한 번만.
- **이름 입력 경계**: 조합 중(composing) 31번째 한글은 자르지 않고 버튼만 꺼짐 → 조합이 끝나면 30자로 잘림 → 키보드 "완료"로 제출 시 30자로 등록(U7, 실제 TextField). 줄바꿈은 지워짐(조합 정보는 없어짐 — 줄바꿈과 조합이 동시에 오는 경우만). 방향 바꿈 문자만·`U+200B`·`U+3164`(한글 채움)·공백·탭만 → 버튼 꺼짐. `a<RLO>b` → 저장 값은 정리된 `ab`. 이모지 ZWJ 묶음이 30자 경계에 걸리면 코드 포인트 단위로 잘림(대리 쌍은 가르지 않음, 표시만 다른 이모지가 됨 — 받아들일 만함). 조합 중에는 한도 없이 길어질 수 있으나 조합이 끝나면 잘림.
- **설정 주소**: 경로·쿼리·`#`·사용자 정보(빈 `@` 포함)·역슬래시·공백·`%2F@`·`%23@` 속임·`ws:`·`file:`·포트 0/65536·`//`로 끝남 → 모두 거부. 릴리스에서 `http`/`HTTP` → `server_not_https`. 끝 `/` 하나와 대문자는 정리. 디버그 빈 값 → `http://127.0.0.1:8080`. (호스트 글자 검사 빠짐은 문제 11)
- **Android 매니페스트**: main에 INTERNET 있음, `usesCleartextTraffic`은 debug에만(테스트가 main·profile에 없음을 확인).
- **로그**: `lib/src/net`, `app_state.dart`, 화면, `config.dart`, `wiring.dart`, `start_over.dart`에 `print`·`debugPrint`·`log` 없음. `ApiException`·`DeviceAuth`·`FetchedEnvelope`의 `toString`은 종류만.
- **처음부터 다시**: 확인 대화상자를 거쳐야만 지움, 지우는 경로(`db/`·`media/`·`first_run`)가 Bootstrap 경로와 같음, 지우기 실패 시 같은 화면 한 줄, 설정 오류 화면엔 버튼 없음. "다시 시도" 두 번 누르기 → 첫 번째가 곧바로 부팅 중으로 바꿔 두 번째는 무시.
- **생명주기**: resumed → `engine.onResume()`(sweep·VACUUM), paused → 최고 시각 저장, 위젯 제거 → 저장 멈춤·관찰 해제·엔진 dispose·DB 닫기(기존 테스트 `lifecycle_resume_runs_sweep_and_vacuum`·`high_water_saved_on_pause_wired`를 실제 Bootstrap으로 다시 돌려 통과).
- **접근성**: 제목 `header`, 입력 칸 이름표 "Name"(TextField 노드 label), 오류 한 줄 `liveRegion`, 시작하기 버튼 54px·시작 실패 화면 버튼들 Android/iOS 터치 기준 통과. 시작 실패 화면은 320×568에서 글자 3.0배까지 넘침 없음. 빈 대화 목록 문구는 넘침 없음(제목 잘림은 문제 4).
- **디자인 대조**: 화면 2 — 왼쪽 정렬 두 줄 제목, 회색 부제, 밑줄만 있는 큰 입력 칸(자동 포커스), 맨 아래 넓은 강조 버튼 하나: 디자인과 같음. 버튼 아래 오류 한 줄 자리(빈 글자도 높이를 차지)만큼 버튼이 디자인보다 약 40pt 위에 있다(보기 차이, 문제로 올리지 않음). 화면 3 — 왼쪽 큰 제목, + 와 톱니 숨김(명세대로, 제목 줄 높이 유지), 링 설명 줄 없음. 장식·색 없음, 강조 버튼은 화면마다 하나.
