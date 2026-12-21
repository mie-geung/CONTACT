# S0 최종 검정 (PR #1, 브랜치 `s0-foundation`)

**판정: 통과** — 머지한다.

- 대상 커밋: 949bce4 (이 보고서 커밋 바로 앞), 명세 `docs/stages/S0.md`, 넓은 검정 `docs/verification/reports/S0-wide.md`.
- 앞 작업자들의 설명을 믿지 않고 아래를 직접 다시 확인했다.

## (a) S0.md 완료 기준
| 기준 | 결과 |
|---|---|
| 로컬 app 검사(format·analyze·test) | 통과 — format 0 변경, analyze 문제 없음, `flutter test` 27개 통과 |
| 로컬 server 검사(gofmt·vet·race test) | 통과 — `go version` go1.27.5, gofmt 빈 출력, vet 통과, `go test -race -count=1` 3개 패키지 통과 |
| CI changes·server·app·android-build·ios-build·ci-ok 초록 | 949bce4에서 6개 모두 success |
| server 작업 로그 `go version` | `go version go1.27.5 linux/amd64` (setup-go 1.26.0 → toolchain 자동 전환), govulncheck "No vulnerabilities found." |
| `web/README.md`에 호스팅 A·B | 있음(A GitHub Pages, B `-web-dir` — 구현은 S5) |
| 번들 ID·applicationId·namespace | `app.mie.contact`(iOS Runner 3곳, Android namespace·applicationId), iOS 최소 15.0(3곳), minSdk 24 |

명세의 파일 목록·테스트 이름(TestHealthz·TestServerTimeouts·TestRunShutdown·TestRunBadFlag, tokens/widgets/app_smoke/l10n 테스트, integration_test)이 모두 있다. pubspec 의존성은 `flutter_localizations`·`intl`·`provider`만, sdk `^3.9.2`, l10n.yaml·analysis_options 규칙 명세대로. Android 백업 끔(`allowBackup`·`fullBackupContent`·data_extraction_rules 두 영역 모두 제외), iOS `CFBundleDisplayName` CONTACT·`CFBundleLocalizations` en·ko.

## (b) 넓은 검정 높음·중간 처리 확인
- 높음 0개.
- 중간 1번(CI concurrency): `.github/workflows/ci.yaml`의 그룹이 `ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}`로 바뀌어 main push·수동 실행은 실행마다 다른 그룹 → 앞 커밋 검사가 취소되지 않음. 코드로 확인.
- 낮음 고침도 표본 확인: 2번 `rejectUncleanPath`(`//healthz`→404 JSON, 서버를 직접 띄워 확인), 4번 `shutdownServer`의 `srv.Close()`, 5번 Listen 실패 종료 코드 1, 9번 iPhone 세로만, 10번 values-night 흰 바탕, 12(a) `.gitignore` 세 줄. 보류 3건(7·11a·12b)의 이유는 타당하다.

## (c) 직접 실행 확인 (/tmp, 커밋 안 함)
서버를 빌드해 띄움: `/healthz` 200 `ok`, `//healthz`·`/healthz/`·모르는 주소 404, POST 405 + `Allow: GET, HEAD`, HEAD 200. 모든 응답에 `X-Contact-Now`·`Cache-Control: no-store`·`nosniff`·`no-referrer`. SIGTERM → "종료" 후 정상 종료. 로그에는 주소만(경로·IP 없음). `-addr bad` → 종료 코드 2.

## (d) CI
949bce4: changes·server·app·android-build·ios-build·ci-ok 모두 success. 이 보고서 커밋의 CI도 초록을 확인한 뒤 머지한다.

## (e) 비밀·개인정보·디버그 코드
차이 전체에서 열쇠·토큰·비밀번호·`print`/`debugPrint` 없음. 남은 `TODO`는 `flutter create` 기본 release 서명 줄 하나(보류 11a, S12). `.gitignore`가 DB·열쇠·인증서·`server/secrets/`를 막는다.

## (f) 사용자 확정 사항
(확정) 항목(영어 기본+한국어, v2 깔끔한 디자인, Go+SQLite) 어긋남 없음. 새 결정(세로 고정, 로고 크기 등)은 (제안)으로 표시되고 `docs/USER_TODO.md` 확인 목록에 들어 있다. 시작 화면 회색 글자 대비는 디자인 그대로 두고 USER_TODO에 확인 요청.

## 새로 찾은 문제
높음·중간 없음.

## 다음 단계 참고
- S2/S4: release 매니페스트 INTERNET 권한(S4 명세에 반영됨).
- S5: `-web-dir`를 켤 때 `rejectUncleanPath`·`/v1/`·`/healthz`가 정적 처리기로 새지 않는지 시험.
- S6·S9: 경로별 Read/WriteTimeout, WebSocket `RegisterOnShutdown`.
