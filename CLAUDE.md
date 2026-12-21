# CONTACT 저장소 규칙 (사람과 AI 작업자 공통)

- 이 앱은 MIE(Make It Easy) 브랜드의 시간 제한 메시지 앱 CONTACT(가칭)다. 계획: `docs/PLAN.md`, 진행 방식: `docs/PROCESS.md`.
- 구조: `app/`(Flutter, app.mie.contact), `server/`(Go + SQLite 우체통 서버).
- 주석·문서·커밋 메시지는 한국어로, 개발을 모르는 사람도 이해하게 쓴다. 화면 글자는 `app/lib/src/l10n/app_en.arb`(기본)·`app_ko.arb`에만 둔다.
- 약속: 정한 시간이 지나면 앱·서버·알림·파일 어디에도 흔적이 없어야 한다. 서버는 이름·전화번호·연락 관계·접속 로그를 저장하지 않는다. 내용·열쇠를 로그에 찍지 않는다.
- 암호 원시 연산을 직접 구현하지 않는다(`cryptography` 패키지, Go 표준·x/crypto만).
- 디자인: Figma v2 스타일(흰 바탕, #2C2C2C, 회색만, 장식 없음, 강조 버튼 하나, 요청은 작은 한 줄). 디자인에 없는 기능을 넣지 않는다.
- Figma AI 기능·크레딧을 쓰는 도구는 절대 쓰지 않는다.
- PR 전에 반드시: `cd app && dart format --set-exit-if-changed lib test integration_test && flutter analyze && flutter test`, `cd server && gofmt -l . && go vet ./... && go test -race ./...`.
- 시간은 항상 주입 가능한 Clock으로 다뤄 테스트한다.
