# CONNECT 상세 구현 계획 (옛 가칭 CONTACT)

작성: 2026-12-21 · 계획 확인(①) 반영: 2026-12-21
근거: Drive 「CONTACT 기획서」(1UeDz07o…), 「MIE 컨셉과 기획의도」, Figma `bS8Q4qbzONJ04DAxKakau6` 'C0 디자인 v2' / 'v2 EN' / 초대 흐름 / 시간 변경 요청(작게), 저장소 `mie-geung/DAY`의 방식.

표시 규칙: **(확정)** 사용자가 정한 것 · **(제안)** 이 계획에서 새로 정한 기술 결정(사용자 확인 전) · 나머지는 기획서 그대로.

함께 볼 문서
- `docs/PROTOCOL.md` — 서버 API, 서명, 봉투, 암호 프로토콜, 앱 사이 메시지. **구현의 기준.**
- `docs/stages/S0.md` ~ `S12.md` — 단계별 할 일·테스트·완료 기준.
- `docs/USER_TODO.md` — 사용자 손이 필요한 일.

---

## 0. 목표와 범위

정한 시간이 지나면 어디에도 흔적이 남지 않는 1:1 메시지 앱 v1.

v1 범위
- 가입·전화번호·이메일·비밀번호 없음. 이름 한 칸만 입력. 기기 안에서 만든 열쇠가 신분.
- 친구 연결: QR 코드, 한 번 쓰는 24시간 초대 링크.
- 1:1 대화, 글자와 사진 (확정). 동영상은 v1.1 (확정).
- 사라지는 시간은 대화방마다 하나: 1시간 / 24시간(기본) / 7일, 보낸 때부터 셈 (제안, 기획서 추천안).
- 시간 변경은 줄이든 늘리든 상대 수락 필요, 수락 뒤 보내는 메시지부터 적용 (확정). 요청·수락은 대화 속 작은 한 줄 (확정).
- 안 읽은 메시지도 시간이 지나면 조용히 사라짐, 알림 없음 (확정).
- 휴대폰 분실 시 친구 목록도 사라짐 = 의도한 특성 (확정).
- 캡처 막기: Android 완전 차단, iPhone 캡처 알림·녹화 중 가리기·보안 입력 칸 방식(비공식) 가리기, 앱 전환 미리보기 가리기.
- 내용 없는 알림 ("New message").
- 차단, 신고, 앱 잠금(기본 꺼짐), 설정.
- 영어 기본 + 한국어 (확정). 디자인은 v2의 깔끔한 스타일 (확정).
- 서버: Go + SQLite, 출시도 라즈베리파이 (확정).

v1에서 하지 않는 것: 단체방, 동영상·음성, 통화, 프로필 사진, 검색, 백업, 여러 기기, 연락처 찾기, 광고, 복사·전달·인용.
계획 확인에서 v1에서 뺀 것 (제안): **읽음 표시**(v2 디자인에 없고, 상대가 언제 보는지 알리는 것은 "부담 없는 대화"와 맞지 않으며 정보가 새는 통로가 됨). 사용자 확인 목록에 올림.

### 0.1 이름과 내부 식별자 — 내부 식별자는 CONTACT 유지

- **앱 이름 (확정, 사용자 결정 2026-12-22)**: **CONNECT**. 스토어 이름 **"CONNECT: Make it easy"**(같은 이름의 "Connect …" 앱이 이미 있어 뒤 글을 붙임, 정확히 같은 이름의 앱은 없음), 홈 화면 아래 이름 **"CONNECT"**. 번들 ID·applicationId **`app.mie.connect`**(MIE 규칙 `app.mie.<앱>`, 아직 어디에도 등록 전이라 이번에 바꿈. 출시 뒤에는 바꾸지 않는다).
- **화면에 보이는 이름은 모두 CONNECT**: 시작 화면 로고, 설정 맨 아래, 잠금·신고 문구, Android 앱 이름(`android:label`), iOS `CFBundleDisplayName`·`CFBundleName`·Face ID 문구, 웹 페이지(처리방침·지원·초대), 스토어 글. 바꾼 곳 목록은 `docs/release.md` 9절.
- **내부 식별자는 CONTACT 유지 (제안)**: 사용자에게 보이지 않는 이름은 바꾸지 않는다. 바꿔도 사용자에게 좋은 점은 없고, 서로 맞아야 하는 값이 어긋나 연결·암호·저장이 깨질 위험만 생기기 때문이다.
  - 암호 라벨·HKDF info·서명 문자열(`CONTACT-v1 …`, `CONTACT-v1-auth` 등)과 HTTP 헤더(`X-Contact-…`) — 앱과 서버가 바이트 하나까지 같아야 하는 약속(PROTOCOL).
  - 웹 주소 경로(`/contact/…`, 초대 링크 `/contact/i/`)와 앱 전용 주소(`miecontact://`).
  - 빌드 설정 이름(`CONTACT_SERVER`·`CONTACT_WEB_BASE`·`CONTACT_SUPPORT_EMAIL`·`CONTACT_LINK_HOST`, Gradle `contactFirebase…`·`contactLinkHost`), Dart 패키지 이름(`contact`), 앱 클래스 이름(`ContactApp`).
  - 기기 DB 파일·비밀 보관 키 이름, 서버 프로그램·systemd 서비스 이름(`contact-server`), 서버 폴더(`/etc/contact` 등).
  - 저장소(`mie-geung/CONTACT`)·Drive 문서 이름, 지난 단계 기록(`docs/stages/`, `docs/verification/`)의 옛 이름·옛 번들 ID.
- 번들 ID 를 담은 메서드 채널 이름(`app.mie.connect/push`·`/screen_guard`·`/backup_exclusion`)은 번들 ID 와 함께 바꿨다(Dart·Kotlin·Swift 세 곳이 같아야 하며 시험이 확인).

## 1. 저장소 구조 (제안)

```
CONTACT/
  app/                 Flutter 앱 (app.mie.connect). 플랫폼은 android·ios만
    lib/src/
      core/            시간(Clock), 결과 타입, 로그(내용 없는 로그만)
      crypto/          열쇠, 봉인(seal), X3DH식 시작, Double Ratchet, 봉투·카드 형식, 안전 번호
      data/            기기 DB(sqflite), 저장소(repository), 비밀 보관(SecretStore), 만료 열쇠 통
      net/             서버 API 클라이언트, 요청 서명, 실시간 연결(WebSocket)
      expiry/          사라지기 엔진(시각 검사, 지우기 예약)
      features/        onboarding, chats, pairing, room, photo, timer, settings, safety
      platform/        캡처 막기·알림 토큰·백업 제외 등 네이티브 채널
      l10n/            app_en.arb, app_ko.arb (+ 생성 파일)
      ui/              디자인 값(색·글꼴·간격), 공통 위젯(버튼, 말풍선, 링)
    test/              단위·위젯 테스트, test/e2e/(실제 Go 서버와 두 가상 기기)
    integration_test/  실기기·에뮬레이터용(CI에서는 돌리지 않음)
    assets/fonts/      Inter(OFL)
  server/              Go 우체통 서버 (module github.com/mie-geung/contact/server)
    cmd/contact-server/   main
    internal/{api,store,auth,push,ratelimit,invite,blob,ws,config}/
    deploy/            systemd 유닛, Cloudflare Tunnel 예시, 라즈베리파이 설치 안내
  web/                 정적 웹 페이지(초대 안내, 개인정보 처리방침, 지원, .well-known) — GitHub Pages로 올림
  docs/                PLAN, PROCESS, PROTOCOL, THREAT_MODEL, USER_TODO, stages/, verification/
  .github/workflows/   CI
```

## 2. 핵심 기술 결정 (제안)

자세한 바이트 형식·API는 모두 `docs/PROTOCOL.md`에 있다. 여기에는 "왜"만 적는다.

### 2.1 신분과 열쇠
- 설치할 때 기기에서 **신분 서명 열쇠(Ed25519)** 와 **신분 교환 열쇠(X25519)** 를 따로 만든다(한 열쇠를 두 용도로 바꿔 쓰지 않음).
- 비밀 열쇠는 iOS Keychain(`first_unlock_this_device`, iCloud 동기화 끔) / Android Keystore로 감싼 저장소(`flutter_secure_storage`)에만 둔다. 앱 코드는 `SecretStore` 인터페이스로만 접근해 테스트에서 가짜로 바꾼다.
- **iOS Keychain은 앱을 지워도 남는다.** 그래서 첫 실행 표시(앱 저장소의 작은 파일, 앱 삭제 시 함께 사라짐)가 없으면 Keychain의 CONTACT 항목을 모두 지우고 새로 시작한다 (제안, 계획 확인에서 추가).
- 백업 제외: Android `allowBackup=false` + 데이터 추출 규칙에서 전부 제외, iOS는 DB·사진 폴더에 "백업 제외" 속성. 분실 = 친구 목록 사라짐(확정 특성)과 일치.
- 서버 주소 ID(기기 ID) = 서명 공개 열쇠 SHA-256 앞 16바이트(base64url 22글자). 이름은 서버에 가지 않는다.

### 2.2 서버 인증과 "누가 누구에게"를 숨기기 (계획 확인에서 바뀜)
- 내 우체통을 다루는 요청(등록, 가져오기, 확인 삭제, 사진 받기, 알림 토큰, 초대 만들기, 실시간 연결)은 요청마다 Ed25519 서명(시각 ±5분, 1회용 nonce로 재전송 거부).
- **보내기는 서명하지 않는다.** 대신 받는 사람이 연결할 때 친구에게 준 **배달 토큰**(32바이트, 기기마다 하나)을 낸다. 서버는 토큰의 해시만 갖고 비교한다.
  - 이유: 원래 계획은 "봉인 발신자"인데 보내기에 내 서명을 붙이면 서버가 요청마다 보낸 사람을 알게 되어 봉인이 무의미했다. 서명이 없으면 "모르는 사람이 내 ID로 쓰레기를 보내는" 문제가 생기는데, 배달 토큰이 그것을 막는다(토큰은 친구만 앎).
  - 요청 제한은 보낸 사람 ID 대신 **IP(메모리에서만, 프로세스마다 바뀌는 비밀값으로 해시)** 와 **받는 사람별 대기 수**로 한다.
  - 한계: 서버는 IP를 순간적으로 본다(저장 안 함). 차단한 친구도 토큰을 알므로 봉투는 계속 올 수 있고 앱이 조용히 버린다. 토큰 교체로 서버에서 막는 것은 v1.1 (제안).
- 비밀번호·세션 쿠키 없음.

### 2.3 암호화 (직접 원시 연산을 만들지 않음)
- 원시 연산: `cryptography` 2.9(Dart, `cryptography_flutter` 2.3로 네이티브 가속)의 X25519, Ed25519, HKDF-SHA256, HMAC-SHA256, XChaCha20-Poly1305. 2026-12-21에 Flutter 3.47.9 / Dart 3.13.7에서 설치·동작 확인.
- 첫 열쇠 합의: QR/초대 링크로 상대의 **연결 카드**(공개 열쇠 + 1회용 열쇠 + 배달 토큰 + 이름 + 카드 서명)를 직접 받으므로 서버를 믿을 필요가 없다. 받은 쪽(카드를 읽은 쪽)이 X3DH 방식(DH 3개)으로 공유 비밀을 만들고 첫 메시지 `hello`를 보낸다. 카드를 보여 준 쪽은 `hello`를 받아야 상대를 알게 된다.
  - 1회용 열쇠는 한 번 쓰면 즉시 지운다. QR 열쇠는 30분, 초대 링크 열쇠는 24시간 유효(봉투의 서버 시각 기준) (제안).
  - 초대 링크의 "한 번만"은 두 겹: 서버의 초대 claim(먼저 온 한 명만 성공) + 만든 쪽 앱이 같은 1회용 열쇠로 온 두 번째 `hello`를 버림.
- 메시지: Signal의 **Double Ratchet** 명세를 따른다. 건너뛴 메시지 열쇠는 최대 1,000개, 최대 7일만 보관.
- **봉인(seal)**: 봉투 전체를 받는 사람의 신분 교환 열쇠로 한 번 더 감싼다(임시 X25519 + HKDF + XChaCha20-Poly1305). 서버는 받는 사람 ID·크기·만료 시각만 안다. 보낸 사람 ID와 ratchet 헤더는 봉인 안에 있다.
- 길이 숨기기: 평문을 256바이트 단위로 채운다 (제안). 가장 작은 칸은 512바이트(봉투 585바이트)로 두어 연결 시작 봉투와 보통 봉투를 크기로 가를 수 없게 한다(S13, 2026-12-22 사용자가 맡긴 결정 — PROTOCOL 7장).
- 서로 확인: 두 신분 열쇠로 만든 60자리 안전 번호(설정 깊이, 제안).
- 위험: 조합은 우리가 했으므로 출시 전 외부 보안 점검을 권한다(사용자 할 일).

### 2.4 서버 (Go + SQLite)
- Go: go.mod `go 1.26.0` + `toolchain go1.27.5` (S0 계획 확인에서 바뀜, 제안). Go 1.24는 2026-02에 지원이 끝나 보안 수정이 없으므로, 인터넷에 열리는 서버는 지원되는 판으로 만든다. 이 환경의 Go 1.24.7은 `GOTOOLCHAIN=auto`(기본)로 go1.27.5를 자동으로 받아 쓴다(2026-12-21 확인). 라이브러리: `modernc.org/sqlite` **v1.64.0**(cgo 없음), `github.com/coder/websocket` **v1.8.17** — 둘 다 Go 1.26 이상 필요, go1.27.5에서 받기·arm64 교차 빌드 확인함. 그 밖에는 표준 라이브러리만(ed25519, sha256, hmac, ecdsa/rsa로 APNs·FCM 인증 토큰 서명). 취약점 검사 `govulncheck` v1.11.0(판 고정).
- SQLite: WAL, `secure_delete=ON`, 청소 때마다 `wal_checkpoint(TRUNCATE)`.
- 표(제안): `devices(id, sign_pub, delivery_hash, push_kind, push_token, last_seen_day)`, `envelopes(seq, id, to_id, body, server_ts, expires_at)`, `blobs(id, to_id, size, expires_at)`(파일은 디스크에, 이름 = 무작위 ID), `invites(id, owner_id, expires_at)`. 요청 제한·재전송 캐시는 메모리.
- 남기지 않는 것: 이름, 전화번호, IP 기록, 접속 로그, 보낸 사람(서버는 애초에 모름). `last_seen_day`는 날짜 하나(덮어씀)로, 90일 안 쓴 기기를 지우는 데만 쓴다 (제안).
- API 요약(정확한 것은 PROTOCOL.md): 기기 등록·삭제·알림 토큰 / 봉투 보내기·가져오기·확인 삭제 / 사진 올리기·받기·지우기 / 초대 만들기·claim / 실시간 신호 / healthz.
- **초대 웹 페이지·개인정보 처리방침·지원·`.well-known`은 서버가 아니라 GitHub Pages 정적 페이지**(`web/` 폴더)로 바꿈 (제안, 계획 확인에서 바뀜). 이유: 디자인의 주소가 `mie-geung.github.io/contact`, 라즈베리파이가 꺼져도 안내가 보임, 서버 공격면이 줄어듦, DAY도 지원 페이지를 GitHub Pages로 함. 초대 정보는 주소의 `#` 뒤에 있어 GitHub에도 전송되지 않는다.
  - **대안 B (S0 계획 확인에서 추가, 제안)**: 공개 저장소를 만들 수 없으면 Go 서버가 `-web-dir` 플래그로 `web/`을 정적 파일로 직접 제공한다(기본 꺼짐, S5에서 구현, 규칙은 `docs/stages/S0.md` "웹 페이지 호스팅"). 이때 웹 주소는 서버 도메인이 되고, 라즈베리파이가 꺼지면 안내 페이지도 안 보인다. 앱은 웹 주소를 `CONTACT_WEB_BASE` 설정으로만 받으므로 A·B 어느 쪽이든 앱 코드는 같다. 어느 쪽으로 할지는 사용자 결정(USER_TODO 1.1절 3번 — 2026-12-22 (제안) B 를 권함).
  - (S5 계획 확인, 제안) 이 작업 환경은 공개 저장소를 만들 수 없어 **B를 기본으로 구현**한다: `CONTACT_WEB_BASE`가 비면 `<서버 주소>/contact`. A는 빌드 값 하나만 바꾸면 된다(`web/README.md`).
- 만료 청소: 30초마다 만료된 봉투·사진·초대 삭제. 가져올 때도 만료 여부를 먼저 검사.
- 남용 막기: IP 단위 요청 수 제한(메모리), 받는 사람별 대기 봉투 2,000개·사진 200MB, 전체 디스크 한도, 본문 크기 제한.
- 배포: `GOOS=linux GOARCH=arm64 CGO_ENABLED=0` 바이너리, systemd 유닛(권한 최소화), Cloudflare Tunnel 예시. 서버는 127.0.0.1에만 열고 HTTPS는 Cloudflare가 맡는다. IP는 `CF-Connecting-IP`를 설정으로 켰을 때만 믿는다.

### 2.5 앱 저장과 사라지기
- `sqflite` 2.4(+테스트는 `sqflite_common_ffi`). 메시지 본문·이름·사진 열쇠는 앱 단 암호화(XChaCha20-Poly1305)로 저장. `PRAGMA secure_delete=ON`, `journal_mode=TRUNCATE`(WAL에 지운 내용이 남지 않게), 정기 `VACUUM`.
- **만료 열쇠 통(crypto-shredding)** (제안, 계획 확인에서 추가): 메시지 내용은 "만료 시각이 속한 1시간 칸"마다 다른 열쇠로 암호화하고, 그 열쇠는 Keychain/Keystore에만 둔다. 칸의 시간이 지나면 열쇠를 지운다. 플래시 메모리나 DB 저널에 조각이 남아도 열쇠가 없으니 읽을 수 없다. (최대 7일 × 24 = 168개 + 여유)
- 메시지마다 `expires_at`. **그리기 전에 항상 현재 시각과 비교**해서 지난 것은 절대 그리지 않는다.
- 지우는 때: 앱 열 때·앞으로 돌아올 때, 앱이 앞에 있는 동안 가장 가까운 만료 시각에 맞춘 타이머. 백그라운드 청소는 v1에서 하지 않는다(제안: iOS는 실행 시점을 보장하지 않고 플러그인이 늘어남). 그동안 만료 데이터는 화면에 절대 안 보이고 암호화된 채 남으며, 서버 쪽은 제시간에 지워진다 → THREAT_MODEL에 적음.
- **만료 시각을 누가 정하나** (제안, 계획 확인에서 구체화):
  - 서버는 봉투를 받은 시각 `server_ts`와 `expires_at = server_ts + ttl`을 정해 그 시각에 봉투를 지운다(안 읽은 메시지가 조용히 사라지는 근거).
  - 받는 앱: 만료 = min(`server_ts` + ttl, 받은 때 + ttl). `server_ts`는 서버 시각이므로 서버가 알려 준 현재 시각과 내 시계의 차이로 내 시계로 바꾼다. 보낸 기기 시계(`sent_at`)는 화면 표시용일 뿐 만료 계산에 쓰지 않는다 → 보낸 쪽이 시계를 바꿔도 늘어나지 않음.
  - 보낸 앱: 만료 = min(보낸 때 + ttl, 서버 응답의 `server_ts` + ttl).
  - ttl은 메시지 안에 들어 있고 1시간/24시간/7일 셋 중 하나가 아니면 버린다.
  - **시계 되감기 막기**: 앱의 `Clock`은 지금까지 본 가장 늦은 시각을 저장해 두고, 기기 시계가 그보다 뒤로 가면 저장한 시각을 쓴다. 시계를 뒤로 돌려 메시지를 오래 보는 것을 막는다(앞으로 돌리면 일찍 지워질 뿐).
- 처리 순서: 봉투 복호화 → 메시지·ratchet 상태를 한 DB 트랜잭션으로 저장 → 서버에 확인(ack). 확인이 끊겨 같은 봉투가 다시 오면 처리한 봉투 ID 목록(만료까지 보관)으로 알아보고 확인만 다시 보낸다.
- 키보드 학습 끄기(`enableIMEPersonalizedLearning: false`), 복사 메뉴 없음.

### 2.6 사진
- `image_picker` 1.2로 고를 때 긴 변 2000px·품질 80으로 줄이고(`requestFullMetadata: false`), `image` 4.x로 다시 읽어 방향을 픽셀에 굽고 **EXIF를 비운 뒤** JPEG로 다시 저장(별도 isolate). 고른 원본 임시 파일은 바로 지운다.
- 무작위 열쇠로 암호화 → 서버 blob으로 올림(배달 토큰) → 열쇠·해시·크기는 메시지 안에. 받은 쪽은 내려받아 앱 저장소에 암호화된 채 보관하고 서버에서 지운다. 만료 때 파일과 열쇠 삭제, 메모리 이미지 캐시에서도 뺀다.
- "+" 버튼은 사진 고르기 하나(디자인에 카메라 촬영 없음). 사진에 글 붙이기 없음.
- 보기 화면: 저장·공유 버튼 없음, 캡처 막기 동일 적용.

### 2.7 캡처 막기
- Android: `MainActivity`에서 `FLAG_SECURE` (앱 전체, 앱 전환 미리보기도 검게).
- iOS: `userDidTakeScreenshotNotification` → 지금 보고 있는 대화의 상대에게 `screenshot` 메시지(대화 목록에서 찍은 것은 알리지 않음, 한계로 적음). `UIScreen.isCaptured` → 녹화·미러링 중 내용 가림. 보안 입력 칸 레이어 방식(실패하면 알림만 남음). 앱 전환 미리보기는 네이티브에서 흰 덮개.
- 다른 카메라로 찍는 것은 막을 수 없다고 앱 안에서 솔직하게 안내.
- 패키지 대신 네이티브 코드로 직접(각 수십 줄) (제안).
- (S9 계획 확인, 제안) 보안 입력 칸 방식은 **Apple이 지원하지 않는 비공식 방법**(Apple DTS: 문서 없는 부수 효과, 2.5.1 심사 예측 불가)임을 코드·문서에 밝힌다. 창 레이어(`window.layer`)가 아니라 **FlutterView 레이어만** 칸의 내부 캔버스로 옮기고(창 레이어 이동은 iOS 26 충돌 보고), 캔버스를 클래스 이름으로 못 찾거나 자기 확인에 실패하면 원래대로 둔다. Info.plist `ContactSecureLayer`로 빌드 때 끌 수 있다(심사 거절·OS 변경 대비, 사용자 설정 아님). 녹화 감지는 iOS 17+ `sceneCaptureState`, 15–16은 `isCaptured`. 녹화 중 가림은 앱 전체 덮개(Flutter). SceneDelegate에는 메서드를 넣지 않고 알림(NotificationCenter)으로 생명주기를 받는다. 자세한 것은 `docs/stages/S9.md`.

### 2.8 알림 (계획 확인에서 바뀜)
- 서버 → APNs(토큰 기반 .p8, ES256) / FCM HTTP v1(서비스 계정, RS256)에 "새 메시지" 신호만. 자격 증명이 없으면 알림 기능은 꺼진 채로 서버가 정상 동작.
- **Flutter 플러그인(firebase_messaging, flutter_local_notifications)을 쓰지 않고 작은 네이티브 코드로** (제안):
  - iOS: APNs 토큰만 받는 Swift 몇 줄. Firebase를 iOS에 넣지 않는다(무거운 SDK·설정 파일 불필요).
  - Android: `firebase-messaging` Gradle 의존성 + Kotlin `FirebaseMessagingService`. Firebase 값은 빌드 설정(gradle 속성)에서 넣어 `google-services.json`·플러그인 없이 초기화 → 설정이 없어도 빌드·실행됨. (S10 계획 확인) gradle 속성 → `resValue`로 플러그인이 만들던 문자열 자원(`google_app_id` 등)을 직접 만든다(Firebase 공식 문서가 허용하는 방법). 값이 없으면 자원이 없어 알림만 꺼짐.
  - 알림 글은 OS 언어 파일(Android `strings.xml`, iOS `Localizable.strings`)에서 고정 "New message"/"새 메시지". **화면 글자는 arb에만 둔다는 규칙의 유일한 예외**(Flutter가 돌지 않을 때 보여야 하므로).
- 알림은 하나로 묶는다(같은 collapse/tag). APNs `apns-expiration`·FCM `ttl` = 봉투 만료. 앱을 열면 표시된 알림을 모두 지운다.
- 한계: 앱을 한 번도 열지 않으면 "New message" 알림 한 줄(내용 없음)은 OS가 지울 때까지 남을 수 있다(THREAT_MODEL에 적음).

### 2.9 화면 (Figma v2 기준)
1 시작 · 2 이름 정하기 · 3 대화 목록(빈 상태·"사라진 대화" 포함) · 4 친구 연결(내 QR + "친구 QR 찍기" + "초대 링크 보내기") · 5 대화방 · 6 사진 보내기 · 7 사진 보기 · 8 시간 바꾸기 시트 · 9 요청 작은 한 줄(받은 쪽: 거절/수락, 보낸 쪽: 취소) · 10 캡처 알림 한 줄 · 11 설정 · 초대 흐름 I1(웹)~I4.
- 설정 항목(디자인): 나(내 이름, 새 대화 기본 시간) · 안전(차단한 사람, 알림 "내용 숨김") · 도움(CONNECT 사용법, 개인정보 처리방침) · 아래 "CONNECT 1.0.0 · geung".
- 시간 변경 요청은 큰 카드가 아니라 "작게" 시안의 한 줄 알약(확정).
- 사라질 때가 가까운 말풍선은 흐려진다(디자인의 흐린 말풍선 해석, 제안: 수명의 마지막 10%에서 불투명도 100%→40%).
- Figma에 아직 없는 작은 화면(차단 목록, 앱 잠금 화면, 상대 메뉴(안전 번호·차단·신고), 신고 고르기, 알림 설정, 사용법, 계정 지우기, 메시지 길게 눌러 "모두에게서 지우기")은 v2 스타일로 만들고 **(제안)** 으로 표시해 `docs/USER_TODO.md` 확인 목록에 올린다.
- 디자인 값(제안, 스크린샷에서 잼): `docs/stages/S0.md` 표. 글꼴 Inter(영어, 앱에 포함) + 기기 기본 한글 글꼴. 인터넷에서 글꼴을 받는 `google_fonts`는 쓰지 않는다(접속 흔적).

### 2.10 패키지 목록 (2026-12-21 pub.dev 확인, Flutter 3.47.9에서 함께 설치 확인)

| 용도 | 패키지 | 판 | 메모 |
|---|---|---|---|
| 암호 | cryptography / cryptography_flutter | 2.9.0 / 2.3.4 | X25519·Ed25519·HKDF·XChaCha20 동작 확인 |
| 비밀 보관 | flutter_secure_storage | 11.2.0 | |
| DB | sqflite (+dev sqflite_common_ffi) | 2.4.8 | |
| 경로 | path, path_provider | 1.9 / 2.1.7 | |
| QR 찍기 | mobile_scanner | 7.5.1 | S5에서 추가(iOS 최소 판 확인) |
| QR 그리기 | qr_flutter | 4.1.0 | 오래됐지만 동작. 둥근 점 모양 지원 |
| 사진 | image_picker, image | 1.2.4 / 4.13.1 | flutter_image_compress 대신 image(순수 Dart, EXIF 제어 확실) |
| 앱 링크 | app_links | 7.2.2 | |
| 앱 잠금 | local_auth | 3.0.4 | Android는 FlutterFragmentActivity 필요 |
| 통신 | http | 1.7 | 실시간 연결은 `dart:io` `WebSocket`으로(서명 헤더·압축 끄기를 직접 할 수 있음 — S6 계획 확인에서 web_socket_channel 뺌, 제안) |
| 상태 | provider | 6.1 | DAY와 같음 |
| 기타 | intl, url_launcher, package_info_plus, clock(dev: fake_async) | | |
| 쓰지 않음 | firebase_*, flutter_local_notifications(23.x는 AGP 9 필요), google_fonts, screen_protector·no_screenshot, sqflite_sqlcipher | | 이유는 위 각 절 |

## 3. 단계 (각 단계 = PR 하나, 크면 a/b로 나눔)

| 단계 | 내용 | 완료 기준 |
|---|---|---|
| S0 기반 | Flutter `app/`(android·ios, app.mie.connect), 언어 파일, 디자인 값·공통 위젯, Inter, 시작 화면, Go 모듈 골격(healthz), `web/` 골격, CI(경로 필터, Flutter·Go·Android·iOS 빌드) | CI 초록, 앱이 시작 화면을 띄움 |
| S1 서버 | 등록·서명 인증·배달 토큰·봉투·만료 청소·요청 제한·실시간 신호·blob·초대·설정·배포 파일 (PR 2개로 나눔 — S1 계획 확인에서 결정: S1a 핵심, S1b blob·초대·ws·배포) | Go 테스트(경쟁 검사 포함), 만료·삭제·재전송·토큰 거부 테스트 |
| S2 암호 | 열쇠 만들기·보관, 카드, X3DH식 시작, Double Ratchet, 봉인, 봉투 직렬화, 패딩, 안전 번호, RFC 시험 벡터 | 왕복·순서 뒤바뀜·건너뜀·재전송·변조 거부 테스트 |
| S3 기기 저장과 사라지기 | DB 구조·이전, 필드 암호화, 만료 열쇠 통, Clock(되감기 막기), 만료 엔진, 첫 실행 Keychain 정리, 백업 제외 | 시각 경계 테스트, 지운 뒤 DB·파일에 흔적 없음 |
| S4 처음 켜기 | 화면 1·2·3(빈 목록), 이름 저장, 열쇠 생성, 서버 클라이언트·서명, 등록 | 위젯 테스트 + 실제 서버 등록 e2e |
| S5 친구 연결 | 화면 4, QR 보여 주기·찍기, 초대 링크 만들기·claim·받기, 앱 링크, hello 처리, I2~I4, 초대 웹 페이지 | 두 가상 기기 연결 e2e |
| S6 대화 (PR 2개 — S6 계획 확인에서 결정: S6a 주고받기 엔진, S6b 대화 화면) | S6a: DB 2판, 실시간(ws)·재시도·가져오기, 글 보내기·받기, 모두에게서 지우기(제안), 실패 상태. S6b: 대화 목록, 대화방, 만료 표시(링·흐림), 실패·더 보낼 수 없음 한 줄 | S6a: 두 가상 기기 대화 e2e(실제 Go 서버). S6b: 위젯 테스트 |
| S7 사진 | 고르기·줄이기·EXIF 제거·암호화 올리기·받기·보기 화면 | 왕복 테스트, EXIF 없음, 만료 시 파일 삭제 |
| S8 시간 | 대화방 시간, 변경 요청/수락/거절/취소 한 줄, 동시 요청 규칙, 새 대화 기본 시간 설정 | 규칙 테스트(양쪽 동시 요청 포함) |
| S9 캡처 막기 (PR 2개 — S9 계획 확인에서 결정: S9a 네이티브, S9b 캡처 알림 메시지) | S9a: Android FLAG_SECURE, iOS 보안 칸 방식·녹화 감지·캡처 감지·앱 전환 가림, Dart ScreenGuard·가짜, 녹화 가림 덮개, 안내 문구. S9b: 방·사진 보기의 캡처를 상대에게 `screenshot`으로, 받은 쪽 한 줄 | Android·iOS CI 빌드, 채널·위젯 테스트, S9b e2e |
| S10 알림 (PR 2개 — S10 계획 확인에서 결정: S10a 서버 발송, S10b 앱) | S10a: 서버 APNs/FCM 발송(설정 시), 기기당 30초 묶기·막히지 않는 발송 일꾼, 무효 토큰 정리, systemd 나가는 연결 풀기·LoadCredential 안내. S10b: 앱 토큰 등록(네이티브), 내용 없는 알림(Android 만료 때 스스로 지움), 알림 지우기, 권한 묻는 때 | S10a: 가짜 APNs/FCM 단위 테스트. S10b: 채널·등록기 테스트, 빌드 |
| S11 안전·설정 (PR 2개 — S11 계획 확인에서 결정: S11a 설정·이름·차단·안전 번호·모두 지우기, S11b 앱 잠금·신고·OS 알림 설정) | S11a: 설정 화면, 이름 바꾸기(profile), 차단·차단 목록, 안전 번호, 알림 안내, 사용법, 모두 지우기, 처리방침·지원 페이지(네이티브 파일 변경 없음). S11b: 앱 잠금(local_auth·FlutterFragmentActivity), 신고(메일), 알림 화면의 OS 설정 열기 | 위젯·e2e 테스트 |
| S12 출시 준비 | 전체 보안 점검, THREAT_MODEL, 라즈베리파이 배포 안내, 실기기 점검표, 스토어 글, 버전 1.0.0 | 최종 검정 통과 |

의존: S0 → S1 → S2 → S3 → S4 → S5 → S6a → S6b → (S7, S8 순서 무관) → S9b → S10 → S11 → S12. S1과 S2는 서로 다른 폴더라 순서만 지키면 된다. S9a는 S4 뒤 언제든(S5와 동시 가능, 대화 화면이 필요 없음), S9b는 S6(a·b)·S7 뒤. S10a(서버만)는 S6a와 동시 가능, S10b는 S6a 뒤.

## 4. 진행 방식
`docs/PROCESS.md` 참고. 단계마다 ① 계획 확인 → ② 개발 → ③ 넓은 검정(`docs/verification/PERSPECTIVES.md`의 관점 목록) → (고침) → ④ 최종 검정 → 머지 → 다음 단계.

## 5. 사용자 손이 꼭 필요한 일
`docs/USER_TODO.md`에 모아 둔다(앱 이름, (제안) 화면 확인, 라즈베리파이·도메인, Apple·Google 계정 일, GitHub Pages, 실기기 점검, 외부 보안 점검).

## 6. 계획 확인(①)에서 바꾼 것 요약
1. 보내기를 서명 대신 배달 토큰으로 → 봉인 발신자와 서버 인증의 충돌 해소.
2. 봉투에 봉인 층 추가, 서버 `devices`에서 교환 공개 열쇠 제거(서버가 쓸 일이 없음).
3. 초대·처리방침·지원·`.well-known`은 GitHub Pages 정적 페이지로(디자인 주소와 일치).
4. 만료 시각 규칙 구체화(서버 시각 + 받은 때 중 이른 것, 시계 되감기 막기).
5. 만료 열쇠 통으로 지운 내용이 저장 장치에 남아도 읽을 수 없게.
6. iOS Keychain 재설치 잔여물 정리, 백업 제외 명시.
7. 알림은 Flutter 플러그인 없이 네이티브로, iOS에 Firebase 넣지 않음.
8. 읽음 표시 v1에서 뺌(디자인에 없음).
9. Go 라이브러리 판 고정, 테스트용 linux 플랫폼은 만들지 않음(S0.md 참고).
10. 단계 의존·PR 나누기 명시, 단계별 명세 `docs/stages/` 작성.
11. (S0 계획 확인) Go를 지원 끝난 1.24 대신 go1.27.5 툴체인으로, 라이브러리 판 올림, govulncheck 판 고정.
12. (S0 계획 확인) 웹 페이지 호스팅 대안 B(Go 서버가 `web/` 직접 제공) 추가.
13. (S5 계획 확인) 호스팅 기본을 B로(`CONTACT_WEB_BASE` 비면 서버 주소 + `/contact`), 웹 경로 `/contact` 고정, 동시 연결·재연결 때 방 시간 맞추기.
14. (S9 계획 확인) S9를 S9a(네이티브·덮개, S5와 동시)·S9b(캡처 알림 메시지, S6·S7 뒤)로 나눔. iOS 보안 칸 방식 구현 방법(FlutterView 레이어만, 이름으로 찾기·되돌리기, 빌드 스위치)과 위험을 명세.
15. (S6 계획 확인) S6를 S6a(엔진: DB 2판·실시간·보내기/받기·지우기)·S6b(화면)로 나눔. outbox 순번 열(S5 F1), too_early 창 고침(S5 F2), 받는 쪽은 보낸 기기 시계 `at`을 표시에도 쓰지 않음, 사라진 대화 줄에 시각을 남기지 않음, 실시간 연결이 있으면 폴링 없음(없을 때 10초).
16. (S10 계획 확인) S10을 S10a(서버 발송, S6a와 동시)·S10b(앱, S6a 뒤)로 나눔. 발송은 배달 고루틴을 막지 않는 별도 일꾼, 보낸 토큰일 때만 지움, 같은 토큰을 가진 옛 기기 토큰 지움(iPhone 재설치), 비밀 파일은 systemd LoadCredential, iOS sandbox 판별은 서명 프로필로, Android 알림은 봉투 만료 때 스스로 사라짐(setTimeoutAfter).
17. (S11 계획 확인) S11을 S11a(네이티브 변경 없음, S7과 동시)·S11b(앱 잠금·신고·OS 설정 열기 — 네이티브, S11a 뒤)로 나눔. 차단하면 그 방 outbox 를 비우고 목록에서 숨김, 차단한 사람·사라진 상대에게는 새 이름을 보내지 않음, 모두 지우기는 서버 실패여도 기기 안은 지움, DB 판은 올리지 않음(`contacts.blocked` 이미 있음).
