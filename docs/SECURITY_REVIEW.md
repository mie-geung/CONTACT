# S12 전체 보안 점검 기록

점검일: 2026-12-22 · 기준: main 2206c84(S11b까지) + 이 PR(S12) · 점검자: S12 ② 개발 작업자(AI).
범위: 앱(`app/`)·서버(`server/`)·웹(`web/`)·배포 파일·CI. 단계마다 한 넓은 검정·최종 검정(docs/verification/reports/)이
이미 각 부분을 깊게 봤으므로, 여기서는 **여러 단계에 걸친 것**(로그 전체, 빌드·서명, 배포, 남는 흔적)을 중심으로 다시 봤다.

> 이 문서는 우리끼리 한 점검이다. 암호 조합(X3DH식 시작 + Double Ratchet + 봉인)을 직접 엮었으므로
> **출시 전 외부 보안 점검을 권한다**(`docs/USER_TODO.md` 1절).

## 1. 찾은 문제와 처리

| 번호 | 심각도 | 곳 | 무엇이 문제인가 | 처리 |
|---|---|---|---|---|
| 1 | 중간 | `server/internal/store/cleanup.go` (`runOnce`) | 청소가 무엇을 지울 때마다 `청소 envelopes=1 blobs=0 invites=0 devices=0` 을 로그(journald)에 남겼다. 개수뿐이지만 줄마다 시각이 붙으므로 "만료 시각 − 방 시간(1시간·24시간·7일)"으로 **언제 누군가 메시지·사진·초대를 보냈는지**가 약속한 시간이 지난 뒤에도 로그에 남는다(작은 서버일수록 누구인지 짐작하기 쉬움). "정한 시간이 지나면 서버 어디에도 흔적이 없어야 한다"는 약속과 어긋남. | **고침**(이 PR): 성공한 청소는 로그를 남기지 않음(오류 종류만). 시험 `TestCleanerLogsNothingOnSuccess`. PROTOCOL 3.3·배포 안내의 "청소 건수" 문구 고침 |
| 2 | 낮음 | 릴리스 빌드 설정 | `CONTACT_SERVER`·`CONTACT_SUPPORT_EMAIL` 을 빠뜨린 릴리스 빌드가 그대로 만들어졌다(앱이 "설정 오류" 화면으로 멈추거나 신고 기능이 소리 없이 숨음 — S11b 넓은 검정 13번). | **고침**: Android `checkContactReleaseDefines`(preReleaseBuild 전), iOS 첫 빌드 단계 "Check release values"(`app/tool/check_release_defines.sh`). 시험 `app/test/release_test.dart`, CI 에 "값 없는 릴리스 빌드는 실패" 단계 |
| 3 | 낮음 | `app/android/app/build.gradle.kts` | 릴리스 빌드가 늘 디버그 키로 서명됐다(`flutter create` 기본 TODO, S0 넓은 검정 11번). 스토어에는 못 올리지만 "릴리스 = 디버그 서명"이 그대로 남아 있었다. | **고침**: `app/android/key.properties`(저장소 밖)가 있으면 업로드 키로 서명, 없으면 디버그 키(시험용). 값이 일부만 있으면 빌드 실패. 만드는 법은 `docs/release.md` 3절 |
| 4 | 낮음 | `server/deploy/cloudflared-config.example.yml` | 로그 수준을 적지 않았다. 누군가 `debug` 로 바꾸면 cloudflared 가 요청마다 주소·헤더(접속자 IP 가 든 `CF-Connecting-IP`)를 남긴다. | **고침**: `loglevel: info` 와 경고 주석, 시험 `TestDeployCloudflaredNotDebug` |
| 5 | 낮음 | 서버 오류 로그(`알림 보내기 실패 종류=…`, `배달 대기열이 꽉 차 버린 알림`, `http 내부 오류`) | 오류 줄도 시각이 붙으므로 "그 무렵 어떤 알림 발송이 실패했다"(= 누군가 무엇을 보냈다)는 흔적이 된다. 누구·어디·무엇은 없다. 운영(키 오류 찾기)에 꼭 필요해 없애지 않음. | **보류(문서)**: `server/deploy/README.md` 7절에서 journald 보관을 7일(가장 긴 방 시간)로 묶음 — `MaxRetentionSec=7day` 와 `MaxFileSec=1day` 를 함께 넣은 `server/deploy/journald-contact.conf`, rsyslog 같은 다른 로그 저장소 확인(S12 넓은 검정 1번). THREAT_MODEL "못 막는 것"에 적음 |
| 6 | 낮음 | `server/internal/api/router.go` (`recoverPanicLog`) | panic 때 호출 스택을 남긴다. Go 스택에는 함수 인자 낱말(포인터·길이 같은 16진 숫자)이 찍힌다 — 요청 내용 문자열은 찍히지 않지만 0 은 아니다. panic 은 버그일 때만 난다. | **보류**: 버그를 고치려면 스택이 필요하고, 내용·ID·IP 는 들어가지 않음 |
| 7 | 정보 | `govulncheck` | 이 작업 환경은 취약점 DB(vuln.go.dev)에 접속이 막혀 로컬에서 돌리지 못했다. | CI `server` 작업의 "취약점 검사 (govulncheck)" 결과로 확인(이 PR 의 CI) |
| 8 | 낮음 | 설정 화면 | 앱 안에 오픈소스 라이선스를 볼 곳이 없다. BSD·MIT 계열 패키지(Flutter 자체 포함)는 배포물에 저작권 고지를 함께 두라고 하며, 보통 `showLicensePage` 로 채운다. 디자인에 없는 화면이라 넣지 않았다. | **보류(사용자 결정)**: USER_TODO 1절 — (제안) 설정 "도움" 묶음에 "Open-source licenses"/"오픈소스 라이선스" 한 행(Flutter 기본 라이선스 화면) |
| 9 | 낮음 | `.github/workflows/ci.yaml` (`ci-ok`) | 브랜치 보호용 `ci-ok` 가 앞 작업 결과 중 `failure`·`cancelled` 만 실패로 봤다. 이 PR 의 첫 CI 에서 macOS 러너를 잡지 못한 iOS 빌드가 `abandoned` 로 끝났는데 `ci-ok` 는 초록이었다(iOS 를 한 번도 빌드하지 않고 통과). | **고침**: `success`·`skipped` 가 아니면 모두 실패. 시험 `ci_ok_passes_only_success_or_skipped` |

새로 찾은 높음 문제는 없다.

## 2. 부분별로 본 것

### 2.1 암호 사용
- 원시 연산은 모두 `cryptography` 2.9(X25519·Ed25519·HKDF-SHA256·HMAC-SHA256·XChaCha20-Poly1305)와 Go 표준(`crypto/ed25519`·`sha256`·`hmac`·`ecdsa`·`rsa`·`subtle`)만 쓴다. 직접 만든 원시 연산 없음.
- 난수: 앱은 `Random.secure()`(`app/lib/src/crypto/primitives.dart`)만 열쇠·nonce·토큰에 쓴다. `Random()`(보통 난수)은 실시간 연결 재시도 간격 흔들기(`net/realtime.dart`) 한 곳뿐 — 비밀과 무관. 서버는 `crypto/rand` 만(`math/rand` 없음).
- 비교: 배달 토큰은 `SHA-256` 뒤 `subtle.ConstantTimeCompare`, 기기가 없을 때도 가짜 해시와 비교(`server/internal/auth/auth.go`).
- 맥락 문자열·서명 바이트는 PROTOCOL 4.2·6.1 과 같고 앱↔서버 시험 벡터(`server/internal/auth/app_vector_test.go`, `app/test/crypto/vectors_test.dart`)로 묶여 있다.
- 봉투 크기(S13, 2026-12-22 추가): 가장 작은 inner 를 512(봉투 585바이트)로 올려 연결 시작(type 0x02) 봉투와 보통 봉투가 같은 크기 칸을 쓴다 — 예전에 받아들였던 "329바이트 봉투 = 새 연결이 아님" 누출(S2 넓은 검정 5번)을 막음. 패딩은 같은 `0x80 || 0x00…` 모양으로 새 원시 연산 없음. 남는 것: 256바이트 단위 크기 칸(긴 글·사진은 큰 칸).

### 2.2 서버 인증·요청 제한·크기
- 서명: 헤더 정확히 한 번·b64u 엄격·시각 ±5분·서명 확인 **뒤** nonce 기록·기기당 제한은 확인과 기록 사이(`auth.go`). 보내기·사진 올리기는 배달 토큰, 초대 claim 은 인증 없음(IP 제한).
- 요청 제한: IP(/64, /48 묶음)·받는 사람별·서버 전체, 열쇠는 프로세스마다 바뀌는 비밀로 HMAC(메모리만, `ratelimit.go`). HTTP 서버: 헤더 5초·읽기 30초·쓰기 60초·헤더 16KiB(`run.go`).
- `trust_cf_header` 는 루프백 주소일 때만 켜짐(배포 README 5절). 같은 기계의 다른 프로그램은 헤더를 꾸밀 수 있음 → THREAT_MODEL.

### 2.3 저장·만료
- 서버: SQLite `secure_delete`, WAL `checkpoint(TRUNCATE)` 10분마다, 만료 봉투·사진·초대 30초마다, 90일 미사용 기기 하루 한 번. 가져오기·받기도 만료를 먼저 본다.
- 앱: 만료 열쇠 통(1시간 칸 열쇠, `data/expiry_keys.dart`), DB `journal_mode=TRUNCATE`·`secure_delete`(아니면 열기 실패), 그리기 전 시각 확인, 시계 되감기 막기(`data/high_water.dart`).
- 백업 제외: Android `allowBackup=false`·데이터 추출 규칙 전부 제외, iOS 백업 제외 속성(`platform/backup_exclusion.dart`). 릴리스 매니페스트에 `allowBackup=false` 가 있는지 CI 가 본다(이 PR).

### 2.4 로그 전수 (S12 세부 할 일)
- 앱 Dart: `print`·`debugPrint`·`developer.log`·`log(` **0개**.
- 앱 네이티브: Kotlin·Swift 에 `Log.`·`print`·`NSLog`·`os_log` **0개**(`PushService.kt` 주석에 금지가 적혀 있음). `GeneratedPluginRegistrant.java` 의 `Log.e` 는 Flutter 가 만든 플러그인 등록 실패 문구(데이터 없음).
- 서버: `slog` 줄은 모두 고정 문구 + 개수·종류 낱말뿐(ID·IP·경로·토큰·내용 없음). Go 의 `http.Server.ErrorLog` 는 고정 문구 어댑터. 청소 건수 줄은 1번으로 뺌.
- 웹: `console.*` 없음(웹 시험이 외부 자원·인라인 스크립트를 막음).
- 잡히지 않은 오류(S12 넓은 검정 13번): Flutter 는 잡히지 않은 오류를 릴리스에서도 기기 로그에 글로 찍는다. 지금 해석 경로는 모두 try 안이라 내용이 찍히는 길은 없지만, 앞으로를 위해 릴리스에서는 `FlutterError.onError`·`PlatformDispatcher.onError` 를 "아무것도 찍지 않음"으로 바꾼다(`lib/src/core/release_errors.dart`, `main.dart`, 시험 `test/core/release_errors_test.dart`). 디버그·시험은 그대로.

### 2.5 알림
- 서버 → APNs·FCM 에 내용·보낸 사람·ID 없음(고정 "새 메시지", collapse 하나, 만료 = 봉투 만료). 나가는 곳은 코드에 박힌 주소 셋, 프록시 환경 변수 무시.
- 앱: 토큰 원문을 저장하지 않음, 첫 친구 연결 전에는 등록하지 않음, 모두 지우기 때 토큰 버림.

### 2.6 사진
- EXIF·ICC 지움, 고른 원본·임시 파일 바로 지움, 무작위 열쇠로 암호화 후 올림(열쇠는 봉인된 메시지 안), 받는 쪽은 JPEG 크기 확인, 만료 때 파일·열쇠·메모리 캐시 삭제(S7 넓은·최종 검정).

### 2.7 모두 지우기·앱 잠금
- 모두 지우기: 표시 파일 먼저 → 옛 클라이언트 닫기 → 서버 기기 삭제(재등록 없음) → 기기 안 전부 → 알림 토큰 버림. 중간에 꺼지면 다음 부팅에서 이어서(PROTOCOL 3.2 "모두 지우기").
- 앱 잠금: 화면만 가림(데이터 암호화는 OS·Keychain/Keystore 몫), 잠긴 동안 캡처 알림 안 보냄, 설정은 DB 에 있어 모두 지우기와 함께 사라짐.

### 2.8 빌드·배포
- 릴리스: 평문 http 허용은 디버그 매니페스트에만(CI 가 릴리스 매니페스트에 `usesCleartextTraffic="true"` 가 없는지 봄, 이 PR). iOS 는 ATS 예외 없음.
- R8(릴리스 줄이기): 우리 Kotlin 클래스(`MainActivity`·`PushService`·`PushChannel`)는 매니페스트·코드에서 직접 쓰고 반사(reflection)로 찾는 곳이 없어 따로 지킴 규칙이 필요 없다. Firebase 가 이름으로 찾는 문자열 자원은 `res/raw/keep.xml` 이 지킨다. CI 릴리스 APK 빌드로 확인, 실제 동작은 점검표 13절.
- 비밀 파일: `.gitignore` 가 `key.properties`·`*.jks`·`*.keystore`·`*.p8`·`google-services.json`·`server/secrets/` 를 막는다.
- systemd 보호(`contact-server.service`)와 그 시험(`TestDeployServiceHardening`)은 S1b 그대로.

### 2.9 의존성 (2026-12-22)
- `flutter pub outdated`: 직접 의존 중 판이 뒤진 것은 `meta` 1.18.3(→1.19.0, Flutter SDK 고정)·`qr` 3.0.3(→4.0.1, `qr_flutter` 4.1.0 이 3.x 를 요구). 알려진 보안 문제 없음 — 올리지 않음. 나머지는 간접 의존(코드 생성·시험 도구)뿐.
- Go: `govulncheck` 는 CI(1절 7번). 라이브러리는 `modernc.org/sqlite`·`github.com/coder/websocket`·`golang.org/x/*` 뿐.
- 라이선스: Inter(SIL OFL 1.1) 원문 `app/assets/fonts/OFL.txt` 가 글꼴과 함께 앱에 들어가고(OFL 조건), `main.dart` 가 Flutter 라이선스 목록에도 올린다. 다만 앱에 **라이선스 보기 화면이 없다**(Figma 에 없음) — 1절 8번.

## 3. PROTOCOL ↔ 코드 대조표

| PROTOCOL 절 | 앱 구현 | 서버 구현 | 시험(대표) |
|---|---|---|---|
| 1 공통 규칙(b64u·JSON·시각) | `crypto/b64u.dart`, `net/api_client.dart` | `internal/strict/strict.go` | `strict_test.go`, `api_client_test.dart` |
| 2 신분·ID·배달 토큰 | `crypto/identity.dart`, `crypto/delivery_token.dart`, `data/repos/identity_repo.dart` | `internal/auth/auth.go`(`DeviceIDFromPub`·`DeliveryMatches`) | `auth_test.go`, `crypto/basics_test.dart` |
| 3.1–3.2 API·경로 | `net/api_client.dart` | `internal/api/*.go`(devices·envelopes·blobs·invites·realtime) | `internal/api/*_test.go`, `test/e2e/*` |
| 3.3 서버가 저장하는 것 | — | `internal/store/store.go`·`data.go`·`cleanup.go` | `store_test.go`(`TestCleanerLogsNothingOnSuccess` 포함) |
| 3.4 실시간 | `net/realtime.dart` | `internal/ws/hub.go`, `internal/api/realtime.go` | `ws_test.go`, `ws_raw_test.go`, `realtime_test.dart` |
| 3.5 알림 | `platform/push.dart`, `net/push_registrar.dart`, Android `PushService.kt`·`PushChannel.kt`, iOS `Push.swift` | `internal/push/*.go`, `internal/ws/dispatch.go` | `apns_test.go`, `fcm_test.go`, `push_registrar_test.dart`, `push_e2e_test.dart` |
| 3.6 요청 제한 | (429 처리) `net/api_client.dart` | `internal/ratelimit/ratelimit.go`, `internal/api/server.go` | `ratelimit_test.go`, `limits_test.go` |
| 4 요청 서명 | `net/signer.dart` | `internal/auth/auth.go`·`nonce.go` | `signer_test.dart`, `app_vector_test.go` |
| 5 연결 카드·주소·1회용 | `crypto/card.dart`, `features/pairing/*`, `data/repos/opk_repo.dart` | `internal/api/invites.go` | `card_test.dart`, `pairing_service_test.dart`, `invites_test.go`, `pairing_e2e_test.dart` |
| 6.1–6.2 맥락 문자열·X3DH식 시작 | `crypto/x3dh.dart`, `crypto/session.dart` | — | `x3dh_test.dart`, `session_test.dart` |
| 6.3 Double Ratchet | `crypto/ratchet.dart` | — | `ratchet_test.dart`, `property_test.dart` |
| 6.4 봉인 | `crypto/seal.dart` | — | `seal_envelope_test.dart`, `vectors_test.dart` |
| 7 봉투·패딩 (가장 작은 inner 512 = 봉투 585, S13) | `crypto/envelope.dart`, `crypto/padding.dart` | (크기만, 모양은 보지 않음) `internal/api/envelopes.go` | `seal_envelope_test.dart`, `hardening_test.dart`, `session_test.dart`(`all_envelope_kinds_same_min_size`·`pairing_indistinguishable_by_size`), `chat_e2e_test.dart`(`pairing_envelope_same_size_as_text`) |
| 8 앱 사이 메시지 | `crypto/payload.dart`, `features/room/chat_service.dart`, `features/timer/*`, `features/photo/*` | — | `payload_test.dart`, `chat_engine_test.dart`, `timer_engine_test.dart` |
| 9 시간·만료 | `core/clock.dart`, `data/high_water.dart`, `expiry/expiry_engine.dart`, `net/server_time.dart` | `internal/store/cleanup.go` | `clock_test.dart`, `expiry_engine_test.dart`, `server_time_test.dart` |
| 10 시간 변경 상태 기계 | `features/timer/timer_state.dart`·`timer_store.dart` | — | `timer_state_test.dart`, `timer_e2e_test.dart` |
| 11 보내기·받기 순서 | `net/envelope_sender.dart`·`envelope_receiver.dart`·`sync_service.dart`, `data/repos/outbox_repo.dart`·`processed_repo.dart` | — | `chat_engine_test.dart`, `chat_e2e_test.dart` |
| 12 안전 번호 | `crypto/safety_number.dart`, `features/safety/safety_number_screen.dart` | — | `safety_engine_test.dart` |
| 13 기기 안 저장 | `data/db.dart`, `data/field_cipher.dart`, `data/expiry_keys.dart`, `data/start_over.dart`, `data/wipe_marker.dart` | — | `db_migrate_test.dart`, `expiry_keys_test.dart`, `plaintext_test.dart`, `delete_everything_test.dart` |
| 14 제한 값 | 각 절 | `internal/config/config.go` | `config_test.go`, `deploy_test.go` |

## 4. 이 점검이 못 본 것
- 실기기 동작(캡처 막기·알림·앱 잠금·R8 릴리스 빌드 실행): `docs/device_checklist.md`.
- 실제 라즈베리파이·systemd·Cloudflare 위에서의 동작: `server/deploy/README.md` 의 확인 명령.
- 암호 조합 자체의 형식 검증: 외부 점검 권장.
