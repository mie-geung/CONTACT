# S0 넓은 검정 보고 (PR #1, 브랜치 `s0-foundation`)

- 대상: `git diff origin/main...origin/s0-foundation` (커밋 cf74a67), 명세 `docs/stages/S0.md`, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다:
  - 로컬 재실행: `go version` = go1.27.5, `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 3개 패키지 통과. `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` 23개 통과.
  - CI(cf74a67): changes·server·app·android-build·ios-build·ci-ok 모두 success. server 로그에 `go version go1.27.5 linux/amd64`, govulncheck "No vulnerabilities found."
  - 서버를 실제로 띄워 찔러 봄(/tmp, 커밋 안 함): `//healthz`·`/./healthz`·`/healthz/../healthz` → 307, `/%68ealthz` → 200, `/HEALTHZ` → 404, CONNECT·TRACE → 405, 30KB 헤더 → 431, Host 없는 요청 → 400, `OPTIONS *` → 200, 머리글을 끝내지 않는 느린 연결 → 정확히 5초 뒤 끊김, SIGTERM → 즉시 "종료" 후 끝남, stdout/stderr에 요청 경로·IP 없음.
  - 앱 임시 테스트(/tmp 성격, 실행 뒤 지움): 320×568 화면 + 글자 크기 1·2·3배에서 시작 화면 넘침 없음. 접근성 지침 검사로 아래 4·5번 확인.
  - 글꼴 5개 파일이 DAY 저장소 것과 바이트까지 같음(`cmp`). 디자인 스크린샷 `contact-v2-1-시작-연결.png` 화면 1과 배치 비교.
  - 번들 ID·applicationId·namespace = `app.mie.contact`, iOS 최소 15.0(3곳), `CFBundleDisplayName` CONTACT, `CFBundleLocalizations` en·ko, Android `allowBackup=false`·`fullBackupContent=false`·`dataExtractionRules`(클라우드·기기 이전 9개 영역 모두 제외) 확인.

## 확인한 부분과 관점 수

이번 PR이 건드린 부분 6개 × 120 = **720개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A13 서버 설정·시작·종료·배포 파일 | run.go·router·health | 52 | 68 |
| A18 앱 사라지기 엔진·Clock | app·server Clock | 30 | 90 |
| A20 앱 처음 켜기 화면 | 시작 화면 | 40 | 80 |
| A29 앱 언어·디자인 값 | arb·tokens·theme·위젯 | 45 | 75 |
| A30 CI·빌드·의존성·문서 | ci.yaml·.gitignore·Android/iOS 설정·pubspec | 60 | 60 |
| A08 서버 초대 웹 페이지·정적 페이지 | web/ 골격·README(코드 없음) | 15 | 105 |
| **합계** | | **242** | **478** |

해당 없음의 대부분은 S0에 아직 없는 것(암호 Q021~Q030, 서명·재전송 Q003~Q010, DB Q011·Q081·Q086, 사진·알림·WebSocket 등)이다. 다른 부분(A01~A07, A09~A12, A14~A17, A19, A21~A28)은 이번 변경이 영향을 주지 않아 보지 않았다(코드가 아직 없음).

## 문제 목록

심각도: 높음 0 · 중간 1 · 낮음 11

처리(②' 고침): 중간 1개 고침, 낮음 11개 중 9개 고침(11·12번은 (a)/(b) 중 한쪽 고침), 보류 3건 — 7번(사용자 디자인), 11(a)(릴리스 서명은 S12), 12(b)(새 메이저 태그 없음).

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 결과 |
|---|---|---|---|---|---|---|
| 1 | A30-Q120, A30-Q118 | 중간 | .github/workflows/ci.yaml:18-20 | main push에 `cancel-in-progress: false`를 줬지만 그룹이 `ci-${{ github.ref }}` 하나라서, GitHub 규칙(한 그룹에 "돌고 있는 것 1개 + 기다리는 것 1개")에 따라 main에 머지가 잇달아 들어오면 **기다리던 앞 커밋의 실행은 취소된다**. 주석·명세의 "main에 들어간 커밋은 하나하나 끝까지 검사"가 지켜지지 않고, 그 커밋은 "cancelled"로 남아 어느 커밋에서 깨졌는지 숨을 수 있다. 이 저장소는 단계별 머지가 자동으로 이어지므로 실제로 일어날 수 있다. | main(그리고 수동 실행)은 커밋마다 다른 그룹을 쓰게 한다. 예: `group: ci-${{ github.event_name == 'pull_request' && github.ref \|\| github.sha }}` (또는 `github.run_id`). PR은 지금처럼 같은 ref끼리 취소. 주석도 같이 고친다. | 고침 67352d7: `group: ci-${{ github.event_name == 'pull_request' && github.ref \|\| github.run_id }}`, 주석 고침 |
| 2 | A13-Q043, A13-Q044 | 낮음 | server/internal/api/router.go:31-47 | 경로 정리 리디렉트: `//healthz`, `/./healthz` 같은 주소에 Go ServeMux가 307 + `text/html` 본문(`<a href=...>`)을 보낸다. PROTOCOL 3.1 "서버는 HTML을 내보내지 않는다", "오류는 `{"error":...}`"와 다르다. 나중에 `/v1/`(서명 경로)에서도 같은 리디렉트가 생긴다. 공통 헤더는 붙어 있어 위험은 작다. | 라우터 앞에서 `r.URL.Path`가 `path.Clean` 결과와 다르거나 `//`를 담으면 404 `not_found`로 끝내는 작은 미들웨어를 둔다(리디렉트 안 함). 테스트에 `//healthz`→404 추가. | 고침 67352d7: `rejectUncleanPath` 미들웨어(404 JSON, 끝 `/` 하나 허용). 테스트 `TestUncleanPathIs404JSON`·`TestIsCleanPath` |
| 3 | A13-Q043 | 낮음 | server/cmd/contact-server/run.go:77-88 | net/http가 처리 함수까지 오기 전에 직접 보내는 응답(400 Host 없음, 431 머리글 너무 큼, `OPTIONS *` 200)에는 `X-Contact-Now`·`Cache-Control` 등 공통 헤더가 없다. 명세 "모든 응답"과 글자 그대로는 다르다. Go 구조상 막기 어려움. | 고치기보다 PROTOCOL 3.1/주석에 "Go가 직접 거절하는 잘못된 요청(400·431)은 예외"라고 적는다. 참고: `MaxHeaderBytes` 16KiB에 Go가 4KiB 여유를 더해 실제 한도는 약 20KiB(20,000바이트 헤더는 200, 30,000은 431) — 주석에 적어 두면 좋다. | 고침(문서) 67352d7: PROTOCOL 3.1에 예외(400·431·`OPTIONS *`)와 실제 한도 약 20KiB 적음, run.go `MaxHeaderBytes` 주석(다음 커밋) |
| 4 | A13-Q048 | 낮음 | server/cmd/contact-server/run.go:134-138 | `Shutdown`이 10초 안에 못 끝나면(느린 요청이 남음) 오류만 돌려주고 남은 연결을 강제로 닫지 않는다. 지금은 프로세스가 곧 끝나서 실제 피해는 없지만, S9 WebSocket(가로챈 연결은 Shutdown이 기다리지 않음)부터는 `RegisterOnShutdown`·`Close`가 필요하다. | 시간 초과 시 `srv.Close()`를 부르고 오류를 돌려준다. S9에서 `srv.RegisterOnShutdown`으로 WebSocket 닫기를 잊지 않도록 주석 남김. | 고침 67352d7: `shutdownServer` — 기한 초과 시 `srv.Close()` + 오류, S9 `RegisterOnShutdown` 주석. 테스트 `TestShutdownServerForceCloses` |
| 5 | A13-Q119 | 낮음 | server/cmd/contact-server/run.go:113 | 포트가 이미 쓰이는 등 `net.Listen` 실패를 `errUsage`(종료 코드 2, "잘못된 사용")로 감싼다. 플래그는 맞는데 환경 문제인 경우라 종료 코드 뜻이 헷갈린다(systemd 재시작 정책을 코드로 나눌 때). 명세의 "0이 아닌 종료 코드"는 충족. | Listen 실패는 일반 오류(1)로 두거나, 그대로 두되 `exitCode` 주석에 "주소를 쓸 수 없음도 2"라고 적는다. | 고침 67352d7: Listen 실패는 일반 오류(종료 코드 1), `exitCode` 주석. `TestRunAddrInUse`가 1을 확인 |
| 6 | A29-Q103 | 낮음 | app/lib/src/ui/widgets/text_button_plain.dart:31 | 글자 버튼 최소 높이 44. iOS 44pt는 맞지만 Android 권장 48dp(`androidTapTargetGuideline`)에 못 미친다(직접 테스트로 확인). 관점 기준(44pt 이상)은 충족. | `minHeight: 48`로 올리거나(디자인 간격 확인 필요), 그대로 두면 "보류: 디자인 간격 우선"으로 적는다. | 고침 67352d7: 최소 48×48(`minHeight`·`minWidth`). 테스트가 `androidTapTargetGuideline`·`iOSTapTargetGuideline` 확인 |
| 7 | A20-Q103, A29-Q103 | 낮음 | app/lib/src/features/onboarding/splash_screen.dart:56 | "Make talk easy"(11pt, #ADADAD)의 대비가 2.24:1로 WCAG 4.5:1에 못 미친다(`textContrastGuideline`으로 확인). 디자인 그대로라 사용자 확정 디자인과 부딪힌다. | 고치지 말고 "보류: Figma v2 그대로(사용자 디자인)"로 기록, `docs/USER_TODO.md` 확인 목록에 "작은 회색 글자 대비" 한 줄 추가를 제안. | 보류: Figma v2 디자인 그대로(사용자 확정 디자인). 67352d7에서 `docs/USER_TODO.md` 확인 목록에 추가 |
| 8 | A20-Q113, A29-Q098 | 낮음 | app/test/app_smoke_test.dart:11-34 | "영어·한국어 각각" 시험이지만 시작 화면 두 글자가 두 언어에서 똑같아, 한국어 arb가 실제로 실렸는지는 `Localizations.localeOf`만으로 본다. 한국어 번역 연결이 깨져도 잡지 못한다. | 같은 시험에서 `AppLocalizations.of(ctx).getStarted`가 en "Get started" / ko "시작하기"인지 함께 확인한다. | 고침 67352d7: `AppLocalizations.of(ctx).getStarted`가 en "Get started" / ko "시작하기"인지 확인 |
| 9 | A30-Q111, A30-Q087 | 낮음 | app/ios/Runner/Info.plist:61-73 | iPhone에서 가로 화면(LandscapeLeft/Right)이 켜져 있다. 디자인은 세로 화면뿐이고, 가로에서 시작 화면 아래 안내 한 줄·이후 화면 배치가 검증되지 않는다. Android도 회전 제한 없음. | 디자인 의도대로 세로만 허용(iOS `UISupportedInterfaceOrientations`에 Portrait만, Android `screenOrientation` 또는 `SystemChrome.setPreferredOrientations`)을 (제안)으로 결정. | 고침 67352d7: (제안) 세로만 — iPhone `UISupportedInterfaceOrientations` Portrait만, `SystemChrome.setPreferredOrientations([portraitUp])`(Android 포함). iPad는 멀티태스킹 규칙상 그대로. USER_TODO 확인 항목. 테스트 `platform_config_test.dart` |
| 10 | A20-Q087, A30-Q087 | 낮음 | app/android/app/src/main/res/values-night/styles.xml:15 | 기기가 어두운 모드면 `NormalTheme` 창 바탕이 `Theme.Black`의 검정이다. 앱은 밝은 테마 고정이라 키보드·회전 순간에 검은 가장자리가 비칠 수 있다(장식·디자인 어긋남). | values-night의 `NormalTheme`도 흰 바탕(`@android:color/white`)으로 맞춘다. | 고침 67352d7: values-night 두 테마를 `Theme.Light.NoTitleBar`, `NormalTheme` 바탕 `@android:color/white`. 테스트 `platform_config_test.dart` |
| 11 | A30-Q112, A30-Q105 | 낮음 | app/android/app/build.gradle.kts:37, app/android/app/src/main/AndroidManifest.xml:2 | (a) release 빌드가 debug 키로 서명됨(`flutter create` 기본, TODO). (b) `INTERNET` 권한이 debug/profile 매니페스트에만 있고 main에는 없다 → release 앱은 서버(S2~)와 통신할 수 없다. S0에는 통신이 없어 지금은 문제 아님. | (b) 서버 클라이언트가 들어오는 단계(S2/S4)의 명세에 "main 매니페스트에 INTERNET 추가"를 적는다. (a) S12에서 서명 설정. 지금은 보류 가능. | (b) 고침(문서) 67352d7: S4 명세 할 일에 main 매니페스트 INTERNET 추가. (a) 보류: 릴리스 서명은 S12 일(사용자 키 필요) |
| 12 | A30-Q031, A30-Q117 | 낮음 | .gitignore:15-24, .github/workflows/ci.yaml:35 등 | (a) `.gitignore`에 `*.p12`(APNs·iOS 인증서), `*.mobileprovision`, `*.cer`가 없다. (b) `actions/checkout@v4`·`setup-go@v5`가 Node 20 지원 종료 경고를 낸다(지금은 Node 24로 강제 실행되어 통과). | (a) 세 줄 추가. (b) 다음 메이저 태그가 나오면 올리기 — 지금은 보류 가능. | (a) 고침 67352d7: `.gitignore`에 세 줄 추가. (b) 보류: 아직 새 메이저 태그가 없고 지금은 Node 24로 강제 실행되어 통과 — 새 태그가 나오면 올림 |

## 문제 없음으로 확인한 주요 항목 (요약)

- A13-Q035/Q049/Q053: 접속 로그 미들웨어 없음, 시작·종료 로그는 주소만, panic 복구가 IP를 찍지 않음(`ErrAbortHandler`만 다시 던짐 — Go가 조용히 처리). 실제 실행 로그로 확인.
- A13-Q040/Q041: 시간·크기 제한 값이 명세와 같고, 느린 헤더 연결이 5초에 끊김을 실측.
- A13-Q001/Q007: 열린 경로는 `/healthz`(GET·HEAD)뿐, 나머지 404, 다른 방법 405 + `Allow`.
- A13-Q012: 대문자·인코딩·`..` 경로가 다른 처리기로 새지 않음(404 또는 307→/healthz).
- A13-Q048: SIGINT·SIGTERM·컨텍스트 취소 모두 깔끔한 종료, `-addr` 잘못된 값 7가지 0이 아닌 종료 코드, 모든 주소 경고 한 줄.
- A18: 앱·서버 Clock 인터페이스·실제 시계(UTC)·가짜 시계(앞으로만 advance, set으로 되감기 재현, 서버 Fake는 잠금으로 동시 안전). `X-Contact-Now`가 가짜 시계 값과 밀리초까지 같음을 테스트가 확인.
- A29-Q097/Q098: 화면 글자는 arb에만 있고(로고·tagline 포함), en·ko 키·자리표시자 같음, 생성 파일 커밋·CI 검사(`git status --porcelain`).
- A29-Q087/Q090: 색·글자·간격·모양 값이 S0 표와 같고 테스트로 고정, ripple·그림자·tint 끔. 시작 화면이 스크린샷 화면 1과 같은 배치.
- A30-Q120: `ci-ok`가 failure·cancelled를 실패로, skipped를 통과로 처리. 앞 작업이 실패하면 뒤 작업 skipped여도 앞 작업 결과로 실패가 잡힘. govulncheck 판 고정(v1.11.0).
- A30-Q108/Q032: 백업·기기 이전 제외 설정 올바름.
- A30-Q117: 앱 의존성은 `flutter_localizations`·`intl`·`provider`만, Go는 외부 의존성 없음.
- A08: web/ 폴더 배치 고정과 A·B 두 방법이 README에 있음. B의 규칙(os.Root, CSP 등)은 S5에서 구현·검정.

## 다음 단계에 넘길 참고 (문제 아님)

- `ReadTimeout 30s`·`WriteTimeout 60s`는 S6 사진 blob(큰 본문)·S9 WebSocket(가로챈 연결의 기한)에서 경로별로 다시 정해야 한다(`http.ResponseController`로 기한 조정).
- 라우터의 마지막 `mux.Handle("/")`(404)는 S5 `-web-dir`가 켜지면 정적 처리기로 바뀌는 자리다 — 그때 `/v1/`·`/healthz`가 정적 처리기로 새지 않는지 시험할 것.
