# 앱 이름 바꾸기(CONTACT → CONNECT) 최종 검정 — PR #19

- 날짜: 2026-12-22 · 역할: ④ 최종 검정 · 브랜치 `rename-connect`
- 판정: **통과** (높음·중간 문제 없음)

## 사용자 결정(확정)과 대조

앱 이름 CONNECT, 스토어 이름 "CONNECT: Make it easy", 홈 화면 이름 "CONNECT", 번들 ID `app.mie.connect`.
내부 식별자(암호 라벨 `CONTACT-v1 …`, `X-Contact-…` 헤더, `/contact/…` 웹 경로, `miecontact://`, `CONTACT_*` 빌드 설정, Dart 패키지, `contact-server`)는 일부러 그대로 — 바뀌지 않았음을 확인.

## 확인한 것

| 무엇 | 결과 |
|---|---|
| 화면 글자 arb(영·한) | 앱 이름은 모두 CONNECT(시작 로고, 설정 사용법·맨 아래, 잠금, 신고 메일 제목·머리, 설정 오류). 남은 "contact"는 키 이름(`contactMenu…`)과 설명(description)뿐 |
| Android 이름 | `AndroidManifest.xml` `android:label="CONNECT"`. 알림 글(`strings.xml`)에는 앱 이름이 없음 |
| iOS 이름 | `Info.plist` `CFBundleDisplayName`·`CFBundleName` = CONNECT, Face ID 문구(Info.plist·en/ko `InfoPlist.strings`) CONNECT |
| 웹 페이지 | 초대·개인정보·지원 페이지 제목·로고·본문 CONNECT. "Contact"/"Contact us" 제목은 영어 낱말(연락처)이라 그대로가 맞음 |
| 번들 ID | Android `namespace`·`applicationId`, Kotlin 폴더 `kotlin/app/mie/connect` 와 세 파일의 `package` 선언, iOS `PRODUCT_BUNDLE_IDENTIFIER` 앱 3곳(Debug·Release·Profile)·시험 3곳, `CFBundleURLName` |
| 메서드 채널 | `app.mie.connect/push`(Dart·Kotlin·Swift), `/backup_exclusion`(Dart·Swift), `/screen_guard`·`/screen_guard/events`(Dart·Swift) — 양쪽 같음 |
| 앱 링크 | AASA `TEAMID.app.mie.connect`(경로 `/contact/i/*` 그대로), assetlinks `app.mie.connect`, 초대 페이지 intent `package=app.mie.connect`(scheme `miecontact` 그대로), 매니페스트 링크 경로 `/contact/i/` 그대로 |
| 서버 | `RecommendedTopic = "app.mie.connect"`, 설정 오류 문구 예시, 배포 안내 `apns_topic` |
| CI·릴리스 검사 | 합쳐진 매니페스트 검사 `app.mie.connect.PushService`. 릴리스 값 검사(`CONTACT_SERVER`·`CONTACT_SUPPORT_EMAIL`)는 내부 이름이라 그대로 |
| 코드 전체 검색 | `app.mie.contact`·`app/mie/contact` 는 지난 단계 문서(`docs/stages/S*.md`, 옛 검정 보고서)에만 남음 — 그때의 기록이라 그대로 둠 |
| 시험 | 바뀐 시험은 기대값 글자·경로만 CONTACT→CONNECT 로 바꿈. 지운 시험·약해진 조건 없음 |
| 비밀·개인정보·디버그 코드 | 없음(지문은 자리표시자 0, Team ID 는 `TEAMID`) |
| 문서 | PLAN 0.1·PROTOCOL 머리·release 9절·USER_TODO 1번·README·CLAUDE.md 가 결정과 맞음. Firebase·Apple 등록 안내도 `app.mie.connect` |

## 로컬 검사(직접 다시 돌림)

- app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 changed, `flutter analyze` 문제 없음, `flutter test` 777 통과(27 건너뜀 = 실제 서버가 필요한 e2e).
- e2e: 실제 Go 서버(`-web-dir web` 포함, CI 와 같은 명령)로 `flutter test test/e2e` 27 통과. 서버가 내보내는 assetlinks 에 `app.mie.connect` 확인.
- server: `gofmt -l .` 빈 결과, `go vet ./...`, `go test -race ./...` 모두 통과.
- web: `node --test web/test/*.test.mjs` 11 통과.

## CI

- `8a13089`(바꾸기 커밋): server·web·app·e2e·android-build·ios-build·ci-ok 모두 성공.
- 이 보고서 커밋의 결과는 머지 전에 확인한다.

## 낮음(고치지 않음, 참고)

- `app/pubspec.yaml` 의 `description` 에 "CONTACT" — 화면·스토어에 나오지 않는 내부 설명이라 그대로 둠.
