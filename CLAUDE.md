# CONNECT(저장소 이름 CONTACT) 저장소 규칙 (사람과 AI 작업자 공통)

- 이 앱은 MIE(Make It Easy) 브랜드의 시간 제한 메시지 앱 CONNECT다(2026-12-22 사용자 결정, 스토어 이름 "CONNECT: Make it easy", 옛 가칭 CONTACT). 저장소·Dart 패키지·암호 라벨 같은 내부 식별자는 CONTACT를 유지한다(`docs/PLAN.md` 0.1절). 계획: `docs/PLAN.md`, 프로토콜(구현 기준): `docs/PROTOCOL.md`, 단계 명세: `docs/stages/Sn.md`, 진행 방식: `docs/PROCESS.md`, 사용자 할 일: `docs/USER_TODO.md`.
- 구조: `app/`(Flutter, app.mie.connect, android·ios만), `server/`(Go + SQLite 우체통 서버, go.mod의 toolchain go1.27.5 — `GOTOOLCHAIN=local` 금지), `web/`(정적 페이지: GitHub Pages 또는 서버 `-web-dir`로 제공).
- 주석·문서·커밋 메시지는 한국어로, 개발을 모르는 사람도 이해하게 쓴다. 화면 글자는 `app/lib/src/l10n/app_en.arb`(기본)·`app_ko.arb`에만 둔다. 예외: OS가 직접 띄우는 글자(알림 문구, 권한 요청 문구 — Android `strings.xml`, iOS `Localizable.strings`·`InfoPlist.strings`).
- 약속: 정한 시간이 지나면 앱·서버·알림·파일 어디에도 흔적이 없어야 한다. 서버는 이름·전화번호·연락 관계·접속 로그를 저장하지 않는다. 내용·열쇠를 로그에 찍지 않는다.
- 암호 원시 연산을 직접 구현하지 않는다(`cryptography` 패키지, Go 표준·x/crypto만).
- 디자인: Figma v2 스타일(흰 바탕, #2C2C2C, 회색만, 장식 없음, 강조 버튼 하나, 요청은 작은 한 줄). 디자인에 없는 기능을 넣지 않는다(PLAN에 있는 꼭 필요한 작은 화면만 v2 스타일로 만들고 (제안) 표시 + `docs/USER_TODO.md` 확인 목록).
- Figma AI 기능·크레딧을 쓰는 도구는 절대 쓰지 않는다.
- PR 전에 반드시: `cd app && dart format --set-exit-if-changed lib test integration_test && flutter analyze && flutter test`, `cd server && gofmt -l . && go vet ./... && go test -race ./...`.
- 시간은 항상 주입 가능한 Clock으로 다뤄 테스트한다.
- 프로토콜을 바꾸는 코드는 같은 PR에서 `docs/PROTOCOL.md`도 고친다.
- 플러그인(비밀 보관·카메라·사진·앱 잠금·알림 채널)은 인터페이스 뒤에 두고 테스트는 가짜로. 두 기기 통신은 `app/test/e2e/`에서 실제 Go 서버로.
