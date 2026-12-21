# S2 최종 검정 (PR #3, 브랜치 `s2-crypto`)

- 대상 커밋: `78962e5` (넓은 검정 고침 반영 뒤). 명세 `docs/stages/S2.md`, 넓은 검정 보고 `S2-wide.md`.
- 판정: **통과** — 머지한다.
- 앞 작업자(개발·넓은 검정·고침)의 설명을 믿지 않고 아래를 직접 다시 확인했다.

## (a) S2.md 완료 기준

| 기준 | 결과 |
|---|---|
| 명세의 테스트 이름이 모두 있음 | S2.md "테스트" 절의 이름(벡터 5개 + 단위 + 넓은 검정 고침 9개)을 `app/test/crypto/` 에서 하나씩 찾음 — 빠진 것 0 |
| 테스트 통과 | `flutter test` 101개 모두 통과(그중 암호 테스트 파일 11개) |
| `flutter analyze` 깨끗 | No issues found |
| `package:cryptography` 는 `primitives.dart` 만 import | `grep` 으로 확인(main.dart 는 주석에만 이름이 나옴) + 테스트 `only_primitives_imports_cryptography` |
| 직접 만든 원시 연산 없음 | X25519·Ed25519·HKDF·HMAC·SHA-256·XChaCha20-Poly1305 모두 `cryptography` 호출. 직접 쓴 것은 바이트 다루기·일정 시간 비교·작은 위수 점 목록 비교뿐 |
| 세부 할 일 체크 | 모두 [x]. `FlutterCryptography.enable()` 은 deprecated 라 부르지 않음 — 패키지 pubspec 에 `dartPluginClass: FlutterCryptography` 가 있어 플러그인이 스스로 등록되는 것을 확인 |

## (b) 넓은 검정 문제 처리 확인

넓은 검정은 높음 0·중간 0·낮음 13. 높음·중간이 없으므로 머지를 막는 항목은 없다. 낮음 고침 중 보안과 관련된 것은 코드로 직접 확인했다:

- 1번 약한 Ed25519 열쇠: `primitives.dart` `isWeakEd25519PublicKey` — y 5개(0, 1, −1, 위수 8의 두 값, libsodium 차단 목록과 같은 값), x 부호 비트를 지우고 비교, y ≥ p 거부. `ed25519Verify` 가 검증 전에 부름. 서버 쪽은 S1.md [b] 할 일로 넘어감(S1b).
- 2번: `sessionReceive` 가 type 0x02 를 `use_receive_prekey` 로 거부, `receivePrekey` 는 서명·ID·opk 확인 뒤 내부 `_decryptInSession`.
- 7번 자기 연결: `startSession`·`receivePrekey` 양쪽 `self`.
- 8번 `too_early`: 새 세션 경로에서 **복호화 성공 뒤에만** 나오므로 위조 봉투가 서버에 남지 않음, 상태도 바뀌지 않음(순수 함수).
- 10·11·12번: 코드 확인(상태 해석 flags 0/3/7, `finally` 지우기, 같은 시작자 세션 둘 거부).

### 보류된 5번(봉투 크기 칸 누출) 판단 — 타당함

- 사실 확인: type 0x02 머리 250바이트 + 가장 짧은 hello JSON 이 256을 넘으므로 type 0x02 는 가장 작은 칸(body 329바이트)에 들어가지 않는다. 서버가 아는 것은 "329바이트 봉투 = 새 연결이 아님" 한쪽뿐이고, 512 이상 칸에서는 보통 메시지와 섞인다.
- 배달 토큰은 기기당 하나라(PROTOCOL 2장) 토큰으로는 새 연결을 구분할 수 없으므로 이 누출이 "추가로" 알려 주는 것은 작은 칸 하나의 구분뿐이다. 내용·보낸 사람은 드러나지 않는다.
- 막으려면 inner 최소 512 + 패딩 규칙(1~256바이트, 0x00 최대 255개) 변경 + 모든 짧은 글의 봉투가 두 배로 커짐. 비용에 비해 얻는 것이 작아 v1 에서 받아들이는 판단에 동의한다. PROTOCOL 7장에 (제안)으로 적혀 있다.
- 다만 패딩 규칙은 출시 뒤 바꾸면 호환 문제가 생기므로 **S4(실제 봉투 송수신) 전까지** 사용자가 확인하면 좋다 — `docs/USER_TODO.md` 확인 목록에 넣을 것을 코디네이터에게 제안(이 PR 에서는 PR #2 와 겹치는 문서를 늘리지 않으려고 넣지 않음).

## (c) 로컬 재실행 (작업 폴더 `/home/user/wt-s2`, 커밋 78962e5)

- `cd app && dart format --set-exit-if-changed lib test integration_test && flutter analyze && flutter test` → 0 변경, 문제 없음, **101개 통과**.
- `cd server && gofmt -l . && go vet ./... && go test -race ./...` → 통과(서버 변경 없음).

## (d) CI

78962e5: `changes`·`app`·`android-build`·`ios-build`·`ci-ok` success, `server` skipped(서버 변경 없음 — 정상). 이 보고 커밋의 CI 도 초록을 확인한 뒤 머지한다.

## (e) 비밀·개인정보·디버그 코드

PR 차이 전체에서 `print`·`debugPrint`·TODO·FIXME·열쇠·비밀번호·개인 연락처 검색 — 없음. 테스트의 고정 열쇠는 RFC 벡터와 테스트용 seed 뿐. `CryptoFailure` 는 고정 낱말만, 비밀 값 `toString()` 은 내용을 찍지 않음(테스트 `secret_toString_hides_bytes`).

## (f) 사용자 확정 사항

PLAN 의 (확정) 항목(1:1 글·사진, 시간 변경 수락, 조용히 사라짐, 분실 시 친구 목록 사라짐, 영어+한국어, Go+SQLite·라즈베리파이, v2 디자인)과 어긋나는 것 없음. 새 결정은 모두 (제안)으로 PROTOCOL 에 적혀 있다. 화면·언어 파일 변경 없음.

## 새로 찾은 것 (낮음, 머지를 막지 않음)

- `app/lib/main.dart:12` 주석이 "네이티브 가속(Android·iOS)"이라 하는데 PROTOCOL 6.5·`primitives.dart` 머리 주석(13번 고침)은 "Android 는 대부분 순수 Dart". 다음 단계에서 주석을 맞추면 된다(동작 영향 없음).

## 새 높음·중간 문제

없음.
