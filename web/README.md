# web/ — 정적 웹 페이지

초대 안내·처리방침·지원 페이지와 앱 링크 확인 파일을 두는 곳이다. 초대 페이지(`contact/i/`)와 `.well-known` 두 파일은 S5에서, 처리방침·지원(`contact/privacy.html`·`support.html`·`page.css`, 영·한 한 페이지, 스크립트 없음)은 S11a에서 만들었다. 처리방침의 "서버가 저장하는 것" 표는 PROTOCOL 3.3과 같아야 한다(`web/test/pages.test.mjs`가 검사).

- `contact/i/index.html`·`style.css`·`invite.js`(화면)·`card-name.js`(카드에서 이름만 꺼내는 순수 함수).
- 카드는 주소의 `#` 뒤에서만 읽는다(브라우저가 어느 서버에도 보내지 않음). 서명은 검사하지 않는다(표시용).
- 시험: 저장소 루트에서 `node --test web/test/*.test.mjs`(Node 22, CI `web` 작업).
- `.well-known/apple-app-site-association`의 `TEAMID`, `assetlinks.json`의 지문(0으로 채운 자리표시자)은 사용자가 바꾼다(`docs/USER_TODO.md` 2.2·3.2절). 공개 저장소에는 자리표시자 그대로 두고, 진짜 값은 올린 복사본에서만 바꾼다(B 면 `server/deploy/PI_GUIDE.md` 6절). 처리방침·지원의 `support@example.com` 도 같다.

## 폴더 배치 (고정)

이 `web/` 폴더가 그대로 **사이트 루트**다. 아래 두 방법 어느 쪽이든 같은 배치를 쓴다.

| 저장소 안 | 사이트 주소 | 쓰임 |
|---|---|---|
| `web/contact/…` | `/contact/…` | 초대 안내, 처리방침, 지원 |
| `web/.well-known/…` | `/.well-known/…` | iOS `apple-app-site-association`, Android `assetlinks.json` |

앱은 웹 주소를 코드에 박아 두지 않고 빌드 설정 `CONTACT_WEB_BASE`(PROTOCOL 5.2)로 받는다. 그래서 A·B 어느 쪽을 골라도 앱 코드는 같다. 앱 링크 도메인(Android `host`, iOS `applinks:`)도 이 값의 호스트를 따른다(S5).

## 올리는 방법 두 가지 (제안)

이 작업 환경에서는 공개 저장소를 만들 수 없을 수 있어(비공개만 가능) 두 방법을 모두 열어 둔다. 고르는 것은 사용자 몫이다(`docs/USER_TODO.md` 1.1절 3번 — 2026-12-22 (제안): **B 를 권함**. 같은 서브도메인 하나에서 `/.well-known/` 이 루트에 저절로 놓이고, 진짜 메일·Team ID 를 공개 저장소에 올리지 않아도 되기 때문).

### A. GitHub Pages (대안 — S5 계획 확인에서 기본을 B로 바꿈)

- 공개 저장소 `mie-geung/mie-geung.github.io`에 `web/contact/`를 `/contact/`로, `web/.well-known/`을 루트 `/.well-known/`으로 복사한다.
- 주소: `https://mie-geung.github.io/contact/`
- 장점: 라즈베리파이 서버가 꺼져 있어도 안내 페이지가 보인다.
- 주의: `.well-known` 처럼 점으로 시작하는 폴더가 빠지지 않게 저장소 루트에 빈 `.nojekyll` 파일을 둔다.
- 한계: GitHub Pages는 응답 헤더를 바꿀 수 없어 CSP는 HTML 안의 `<meta>`만 쓴다. 메타 CSP에서는 `frame-ancestors`가 무시되므로 남의 페이지가 초대 페이지를 틀(iframe) 안에 넣는 것을 막지 못한다(페이지에 누를 위험한 버튼이 없어 받아들임, 제안). B는 서버가 헤더로 붙인다.
- 앱 빌드: `--dart-define=CONTACT_WEB_BASE=https://mie-geung.github.io/contact`, iOS `CONTACT_LINK_HOST = mie-geung.github.io`.

### B. Go 서버가 직접 제공 (기본, S5에서 구현)

- 서버를 `-web-dir <web 폴더 경로>`(또는 설정 파일 `"web_dir"`)로 띄우면 `web/`을 정적 파일로 제공한다. 비어 있으면 꺼짐. 폴더가 없으면 시작하지 않음(종료 코드 2). 설치 순서는 `server/deploy/README.md` 4절.
- 앱 빌드: `CONTACT_WEB_BASE`를 비워 둔다(= `<CONTACT_SERVER>/contact`). iOS `CONTACT_LINK_HOST`는 서버 호스트.
- 주소: 서버 도메인(예: `https://contact.<도메인>/contact/`).
- 장점: 공개 저장소가 필요 없다.
- 지킬 규칙(S5에서 구현, `server/internal/web` 시험):
  - GET·HEAD만 받는다.
  - 폴더 목록을 보여 주지 않는다.
  - `..`·숨김 파일(`.well-known` 제외)은 거부한다. `os.Root` 로 열어 폴더 밖으로는 나갈 수 없다(밖을 가리키는 링크는 404). 요청한 **마지막 항목**이 심볼릭 링크면 404이지만, 폴더 안을 가리키는 **중간** 폴더 링크는 따라간다 — `web/` 안에 링크를 두지 않는다.
  - HTML 응답에 CSP 헤더: `default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`.
  - `.well-known/apple-app-site-association`은 `application/json`으로 보낸다.
  - 접속 로그를 남기지 않는다(API와 같음).
