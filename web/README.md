# web/ — 정적 웹 페이지

초대 안내·처리방침·지원 페이지와 앱 링크 확인 파일을 두는 곳이다. 내용은 S5(초대 페이지)·S11(처리방침·지원)에서 만든다.

## 폴더 배치 (고정)

이 `web/` 폴더가 그대로 **사이트 루트**다. 아래 두 방법 어느 쪽이든 같은 배치를 쓴다.

| 저장소 안 | 사이트 주소 | 쓰임 |
|---|---|---|
| `web/contact/…` | `/contact/…` | 초대 안내, 처리방침, 지원 |
| `web/.well-known/…` | `/.well-known/…` | iOS `apple-app-site-association`, Android `assetlinks.json` |

앱은 웹 주소를 코드에 박아 두지 않고 빌드 설정 `CONTACT_WEB_BASE`(PROTOCOL 5.2)로 받는다. 그래서 A·B 어느 쪽을 골라도 앱 코드는 같다. 앱 링크 도메인(Android `host`, iOS `applinks:`)도 이 값의 호스트를 따른다(S5).

## 올리는 방법 두 가지 (제안)

이 작업 환경에서는 공개 저장소를 만들 수 없을 수 있어(비공개만 가능) 두 방법을 모두 열어 둔다. 고르는 것은 사용자 몫이다(`docs/USER_TODO.md` 3).

### A. GitHub Pages (기본 계획)

- 공개 저장소 `mie-geung/mie-geung.github.io`에 `web/contact/`를 `/contact/`로, `web/.well-known/`을 루트 `/.well-known/`으로 복사한다.
- 주소: `https://mie-geung.github.io/contact/`
- 장점: 라즈베리파이 서버가 꺼져 있어도 안내 페이지가 보인다.
- 주의: `.well-known` 처럼 점으로 시작하는 폴더가 빠지지 않게 저장소 루트에 빈 `.nojekyll` 파일을 둔다.

### B. Go 서버가 직접 제공 (대안)

- 서버를 `-web-dir <web 폴더 경로>`로 띄우면 `web/`을 정적 파일로 제공한다. 비어 있으면 꺼짐(기본 꺼짐). **구현은 S5에서 한다**(S0에는 없음).
- 주소: 서버 도메인(예: `https://contact.<도메인>/contact/`).
- 장점: 공개 저장소가 필요 없다.
- 지킬 규칙(S5에서 구현·테스트):
  - GET·HEAD만 받는다.
  - 폴더 목록을 보여 주지 않는다.
  - `..`·숨김 파일(`.well-known` 제외)은 거부한다. 심볼릭 링크는 따라가지 않는다(`os.Root` 사용).
  - HTML 응답에 CSP 헤더: `default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`.
  - `.well-known/apple-app-site-association`은 `application/json`으로 보낸다.
  - 접속 로그를 남기지 않는다(API와 같음).
