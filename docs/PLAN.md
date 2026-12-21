# CONTACT (가칭) 상세 구현 계획

작성: 2026-12-21 · 근거: Drive 「CONTACT 기획서」(1UeDz07o…), 「MIE 컨셉과 기획의도」, Figma `bS8Q4qbzONJ04DAxKakau6` 'C0 디자인 v2' / 'v2 EN' / 초대 흐름, 저장소 `mie-geung/DAY`의 방식.

표시 규칙: **(확정)** 사용자가 정한 것 · **(제안)** 이 계획에서 새로 정한 기술 결정(사용자 확인 전) · 나머지는 기획서 그대로.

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

## 1. 저장소 구조 (제안)

```
CONTACT/
  app/                 Flutter 앱 (app.mie.contact)
    lib/src/
      core/            시간(Clock), 결과 타입, 로그(내용 없는 로그만)
      crypto/          열쇠, 세션(Double Ratchet), 봉투 형식
      data/            기기 DB(sqflite), 저장소(repository), 비밀 보관(secure storage)
      net/             서버 API 클라이언트, 실시간 연결(WebSocket)
      expiry/          사라지기 엔진(시각 검사, 지우기 예약)
      features/        onboarding, chats, pairing, room, photo, timer, settings, safety
      platform/        캡처 막기·알림 등 네이티브 채널
      l10n/            app_en.arb, app_ko.arb
      ui/              디자인 값(색·글꼴·간격), 공통 위젯(버튼, 말풍선, 링)
    test/ integration_test/
  server/              Go 우체통 서버
    cmd/contact-server/   main
    internal/{api,store,auth,push,ratelimit,invite,blob,web}/
    deploy/            systemd 유닛, Cloudflare Tunnel 예시, 라즈베리파이 설치 안내
  docs/                PLAN, PROCESS, PROTOCOL, THREAT_MODEL, verification/, 출시 안내
  .github/workflows/   CI
```

## 2. 핵심 기술 결정 (제안)

### 2.1 신분과 열쇠
- 설치할 때 기기에서 **신분 열쇠(Ed25519)** 와 **교환 열쇠(X25519)** 를 만든다. 비밀 열쇠는 iOS Keychain(`first_unlock_this_device`, iCloud 동기화 끔) / Android Keystore로 감싼 저장소(`flutter_secure_storage`)에만 둔다. 백업에 포함되지 않게 한다 (분실 = 친구 목록 사라짐, 확정 특성과 일치).
- 서버 주소록 ID = 신분 공개 열쇠의 SHA-256 앞 16바이트(base64url). 이름은 서버에 가지 않는다. 이름은 연결할 때 상대에게만 암호화해서 보낸다.

### 2.2 서버 인증
- 기기 등록: 공개 열쇠 업로드. 요청마다 `ts + 메서드 + 경로 + 본문 해시`를 Ed25519로 서명(헤더 `X-Contact-Device`, `X-Contact-Ts`, `X-Contact-Sig`). 시각 차이 ±5분, 같은 서명 재사용 거부(재전송 방지 캐시).
- 비밀번호·세션 쿠키 없음.

### 2.3 암호화 (직접 원시 연산을 만들지 않음)
- 원시 연산: `cryptography` 패키지(Dart, 네이티브 가속 `cryptography_flutter`)의 X25519, Ed25519, HKDF-SHA256, XChaCha20-Poly1305. 직접 구현하지 않는다.
- 첫 열쇠 합의: QR/초대 링크로 서로의 공개 열쇠를 **직접** 주고받으므로 서버를 믿을 필요가 없다. X3DH 방식(신분 DH + 1회용 DH)으로 공유 비밀을 만든다.
- 메시지: Signal의 **Double Ratchet** 명세를 그대로 따른다(메시지마다 열쇠가 바뀌고, 지난 열쇠는 지움 → 앞으로의 비밀 보장). 건너뛴 메시지 열쇠는 최대 1,000개, 최대 7일만 보관.
- 봉투(envelope): `버전 | 보낸 기기 ID | ratchet 헤더 | 암호문`. 서버는 받는 사람 주소록 ID, 크기, 만료 시각만 안다. 보낸 사람 ID도 암호문 안에 넣는다(봉인 발신자, 제안).
- 서로 확인: 연결 화면에서 두 열쇠로 만든 짧은 숫자(안전 번호)를 보여 줄 수 있게 한다(설정 깊이, 제안).
- 위험: 조합은 우리가 했으므로 출시 전 외부 보안 점검을 권한다(사용자 할 일).

### 2.4 서버 (Go + SQLite)
- `modernc.org/sqlite`(cgo 없음 → 라즈베리파이 arm64 교차 빌드 쉬움), WAL, `secure_delete=ON`.
- 표: `devices(id, sign_pub, dh_pub, push_token?, push_kind?, created)`, `envelopes(id, to_id, body, expires_at, created)`, `blobs(id, to_id, size, expires_at)`(파일은 디스크에, 이름은 무작위), `invites(token_hash, owner_id, payload, expires_at)`, `rate(...)` 메모리.
- 남기지 않는 것: 이름, 전화번호, IP 기록, 접속 로그, 누가 누구에게 보냈는지 기록(봉투가 배달되면 바로 지움).
- API (요약, 자세한 건 `docs/PROTOCOL.md`):
  - `POST /v1/devices` 등록 · `DELETE /v1/devices/me` 지우기 · `PUT /v1/devices/me/push` 알림 토큰
  - `POST /v1/envelopes` 보내기(받는 ID, 만료 시각 ≤ 7일+여유) · `GET /v1/envelopes` 가져오기 · `POST /v1/envelopes/ack` 받음 확인 → 즉시 삭제
  - `POST /v1/blobs` 사진 올리기(최대 10MB) · `GET /v1/blobs/{id}` · 받은 쪽이 확인하면 삭제
  - `POST /v1/invites` 초대 만들기 · `POST /v1/invites/{token}/claim` 한 번만 사용 · `GET /i/{token}` 초대 웹 안내 페이지(영어/한국어)
  - `GET /v1/ws` 실시간 "새 봉투 있음" 신호 (내용 없음)
  - `GET /healthz`, `/.well-known/apple-app-site-association`, `/.well-known/assetlinks.json`, `/privacy`, `/support`
- 만료 청소: 30초마다 만료된 봉투·사진·초대 삭제. 가져올 때도 만료 여부를 먼저 검사.
- 남용 막기: 기기·IP 단위 요청 수 제한, 받는 사람별 대기 봉투 최대 수, 본문 크기 제한.
- 배포: `GOOS=linux GOARCH=arm64` 바이너리, systemd 유닛, Cloudflare Tunnel 예시. HTTPS는 Cloudflare가 맡는다.

### 2.5 앱 저장과 사라지기
- `sqflite`(+테스트는 `sqflite_common_ffi`). 메시지 본문·사진 열쇠는 앱 단 암호화(XChaCha20-Poly1305, DB 열쇠는 secure storage)로 저장. `PRAGMA secure_delete=ON`, 정기 `VACUUM`.
- 메시지마다 `expires_at`(보낸 시각 + 대화방 시간). **그리기 전에 항상 현재 시각과 비교**해서 지난 것은 절대 그리지 않는다. 시계는 주입 가능한 `Clock`으로 만들어 테스트한다.
- 지우는 때: 앱 열 때, 앱이 앞에 있는 동안 가장 가까운 만료 시각에 맞춘 타이머, 백그라운드 작업(가능할 때), 알림 센터 알림까지.
- 보낸 시각은 보낸 기기 시계가 아니라 **서버가 받은 시각**을 함께 기록해 기기 시계를 바꿔도 연장되지 않게 한다(둘 중 이른 만료 시각 사용, 제안).

### 2.6 사진
- `image_picker`로 고르고, 긴 변 2000px·JPEG 품질 80으로 줄이고 EXIF(위치) 제거 → 무작위 열쇠로 암호화 → 서버 blob으로 올림 → 열쇠·크기·해시는 메시지 안에. 받은 쪽은 내려받아 앱 저장소에 암호화된 채 보관, 만료 때 파일 삭제.
- 보기 화면: 저장·공유 버튼 없음, 캡처 막기 동일 적용.

### 2.7 캡처 막기
- Android: `MainActivity`에서 `FLAG_SECURE` (앱 전체, 앱 전환 미리보기도 검게).
- iOS: `userDidTakeScreenshotNotification` → 상대에게 "캡처했어요" 제어 메시지. `UIScreen.isCaptured` → 녹화·미러링 중 내용 가림. 보안 입력 칸(`UITextField.isSecureTextEntry`) 레이어에 Flutter 화면을 얹는 비공식 방법(설정으로 끌 수 없게 기본 켬, 실패하면 알림만 남음). 앱 전환 시 흐림 덮개.
- 다른 카메라로 찍는 것은 막을 수 없다고 앱 안에서 솔직하게 안내.

### 2.8 알림
- 서버 → APNs(토큰 기반 .p8) / FCM HTTP v1 에 "새 메시지" 신호만. 자격 증명이 없으면 알림 기능은 꺼진 채로 서버가 정상 동작.
- 앱: iOS는 APNs 토큰, Android는 FCM. 알림 글은 항상 "New message"/"새 메시지가 왔어요". 메시지가 사라질 때 표시된 알림도 지운다.
- Firebase 설정 파일·Apple 키는 사용자 계정이 필요 → 사용자 할 일. 코드는 설정 파일이 없어도 빌드·실행되게 만든다.

### 2.9 화면 (Figma v2 기준)
1 시작 · 2 이름 정하기 · 3 대화 목록(빈 상태 포함) · 4 친구 연결(QR 보여 주기/찍기/링크) · 5 대화방 · 6 사진 보내기 · 7 사진 보기 · 8 시간 바꾸기 시트 · 9 요청 받음(작은 한 줄) · 10 캡처 알림 한 줄 · 11 설정 · 초대 흐름 I1(웹)~I4.
- Figma에 아직 없는 작은 화면(차단 목록, 앱 잠금 화면, 신고 고르기, 연결 확인 안전 번호, 사용법)은 v2 스타일로 만들고 **(제안)** 으로 표시해 출시 전 사용자 확인 목록에 올린다.
- 디자인 값: 흰 바탕, #2C2C2C, 회색 #757575 #ADADAD #EDEDED #F4F4F4, 장식 없음, 크기·굵기로 위계, 넓은 여백, 강조 버튼 하나(알약형 높이 54), 남은 시간은 작은 링, 요청·알림은 작은 한 줄. 글꼴 Inter(영어) + 기기 기본 한글 글꼴.

## 3. 단계 (각 단계 = PR 하나 이상)

| 단계 | 내용 | 완료 기준 |
|---|---|---|
| S0 기반 | 저장소 규칙(CLAUDE.md), 문서(PLAN·PROCESS·검정 관점 목록), Flutter 프로젝트 `app/`(번들 ID app.mie.contact, Android applicationId app.mie.contact), 영어·한국어 언어 파일, 디자인 값·공통 위젯, Inter 글꼴, Go 모듈 골격, CI(형식·분석·테스트, Go vet·test·race, Android 디버그 빌드) | CI 초록, 빈 앱이 시작 화면을 띄움 |
| S1 서버 | 등록·서명 인증·봉투 보내기/가져오기/확인 삭제·만료 청소·요청 제한·실시간 신호·blob·초대·웹 페이지·healthz·배포 파일 | Go 테스트(경쟁 검사 포함) 통과, 만료·삭제·재전송 거부 테스트 |
| S2 암호 | 열쇠 만들기·보관, X3DH식 시작, Double Ratchet, 봉투 직렬화, 안전 번호 | 왕복·순서 뒤바뀜·건너뜀·재전송·변조 거부 테스트 |
| S3 기기 저장과 사라지기 엔진 | DB 구조·이전(migration), 필드 암호화, Clock, 만료 검사·지우기 예약 | 시각 경계 테스트, 지운 뒤 DB·파일에 흔적 없음 |
| S4 처음 켜기 | 화면 1·2·3(빈 목록), 이름 저장, 열쇠 생성, 서버 등록 | 위젯·통합 테스트 |
| S5 친구 연결 | QR 보여 주기·찍기, 초대 링크 만들기·받기, 앱 링크, 연결 확인, 초대 웹 페이지, 화면 I1~I4 | 두 가상 기기 연결 통합 테스트 |
| S6 대화 | 대화 목록, 대화방, 보내기·받기, 실시간·재시도, 읽음 표시, 모두에게서 지우기 | 두 가상 기기 대화 테스트(가짜 서버 + 실제 Go 서버) |
| S7 사진 | 고르기·줄이기·EXIF 제거·암호화 올리기·받기·보기 화면 | 왕복 테스트, 만료 시 파일 삭제 |
| S8 시간 | 대화방 시간, 변경 요청/수락/거절/취소 한 줄, 수락 뒤 메시지부터 적용, 링 표시 | 규칙 테스트(양쪽 동시 요청 포함) |
| S9 캡처 막기 | Android FLAG_SECURE, iOS 캡처 알림·녹화 가림·보안 칸 방식, 앱 전환 가림, 안내 문구 | Android 빌드, iOS 코드 검토 + macOS CI 빌드 |
| S10 알림 | 서버 APNs/FCM 발송(설정 시), 앱 토큰 등록, 내용 없는 알림, 만료 시 알림 지우기 | 서버 발송 단위 테스트(가짜 APNs/FCM) |
| S11 안전·설정 | 차단, 신고(고른 메시지만 메일로), 앱 잠금(Face ID/지문), 설정 화면, 개인정보 처리방침·지원 페이지(영·한), 계정 지우기 | 테스트 |
| S12 출시 준비 | 전체 보안 점검, 위협 모델, 라즈베리파이 배포 안내, 실기기 점검표, 스토어 글(영·한), 버전 1.0.0 | 최종 검정 통과 |

## 4. 진행 방식
`docs/PROCESS.md` 참고. 단계마다 ① 계획 확인 → ② 개발 → ③ 넓은 검정(`docs/verification/PERSPECTIVES.md`의 관점 목록) → (고침) → ④ 최종 검정 → 머지 → 다음 단계.

## 5. 사용자 손이 꼭 필요한 일 (마지막에 모아서 안내)
- 앱 이름 확정 (지금은 CONTACT 임시).
- Figma에 없는 (제안) 화면 확인.
- 라즈베리파이에 서버 설치, 도메인·Cloudflare Tunnel 연결.
- Apple: 번들 ID 등록, Push 키(.p8), 서명, TestFlight. Google: Firebase 프로젝트·`google-services.json`, Play 등록.
- 실기기 점검(특히 iPhone 캡처 가리기).
- 출시 전 외부 보안 점검(권장).
