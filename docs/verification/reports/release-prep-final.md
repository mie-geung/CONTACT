# PR #20 (release-prep) 최종 검정 (④)

날짜: 2026-12-22. 기준: `origin/main`(b29f563)과 `release-prep` 의 차이. 앞 작업자와 따로 다시 확인했다.

## 판정: 통과 (CI 모든 작업이 초록일 때만 머지)

새로 찾은 높음·중간 문제 없음. 아래 "고친 것"은 이 검정에서 바로 고쳤다.

## 확인한 것

| 항목 | 결과 |
|---|---|
| 옛 USER_TODO 항목이 빠지지 않았나 | 옛 1~6절의 모든 ☐/☑ 항목을 새 0~4절에서 하나씩 찾음 — 빠진 것 없음. 옛 2절(계정) → 2.1(Apple·도메인·브랜치 보호·Dependabot)·3.1(Firebase·Play·FCM 토큰), 옛 3절(배포) → 2.2(+알림·앱 링크는 iPhone 몫)·3.2(FCM·assetlinks·Play 주소), 옛 4절(실기기) → 2.3·3.3(ML Kit 통계·R8·모두 지우기 뒤 알림 Android 는 3.3), 옛 5절(출시·외부 보안 점검) → 2.4·3.4, 옛 6절 → 4절. 1.1절 1~18 번호 그대로, 1.2·1.3 그대로. "iPad 화면 나누기" 확인은 iPhone 전용에 맞춰 "iPad 호환 모드"로 바뀜(의도된 변경). |
| 개인 값이 섞이지 않았나 | 차이 전체에서 메일 주소(예시 `support@example.com`·`hello@example.com` 뿐), 진짜 도메인·서브도메인 이름, Apple Team ID(10자), IP 를 찾음 — 없음. 단, 옛 PI_GUIDE 8.3 의 다른 서브도메인 이름 두 개(실제 이름)는 지웠다(아래). |
| PI_GUIDE 명령 | `--overwrite-dns`/`-f` 를 쓰는 명령 없음(쓰지 말라는 경고만). `tunnel create`/`route dns` 는 새 이름 `connect-pi` 와 새 서브도메인 하나에만, 이미 있으면 멈추라고 안내. `delete`/`cleanup` 명령 없음. 고장 때 지우는 것은 대시보드에서 "옛 connect-pi 하나·CNAME 하나만". 서비스 파일·journald 설정은 `server/deploy/` 파일 그대로 복사(`contact-server.service`, `journald-contact.conf` 와 같은 두 줄), `systemd-time-wait-sync` 켬은 서비스 파일 주석과 맞음. `config.example.json` 에 `sed '1a'`·디스크 한도 `sed` 를 실제로 해 보니 올바른 JSON(`web_dir` 은 `config.go` 의 이름과 같음). 터널 설정 YAML 모양 확인. `main.buildTime` 변수 있음, `/healthz` 는 `ok`, AASA 의 `TEAMID` 는 한 번, privacy·support 의 예시 메일은 `g` 로 모두 바뀜. cloudflared 저장소 키 주소·keyring 경로는 pkg.cloudflare.com 과 같음. cert.pem 은 설치 뒤 Pi 에서 지움. |
| 수출 규정 근거 | Apple "Export compliance documentation for encryption" 표: 운영체제 밖 표준 알고리즘 → 프랑스 신고서뿐, 그것도 프랑스 App Store 배포 때만. "Complying with Encryption Export Regulations": 서류 요구에서 면제되는 암호만 쓰면 `NO`. 두 문서를 다시 읽어 release.md 4.1 의 인용·결론(프랑스 뺌 → false, 프랑스 더할 때 true + 코드)이 맞음. 연말 자체 분류 보고 가능성도 문서대로 적혀 있음. |
| iPhone 전용 | `project.pbxproj` 의 세 곳(Debug·Release·Profile) 모두 `TARGETED_DEVICE_FAMILY = 1`, `"1,2"` 없음, `UISupportedInterfaceOrientations~ipad` 지움, `platform_config_test.dart` 가 지킴. 문서(USER_TODO 22번·release.md 4절·device_checklist 6절·proposed_ui·main.dart 주석)가 모두 같은 말. iOS 빌드는 CI `ios-build` 로 확인. |
| `later` 지움 | arb 두 파일과 생성 파일에서 지움, 코드에서 쓰는 곳 없음(`flutter analyze` 통과), `gen-l10n` 을 다시 돌려도 바뀌는 것 없음. |
| TestWSCoalesce 고침 | 재기 시작을 첫 보내기 전으로 옮김. 서버는 첫 알림 뒤 묶음 시간(500ms)을 세므로 두 번째 알림은 이 시각에서 500ms 보다 일찍 올 수 없다 → 아래 한계(400ms) 검사는 여전히 맞다. 묶음이 깨지면 세 번째 알림이 오므로 `expectNoMsg(800ms)` 가 잡는다 — 시험의 뜻은 그대로. `-race -count=5` 통과. |

## 고친 것 (이 검정)
1. **PI_GUIDE 8.3 Bot Fight Mode 설명(요청 항목)**: 켜져 있는지 보는 곳(Security → Settings → Bot traffic, 옛 화면 Security → Bots), 실제로 막힌 요청 보는 곳(Security → Analytics → Events), API·실시간 연결이 막힐 수 있는 까닭, **도메인 전체 설정**이라 끄면 다른 서브도메인 서버에도 꺼진다는 점, **무료 요금제에서는 이 서브도메인만 뺄 방법이 없다**(WAF Skip·Allow·Bypass, Page Rules 효과 없음, Configuration Rules 에 항목 없음, IP Access 규칙은 쓸 수 없음), 유료(Pro 이상) Super Bot Fight Mode + 호스트 이름 Skip 규칙이 더 안전한 길(터널이면 "Definitely automated" = Allow), 사용자가 고를 네 가지. Cloudflare 문서 주소를 근거로 붙임. USER_TODO 1.1절 23번은 ☐ 그대로(사용자 몫), 고를 길만 더 적음.
2. **PI_GUIDE 8.3 Configuration Rules 값**: "Security Level 을 Essentially Off/Low" → Configuration Rules 의 실제 항목 "I'm Under Attack 끔"(Cloudflare 문서의 설정 이름).
3. **실제 서브도메인 이름 두 개 지움**(PI_GUIDE 8.3 의 다른 서브도메인 예) — 공개 저장소에 진짜 도메인 정보를 남기지 않는 규칙.
4. **server/deploy/README.md 5절**: "이 호스트의 Bot Fight Mode 를 끈다"는 호스트 하나만 끌 수 있는 것처럼 읽혀 틀림 → 도메인 전체 설정이라 PI_GUIDE 8.3 을 보라고 고침.

## 낮음 (기록만)
- 수출 규정 답은 Apple 문서에 맞지만 법적 판단이라 제출 때 사용자가 확인하도록 이미 적혀 있다(USER_TODO 18번·2.4절).
- cloudflared 저장소 줄은 `any main`(Cloudflare 대시보드의 Debian 안내와 같음). pkg.cloudflare.com 은 배포판 이름을 쓴 줄을 보여 주지만 둘 다 동작한다.

## 로컬 검사 (직접 다시 돌림)
- app: `flutter gen-l10n` 뒤 `lib/src/l10n` 변경 없음, `dart format --set-exit-if-changed` 0 changed, `flutter analyze` No issues, `flutter test` 779 통과(27 건너뜀 = 서버가 있어야 하는 e2e).
- server: `gofmt -l .` 비어 있음, `go vet ./...` 통과, `go test -race ./...` 통과, linux/arm64 빌드 통과, `TestWSCoalesce -race -count=5` 통과.
- e2e: 실제 Go 서버(`-web-dir web`, CI 와 같은 옵션)로 `flutter test test/e2e` 27 통과.
- web: `node --test web/test/*.test.mjs` 실패 0.

## CI
이 보고서 커밋의 CI 결과(특히 이 PR 이 iOS 설정을 바꿨으므로 `ios-build`)가 모두 초록일 때만 머지한다. 결과는 머지 커밋·작업 보고에 적는다.
