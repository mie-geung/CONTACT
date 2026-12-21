# S5 넓은 검정 보고 (PR #8, 브랜치 `s5-pairing`)

- 대상: `git diff origin/main...origin/s5-pairing` (커밋 5bd6866, 77개 파일), 명세 `docs/stages/S5.md`, `docs/PROTOCOL.md` 5·7·8·11장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다. 검정용 코드는 모두 /tmp 복사본에서 돌렸고 커밋하지 않았다.
- **CI 결제 문제로 CI 대신 로컬에서 CI와 같은 검사를 모두 돌렸다**(복사본):
  - app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` 318개 통과·8개 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과.
  - e2e: 서버를 CI와 같은 명령(`-config app/test/e2e/server-config.json -web-dir web`)으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080` 8개 통과(`pair_by_qr_two_devices`, `pair_by_invite_two_devices`, `invite_claim_second_person_fails`, `web_dir_serves_invite_page` 포함). 서버 로그에는 시작·권한 경고만(내용·ID·경로 없음).
  - web: `node --test web/test/*.test.mjs` 7개 통과(Node 22).
  - **Android/iOS 빌드는 이 환경에서 할 수 없다.** 네이티브 변경(매니페스트·gradle·entitlements·Info.plist·pbxproj)은 아래처럼 직접 읽어 검토했고, `docs/USER_TODO.md` 8절 "CI 복구 후 확인"에 "PR #8 Android/iOS 빌드 미확인"을 적었다.
- **직접 공격 시험**(복사본 `test/attack/`, 실제 저장소 두 벌 + 가짜 서버, 실제 Go 서버 `-web-dir`): 결과는 아래 "공격 시험 결과"와 문제 목록.
- **디자인 대조**: `contact-v2-1-시작-연결.png` 네 번째(화면 4), `contact-invite-flow-english.png`·`contact-초대흐름-한국어.png` I1~I4 를, Inter 글꼴을 넣고 그린 화면 그림(390×844)과 비교. 큰 글자(1.0·1.3·2.0배) × (390×844, 320×568) × 영·한으로 화면 4·찍기·I2·I3(이름 30자 포함)·I4(이름 30자 포함)·대화 목록 96가지를 그려 넘침 오류 0건.

## 확인한 부분과 관점 수

이번 PR이 건드린 부분과 영향받는 부분 10개 × 120 = **1,200개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A07 서버 초대 만들기·사용 | 앱의 createInvite·claim 사용 순서, claim 우회 | 20 | 100 |
| A08 서버 초대 웹 페이지·정적 페이지 | `-web-dir` 처리기, `web/contact/i`, `.well-known` | 60 | 60 |
| A13 서버 설정·시작·종료·배포 파일 | `-web-dir`/`web_dir` 설정, 배포 README·service·cloudflared | 20 | 100 |
| A15 앱 X3DH식 시작·Double Ratchet | hello 받기, 동시 연결·재연결, too_early | 35 | 85 |
| A19 앱 서버 클라이언트·재시도 | 보내기(outbox)·5초 가져오기·ack | 45 | 75 |
| A21 앱 친구 연결(QR·링크·앱 링크) | 화면 4·찍기·I2·I3, 카드 판정, 앱 링크, 네이티브 설정 | 90 | 30 |
| A22 앱 대화 목록 | + 버튼, 방 목록 최소 | 20 | 100 |
| A23 앱 대화방·보내기·받기 | I4 최소, 받기 처리·저장 | 35 | 85 |
| A29 앱 언어·디자인 값 | arb 새 문구(영·한), 디자인 대조 | 30 | 90 |
| A30 CI·빌드·의존성·문서 | CI web 작업·매니페스트 검사, 새 의존성 4개, PROTOCOL·USER_TODO | 35 | 85 |
| **합계** | | **390** | **810** |

해당 없음의 대부분은 S5에 없는 것(사진·알림·차단·시간 변경·WebSocket·서버 저장/청소, Ratchet 내부 Q021~Q030 대부분)이다. 다른 부분(A01~A06, A09~A12, A14, A16~A18, A20, A24~A28)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 2 · 낮음 9

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A21-Q057, A21-Q045, A15-Q018, A21-Q056 | 중간 | app/lib/src/features/pairing/pairing_service.dart:345-378(check), 383-482(connect) | **만료된 QR 카드로 "연결됐어요" 유령 방이 생긴다.** I 쪽은 카드의 `issued` 를 보지 않으므로 30분이 지난 QR 카드(스크린숏·복사한 QR 글자·QR 카드가 담긴 링크)도 `CardFresh` → 찍기 화면에서는 확인 없이 바로 연결 → 친구·방을 만들고 I4 에 "You're connected with Alex"를 보인다. R 은 hello 를 `opk_expired` 로 버리고 ack 하므로 상대에게는 아무것도 생기지 않는다. 직접 확인(A1): 31분 뒤·25시간 뒤 카드 모두 `CardFresh`, I 방 "Alex" 생김, R 방 0개·편지함 0. 사용자는 연결된 줄 알고 보내는 글이 영영 닿지 않는다(답이 없는 방). | I 쪽 판정에서 QR 카드(0x01)는 `issued + 30분 + 여유(예: 10분)` < 지금(앱 시계)이면 `CardInvalid`(또는 새 문구 "만료된 코드예요"), 초대 카드는 claim 이 막으므로 그대로. 기기 시계 차이를 생각해 `issued` 가 지금보다 아주 미래(예: +1일)여도 거부하지 않는다(받는 쪽 판단은 그대로 R). PROTOCOL 5.1/5.3 의 "issued 표시·참고용"에 "I 는 QR 카드의 issued 로 오래된 카드를 거른다(제안)"를 더한다. 테스트 `stale_qr_card_rejected`(31분 → invalid, 29분 → fresh). || 고침 fc31ee0: `isStaleQrCard`(QR 카드 `issued`+30분+10분 < 앱 시계 → `CardInvalid`, 이미 친구면 그대로 방), `connect` 도 다시 확인 → `PairingError.invalid`. 미래 issued·초대 카드는 거르지 않음. PROTOCOL 5.3·S5.md 한계. 시험 `stale_qr_card_rejected`(29분 fresh·41분 invalid), `stale_qr_card_connect_refused_after_long_wait`, `stale_check_skips_invite_and_future_issued` |
| 2 | A23-Q041, A23-Q063, A15-Q060, A19-Q073, A10-Q041 | 중간 | app/lib/src/net/envelope_receiver.dart:99-121, 170-173 | **`too_early` 로 남기는 봉투에 상한이 없어 카드 하나로 받는 편지함을 7일 동안 막을 수 있다.** 내 카드(QR 을 본 사람, 초대 링크를 받거나 가로챈 사람 — claim 없이도 됨)를 가진 사람은 그 opk 로 정상 세션을 만들고 hello 없이 n≥1 봉투만 보내면, 모두 복호화에 성공해 `too_early` 로 **ack 되지 않고** 서버에 남는다(봉투 ttl 은 보낸 이가 7일로 고름). 직접 확인(A2): 200통 → 가져오기 한 번에 약 6.7초(시험 VM), 2시간·6일 뒤에도 200통 그대로, 가져오기마다 X3DH·서명 검사·복호화를 전부 다시 한다(5초 폴링보다 오래 걸려 계속 CPU 사용). 서버 받는 사람별 상한(2,000통, PROTOCOL 14장)까지 채우면 정상 친구의 봉투는 507 `mailbox_full` 로 거절되고 앱 outbox 는 507 을 "다시 해도 소용없음"으로 보고 지운다 → 7일 동안 받기 불가 + 배터리 소모. 버려지는 정크 봉투(ack 됨)로는 이런 지속이 생기지 않으므로 too_early 규칙이 만든 증폭이다. | 남기는 조건을 좁힌다: ① 같은 opk(같은 `sender_sign_pub`·`ek_pub`)로 남기는 봉투 수 상한(예: 20), 가져오기 한 번에 남기는 총수 상한(예: 50) — 넘는 것은 버리고 ack. ② 봉투 `server_ts − offset` 이 지금보다 일정 시간(예: 10분) 넘게 지났는데 아직 hello 가 없으면 버리고 ack(hello 는 같은 시작의 앞 봉투라 늦어도 몇 초~몇 분 안에 서버에 있음). ③ opk 가 이미 지워졌거나 유효 기한(+7일)이 지났으면 버림. PROTOCOL 7장 2 "순서 바뀜"에 상한·시간 한도를 적는다. 테스트 `too_early_capped_and_dropped_after_window`. || 고침 fc31ee0: `TooEarlyQueue` — 서버가 받은 지 10분 넘으면 버리고 ack, opk 하나당 20통·한 가져오기 50통 넘으면 버리고 ack(③은 이미 `unknown_opk`/`opk_expired` 가 먼저). 보내는 쪽은 같은 방 outbox 순서 지킴(hello 먼저). PROTOCOL 7장 2·11장 보내기 6. 시험 `too_early_capped_and_dropped_after_window`, `too_early_within_window_still_delivered_after_late_hello`, `sender_keeps_order_within_room` |
| 3 | A21-Q009, A07-Q009, A21-Q056 | 낮음 | docs/stages/S5.md "알려진 한계", docs/PROTOCOL.md 5.3 | 초대 링크를 먼저 손에 넣은 사람(메신저 미리보기·전달·가로챔)은 **claim 없이** 그 카드로 hello 를 보내 R 의 친구가 되고 이름도 마음대로("Mia") 정할 수 있다. 진짜 친구의 claim 은 그 뒤에도 성공(서버는 claim 과 봉투를 잇지 못함)해 진짜 친구 쪽에는 유령 방이 생긴다. 직접 확인(A3): 공격자 hello 먼저 → R 방 ["Mia"], 진짜 친구 claim 성공(초대 0개)·hello 는 `opk_used` 로 버려짐. 지금 한계 목록은 "iOS 스킴 가로채기"만 적고 있어 범위가 좁다. 암호 구조상 서버로는 막기 어렵고 S11 안전 번호가 방어다. | S5.md 알려진 한계·PROTOCOL 5.3 에 "링크를 가진 누구나 claim 없이 연결할 수 있고 이름은 상대가 정한다 — 링크는 믿는 경로로만 보내고, 안전 번호(S11)로 확인"을 적는다. 코드 변경 없음(보류 가능). || 문서로 처리(코드 변경 없음, 한계로 받아들임) fc31ee0: PROTOCOL 5.3 "한계", S5.md 알려진 한계에 적음 — 링크는 믿는 경로로, 안전 번호(S11)로 확인 |
| 4 | A21-Q107, A30-Q118 | 낮음 | app/android/app/build.gradle.kts:26-29 | 앱 링크 호스트를 dart-define 원문에서 꺼내 **소문자로 바꾸지 않는다.** 앱 설정(`parseServerOrigin`·`parseWebBase`)은 호스트를 소문자로 바꿔 링크를 만들므로 `CONTACT_SERVER=https://Contact.Example.com` 처럼 빌드하면 링크는 `contact.example.com`, 매니페스트는 `Contact.Example.com` — Android intent-filter 호스트 비교는 대소문자를 가리므로(문서: 소문자로 쓸 것) 링크가 앱으로 열리지 않는다(웹 "앱 열기"로는 됨). | `hostOf` 결과에 `.lowercase()`. CI 매니페스트 검사 예에 대문자 호스트 하나를 넣어 확인. || 고침 fc31ee0: `hostOf` 에 `.lowercase()`. CI android-build 를 `CONTACT_SERVER=https://Links.CI.example` 로 빌드하고 매니페스트에 소문자 호스트 확인(CI 복구 후 확인 — USER_TODO 8절). 시험 `manifest_app_links_camera_and_deeplinking_off` 에 소문자 검사 |
| 5 | A21-Q107, A21-Q119 | 낮음 | app/android/app/src/main/AndroidManifest.xml:49-51; app/lib/src/features/pairing/link_router.dart:62-66 | `pathPrefix="/contact/i"` 는 `/contact/i`(끝 `/` 없음)·`/contact/info…` 도 앱으로 연다. 앱은 우리 모양이 아닌 링크를 **아무 표시 없이** 무시하므로(직접 확인 A4: `…/contact/i#카드`, 뒤에 공백, `:443`, 대문자 호스트 등 모두 `CardInvalid`/무시), 메신저가 링크를 조금 바꿔 넘기면 앱이 열리기만 하고 아무 일도 없다. | 매니페스트를 `android:path="/contact/i/"`(링크는 늘 그 경로) 로 좁히거나, LinkRouter 가 `<webBase>/i` 또는 `miecontact://` 로 시작하지만 해석에 실패한 주소는 카드 null 인 `PendingLink` 로 넘겨 "쓸 수 없는 코드예요" 한 줄을 보이게 한다. || 고침 fc31ee0: 둘 다 — 매니페스트 `android:path="/contact/i/"`, LinkRouter 는 `<웹 주소>/i`·`miecontact:`(대소문자 무시)로 시작하지만 해석 실패한 주소를 카드 없는 링크로 넘겨 "쓸 수 없는 코드예요". 시험 `link_router_mangled_own_link_shows_invalid`, 매니페스트 시험·CI 검사에 경로 |
| 6 | A21-Q058, A18-Q058 | 낮음 | app/lib/src/features/pairing/pair_screen.dart:142-146 | QR 새로 그리기 타이머가 `validUntilMs`(저장소 앱 시계 = 되감기 막는 최고 시각 기준)와 **기기 시계**(`Provider<Clock>`)의 차로 기다린다. 기기 시계를 되감아 앱 시계가 앞서 있으면 되감은 만큼(예: 1일) QR 이 바뀌지 않아, 화면의 QR 은 30분 뒤 이미 만료(찍어도 1번 문제처럼 유령 방)인데 계속 보인다. | 기다릴 시간을 `qrCardLifetime` 고정(또는 `backend` 가 같은 시계로 남은 시간을 돌려줌)으로. FakeClock 시험: 기기 시계 −1일에서도 30분 뒤 새 QR. || 고침 fc31ee0: 새로 그리기 타이머를 `qrCardLifetime`(30분) 고정. 시험 `qr_refreshes_after_30_min_even_if_app_clock_ahead`(앱 시계 +1일) |
| 7 | A21-Q080, A21-Q073 | 낮음 | app/lib/src/features/pairing/scan_screen.dart:32-76 | 찍기 결과가 "쓸 수 없는 코드"·"내 코드"면 `_busy` 가 바로 풀리고, 카메라는 같은 QR 을 초당 여러 번 감지하므로 **같은 코드를 계속 다시 판정**한다(매번 Ed25519 검증 + `loadKeys`(보안 저장소 읽기)). 배터리·보안 저장소 부하. | 마지막으로 판정한 글자와 같으면(또는 결과 뒤 2초 동안) 무시. 시험 `scan_same_invalid_code_checked_once`. || 고침 fc31ee0: "다시 해도 같은 결과"(쓸 수 없음·내 코드·이미 쓰인 링크)를 받은 글자는 다시 판정하지 않음(네트워크 실패는 다시 가능). 시험 `scan_same_invalid_code_checked_once`, `scan_same_own_or_used_code_checked_once`, `scan_network_failure_can_retry_same_code` |
| 8 | A21-Q105, A21-Q119 | 낮음 | app/lib/src/features/pairing/plugins.dart:234-243 | 카메라 오류 중 `permissionDenied` 만 한 줄로 알리고, 그 밖(카메라 없음·사용 중·지원 안 함·초기화 실패)은 빈 회색 상자에 안내 한 줄("친구의 QR 코드를 비춰 주세요")만 남는다. 사용자는 왜 안 되는지 모른다. | 그 밖 오류도 `onDenied` 와 비슷한 콜백으로 "카메라를 쓸 수 없어요. 초대 링크로 연결해 주세요"(제안, arb·USER_TODO) 한 줄. || 고침 fc31ee0: `QrScannerFactory.build` 에 `onUnavailable`, 권한 말고 다른 오류는 "Can't use the camera. Connect with an invite link instead." / "카메라를 쓸 수 없어요. 초대 링크로 연결해 주세요"(제안, arb·USER_TODO 1절). 시험 `camera_unavailable_shows_line` |
| 9 | A19-Q076, A19-Q073 | 낮음 | app/lib/src/net/envelope_sender.dart:51-66, 84-101 | `sendEnvelope`·저장소가 `ApiException` 이 아닌 예외를 던지면 `flush` 가 `_schedule()` 전에 빠져나가 다시 보내기 타이머가 걸리지 않고(다음 앞으로 오기까지 멈춤), 그 뒤의 outbox 항목도 그 차례에 보내지 않는다. | 항목별 `try/catch (_)` 로 다음 시도 시각을 미루고 계속, `flush` 의 `_schedule()` 을 `finally` 로. || 고침 fc31ee0: 항목별로 보내고 예상 못 한 오류는 그 항목만 `markAttempt` 로 미루고 계속, `_schedule()` 을 `finally` 로. 시험 `sender_unexpected_error_continues_and_reschedules` |
| 10 | A30-Q118 | 낮음 | docs/stages/S5.md:37,112; web/README.md:44 근처("심볼릭 링크는 따라가지 않는다"); server/deploy/README.md 4절 | ① S5.md 의 `node --test web/test/` 는 Node 22 에서 실패한다(폴더 인자를 모듈로 읽음, 직접 확인). CI·web/README 는 `web/test/*.test.mjs` 로 맞음. ② web/README·deploy README 는 "심볼릭 링크는 따라가지 않는다"고 쓰지만 실제로는 **마지막 항목만** 막고 폴더 안을 가리키는 중간 링크는 따라간다(직접 확인: `contact/inside → real` 이면 `/contact/inside/a.txt` 200; 폴더 밖을 가리키는 링크는 os.Root 가 막아 404). 명세(S5.md)와 코드는 일치. | 문서 문구를 코드에 맞게("마지막 항목이 링크면 404, 폴더 밖으로는 나갈 수 없음") 고치고 S5.md 명령을 `*.test.mjs` 로. || 고침 fc31ee0: S5.md 명령을 `node --test web/test/*.test.mjs` 로, web/README·deploy README 를 "마지막 항목이 링크면 404, 폴더 밖으로는 못 나감, 중간 폴더 링크는 따라가므로 web/ 에 링크를 두지 않음"으로 |
| 11 | A21-Q033 | 낮음 | app/lib/src/features/pairing/connect_confirm_screen.dart:170-210; pairing_scope.dart:63-68 | 확인 화면(I3)에서 "나중에"·뒤로로 나가면 `CardFresh` 카드의 `token`(상대 배달 토큰)을 지우지(destroy) 않는다. 다른 경로(LinkRouter·check)는 지우는데 여기만 빠짐(최선 노력 규칙). | `dispose` 에서 연결에 쓰지 않은 카드의 `token.destroy()`(연결 중이면 connect 가 끝난 뒤). || 고침 fc31ee0: I3 `dispose` 에서 카드 토큰 0으로(연결 중이면 끝난 뒤), 찍기 화면 바로 연결 뒤에도. 시험 `confirm_not_now_destroys_token`, `confirm_destroys_token_only_after_connect_finishes` |

## 고침 결과 (②' 고침, 커밋 fc31ee0)

- 중간 2건·낮음 9건 모두 처리: 코드로 고침 10건, 문서로 한계를 적음 1건(3번 — 암호 구조상 서버로 막을 수 없어 받아들임). 보류 0건.
- 새 시험 15개(app `flutter test` 318 → 333 통과, 8개 건너뜀은 e2e).
- CI 결제 문제로 CI 대신 로컬에서 CI 와 같은 검사를 모두 통과: app(`flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` 333 통과), server(`gofmt -l` 없음, `go vet`, `go test -race ./...` 통과), e2e(서버를 `-config app/test/e2e/server-config.json -web-dir web` 로 띄우고 `flutter test test/e2e` 8개 통과), web(`node --test web/test/*.test.mjs` 7개 통과).
- 네이티브 변경(build.gradle.kts 소문자 호스트, AndroidManifest `android:path`)과 CI android-build 검사 변경은 이 환경에서 빌드할 수 없어 USER_TODO 8절 "CI 복구 후 확인"에 적었다.

## 공격 시험 결과 (문제 없음으로 확인한 것)

- **위조·변조 카드**: 카드 서명·길이·ver·kind·ttl·이름 정규형을 `parseCard` 가 모두 검사(S2, 이번 변경 없음). 주소 변형 17가지(A4): 대문자 스킴·호스트, `:443`, `/contact/i#`(슬래시 없음), 쿼리, 앞뒤 공백, `#` 뒤 덧붙임, `=` 패딩, 비슷한 도메인(`contact.example.evil`), http, 표준 base64(`+/`), `miecontact://i/?c=`, 뒤 `&x=1` — 원문 그대로의 https 링크와 `miecontact://i?c=` 두 가지만 `CardFresh`, 나머지 모두 거부. 링크는 `Uri` 로 바꾸지 않고 원문 문자열로 받음(`getInitialLinkString`/`stringLinkStream`).
- **같은 초대 두 번**: 서버 claim 1회(e2e `invite_claim_second_person_fails`), 앱 쪽 두 번째 hello 는 `opk_used` 로 버리고 ack(단위 `opk_single_use_second_hello_dropped`). claim 우회는 3번 문제.
- **남의 ID 사칭 hello**: `sender_id = SHA-256(sender_sign_pub)[0:16]` 확인과 `hello_sig`(보낸 이 서명 열쇠 필요)로 막힘(`receivePrekey`). 같은 sign_pub 다른 dh_pub 은 `identityMismatch` 로 버림, I 쪽 판정도 `CardInvalid`.
- **자기 카드**: 판정에서 `CardOwn`(아무것도 보내지 않음), 받는 쪽도 `self` 로 버림(단위 `own_hello_dropped`).
- **동시에 서로 찍기·재연결**: 받는 쪽 `classifyHello` → 동시 연결은 두 세션 유지 + 시작자 ID 작은 쪽 카드 ttl 로 방 시간 맞춤(받는 쪽·시작하는 쪽 `extra` 모두 같은 트랜잭션), 재연결은 옛 세션 받기 전용·방 ttl = hello ttl·ep 0·토큰·이름 갱신. 코드와 PROTOCOL 7장 규칙이 일치함을 읽어 확인, 단위 시험 `simultaneous_scan_tiebreak`·`simultaneous_scan_room_ttl_agrees`·`known_identity_rehello_replaces_session` 통과.
- **too_early 무한 반복**: 한 가져오기 안의 다시 처리는 새 세션 하나당 모아 둔 목록을 한 번씩만 돎(다시 처리 중에는 목록에 더하지 않음) — 무한 반복 없음. 가져오기는 `after` 커서로 넘어가 남긴 봉투 때문에 같은 가져오기가 되풀이되지 않음. 다만 가져오기 사이의 지속은 2번 문제.
- **웹 페이지 XSS·CSP·카드 글자 주입**: 이름은 `textContent`/`createTextNode` 로만 들어감, innerHTML 등 없음(시험 있음). 카드 b64u 는 정규식·길이 검사 뒤 정규형만 풂(남는 비트·`len%4==1` 거부), `TextDecoder(fatal)`, 제어·방향 바꿈 제거, 40 코드 포인트 자름. "앱 열기" href 에는 검사를 통과한 b64u 원문만 → `javascript:`·따옴표 주입 불가. 메타 CSP `default-src 'none'`·인라인 없음·외부 자원 없음, 서버 응답 CSP 헤더에 `frame-ancestors 'none'`.
- **`-web-dir` 경로 조작과 /v1·/healthz 누수**(실제 서버, `--path-as-is`): `..`·`%2e%2e`·`%2f`·`%00`·`//`·`/./`·`;x`·끝 `/`·대소문자 변형 → 모두 JSON 404. 숨김 파일·`.gitkeep`·`.svg`·`.md`·폴더 목록(`/contact/`·`/.well-known/`)·폴더 밖을 가리키는 링크·마지막 항목 링크 → 404. web 폴더에 `v1/devices`·`healthz` 파일을 둬도 `/v1/devices` 는 API(405), `/healthz` 는 `ok`, `/v1`·`/v1/`·`/v1/nope`·`/healthz/` 는 JSON 404. 절대 주소 요청 줄 400, POST·OPTIONS 405 JSON(`Allow: GET, HEAD`), HEAD 됨. HTML 응답 헤더: CSP·`no-store`·`nosniff`·`no-referrer`. AASA·assetlinks 는 `application/json`, 리디렉트 없음.
- **ML Kit 통계 차단 방법**: mobile_scanner 7.5.1 기본은 번들 ML Kit(`com.google.mlkit:barcode-scanning:17.3.0`, unbundled 아님 확인). 매니페스트는 datatransport 의 `TransportBackendDiscovery` 에서 `backend:…cct.CctBackendFactory` 메타데이터만 지운다 — 보낼 통로가 없으면 datatransport 업로더가 그 묶음을 버리는 구조로 알려져 있어 방향은 맞다. 다만 Google 내부 구현에 기대는 비공식 방법이고, 이 환경에서는 Maven(dl.google.com)에 닿지 못해 AAR 매니페스트의 정확한 이름·동작을 직접 확인하지 못했다. CI 는 합쳐진 매니페스트 문자열만 본다. 실기기 통신 확인이 USER_TODO 3절에 이미 있어 문제로 올리지 않음.
- **카메라 권한 거부**: `permissionDenied` → 미리보기를 없애고 "설정에서 카메라를 허용해 주세요" 한 줄(위젯 시험 있음). 그 밖 오류는 8번.
- **Android 네이티브(읽어 검토)**: CAMERA + `uses-feature required=false`, 앱 링크 intent-filter(autoVerify, https, `${contactLinkHost}`, pathPrefix), `miecontact` 스킴(host `i`, autoVerify 없음 — 맞음), `flutter_deeplinking_enabled=false`, ML Kit 메타데이터 제거(`tools:node`). 새로 노출되는 컴포넌트는 MainActivity 의 VIEW 필터뿐이고, 링크로 온 카드는 종류와 상관없이 I3 확인을 거치므로 다른 앱이 보낸 intent 로 몰래 연결되지 않음. gradle 의 dart-defines 해석(Base64·첫 `=` 기준)은 맞음. 4·5번 외 문제 없음.
- **iOS 네이티브(읽어 검토)**: entitlements `applinks:$(CONTACT_LINK_HOST)` 가 Debug·Release·Profile 세 설정에 연결(Profile 은 Release.xcconfig 사용 → include 됨), `FlutterDeepLinkingEnabled=NO`, `CFBundleURLTypes miecontact`, 카메라 문구 Info.plist(영어 기본) + en/ko InfoPlist.strings, knownRegions 에 ko. mobile_scanner iOS 최소 12.0 ≤ 앱 15.0.
- **디자인**: 화면 4(제목·부제·둥근 점·둥근 눈 QR·이름·강조 버튼 하나·글자 버튼), I2(초대 칩·제목·부제·"다음"), I3(검정/회색 원·가는 선·제목·회색 두 줄·"연결하기"/"나중에"), I4(뒤로·이름·작은 회색 시간·오른쪽 링·가운데 두 줄)가 디자인과 같은 배치·글자(영·한). 차이는 모두 (제안)으로 USER_TODO 에 있음: I1 강조 버튼 "Coming soon"(비활성), QR 카드일 때 I1 의 "24시간" 안내 숨김, 화면 4 영어 문구, 찍기 화면. 큰 글자·작은 화면 96가지 넘침 0.
- **개인정보**: 새 코드에 로그 출력 없음(`print`·`debugPrint` 없음), `toString` 이 카드·링크를 숨김, 서버 정적 처리기는 로그를 쓰지 않음. 링크는 메모리에만 하나.

## 검정에 쓴 것 (커밋 안 함)
- `/tmp/s5v/repo/app/test/attack/s5_attack_test.dart`(A1~A5), `s5_screens_shot_test.dart`(화면 그림·넘침), 서버 공격은 실제 바이너리 + curl.
