# S2 넓은 검정 보고 (PR #3, 브랜치 `s2-crypto`)

- 대상: `git diff origin/main...origin/s2-crypto` (커밋 6982d8c), 명세 `docs/stages/S2.md`, `docs/PROTOCOL.md` 5~7·13장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다(검정용 코드는 모두 /tmp, 커밋 안 함):
  - **시험 벡터 독립 재계산**: 벡터 JSON 5개의 입력을 Go 표준 라이브러리(`crypto/ed25519`, `crypto/hkdf`, `crypto/hmac`, `crypto/sha256`)와 `golang.org/x/crypto`(`curve25519`, `chacha20poly1305.NewX`)로 다시 계산했다. X25519 5.2 두 개·반복 1회/1,000회·6.1 Alice/Bob(공개 열쇠 2·공유 비밀 2), Ed25519 TEST 1·2·3·1024·SHA(abc)(공개 열쇠·서명), HKDF A.1~A.3, HMAC TC 1·2·3·4·6·7, XChaCha20-Poly1305 A.3.1 — **27개 모두 일치**(기억에서 옮긴 값에 틀린 것 없음). SHA(abc) 메시지가 SHA-512("abc")인 것, 절 번호(RFC 4231 4.2~4.5·4.7·4.8)도 확인.
  - **다른 구현과의 상호 운용**: 고정 열쇠로 Dart가 만든 대화(카드 → hello(type 0x02, n=0) → 두 번째 0x02 → R 답장(0x01, 새 DH 단계) → I 세 번째(0x01, pn=2))를 PROTOCOL 5~7·12장과 Signal Double Ratchet 명세만 보고 따로 쓴 Go 참조 구현이 모두 풀었다: 카드 서명·필드 위치, 봉인(HKDF salt·AAD), inner 배치, hello 서명 범위, X3DH(0xFF×32 앞머리, salt 0×32), KDF_RK/KDF_CK/msgkeys, 헤더·AD, 패딩, 안전 번호 60자리 — 전부 같은 값.
  - **Double Ratchet 줄 단위 대조**(Signal 명세 3.2~3.5와 `ratchet.dart`): RatchetInitAlice/Bob, RatchetEncrypt(헤더 = DHs·PN·Ns, AD||header), RatchetDecrypt(건너뛴 열쇠 → DH 단계 → 건너뛰기 → KDF_CK), DHRatchet(PN=Ns, Ns=Nr=0, KDF_RK 두 번), SkipMessageKeys 모두 같다. 다른 점은 모두 PROTOCOL 6.3에 적힌 의도된 것: (1) 건너뛴 열쇠는 복호화 **성공 뒤에만** 지움(명세보다 안전), (2) 옛 체인 `pn − Nr > 1000`이면 오류 대신 버리고 진행, (3) `n = 2^32−1` 거부, (4) 지금 체인의 `n < Nr`를 바로 `replay`로 거부, (5) 합계 1,000개·7일 한도.
  - **직접 공격 테스트**(/tmp/s2app 복사본에서 `flutter test`): 아래 "공격 테스트 결과" 참고.
  - 로컬 재실행(복사본): `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음, `flutter test` 92개 통과. CI(6982d8c): changes·app·android-build·ios-build·ci-ok success, server skipped(서버 변경 없음).
  - 명세의 테스트 이름 목록(S2.md)과 실제 테스트를 대조: 빠진 것 없음(65개 이름 + 벡터 5개 + 속성 1개).

## 확인한 부분과 관점 수

이번 PR이 건드린 부분과 영향받는 부분 10개 × 120 = **1,200개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A14 앱 열쇠 만들기·보관 | identity·primitives·delivery_token | 32 | 88 |
| A15 앱 X3DH식 시작·Double Ratchet | x3dh·ratchet·session | 63 | 57 |
| A16 앱 봉투 직렬화·검증 | seal·envelope·padding·payload | 64 | 56 |
| A17 앱 기기 DB·필드 암호화 | `sealWithRandomNonce`(S3 필드 형식), 상태 직렬화 13장 | 17 | 103 |
| A18 앱 사라지기 엔진·Clock | `nowMs` 주입, 건너뛴 열쇠 7일, `pruneSkipped` | 9 | 111 |
| A21 앱 친구 연결(QR·링크·앱 링크) | card·주소 해석기·hello 판정·classifyHello | 46 | 74 |
| A23 앱 대화방·보내기·받기·지우기 | text·delete payload | 11 | 109 |
| A24 앱 사진 보내기·보기 | photo payload | 8 | 112 |
| A25 앱 시간 변경 요청·수락 | timer_* payload | 5 | 115 |
| A30 CI·빌드·의존성·문서 | pubspec·lock·main.dart·PROTOCOL·S2.md | 18 | 102 |
| **합계** | | **273** | **927** |

해당 없음의 대부분은 S2에 없는 것(서버·DB·화면·알림·언어 파일·디자인 Q087~Q104, SQL Q011, 네트워크 Q039~Q043 등)이다. 다른 부분(A01~A13, A19, A20, A22, A26~A29)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 0 · 낮음 13

**②' 고침 결과**: 고침 12(코드 10 + 문서만 2: 3·9), 보류 1(5번, 이유는 표). 고친 것마다 `app/test/crypto/hardening_test.dart`에 테스트를 더했고 `prekey_first_payload_not_hello_rejected`는 새 규칙(`too_early`)에 맞춰 고침. 로컬: format 0 변경, analyze 문제 없음, `flutter test` 101개 통과, Go vet·race 통과.

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A15-Q006, A21-Q006, A14-Q006 | 낮음 | app/lib/src/crypto/primitives.dart:171-194, card.dart:337-343, x3dh.dart:199-217 | Ed25519 검증이 **작은 위수(small-order) 공개 열쇠**를 받는다. 직접 확인: `sign_pub = 01 00…00`(항등원), `sig = 01 00…00 ‖ 0…0` 이면 **아무 메시지나** 검증 통과. 그래서 비밀 열쇠가 없는 "누구나 서명할 수 있는" 신분으로 카드가 `parseCard`를 통과하고 hello 서명도 통과한다(테스트 A8·A9). 공격자는 어차피 자기 열쇠를 만들 수 있어 지금 당장 남을 속이는 길은 못 찾았지만, 그 신분의 서명(카드·S4 요청 서명)은 아무나 위조할 수 있다. Go `crypto/ed25519`도 같은 점을 받으므로 S4 서버 기기 등록에도 같은 빈틈이 생긴다. | `ed25519Verify` 앞에서(그리고 S4 서버 등록에서) 작은 위수 점 8개 인코딩(+비정규형)을 거부하거나, `sign_pub`을 받는 곳(카드·hello·등록)에서 `[8]A ≠ 항등원`을 확인한다. 테스트 `ed25519_small_order_pubkey_rejected` 추가. PROTOCOL 6.1에 한 줄. | 고침(e4ea654): `isWeakEd25519PublicKey`로 작은 위수 8점(부호 비트 둘)·정규형 아닌 y를 `ed25519Verify`에서 거부(값은 Go edwards25519로 [8]P=항등원 확인). 카드·hello 모두 막힘. 서버 등록은 S1.md [b] 할 일 + `TestRegisterWeakSignPubRejected`, PROTOCOL 4.3·6.1. 테스트 `ed25519_small_order_pubkey_rejected` |
| 2 | A16-Q003, A15-Q003 | 낮음 | app/lib/src/crypto/session.dart:248-269 | `sessionReceive`는 type 0x02 inner의 시작 정보(sender 열쇠·ek·opk_id·hello_sig, 176바이트)를 전혀 보지 않는다. 이 부분은 ratchet AD에 들어가지 않고 봉인은 보낸 사람을 확인하지 않으므로, 퍼징에서 이 176바이트를 아무렇게나 바꿔도 `sessionReceive`가 받아들였다(테스트 A3). 정상 경로(`receivePrekey`)는 서명·ek·ID를 모두 확인해 바꾼 것을 다 막음(직접 확인, 384건 모두 거부). S3가 type 0x02를 `sender_id`로 찾은 세션에 바로 넘기면 검사가 빠진다. | `sessionReceive`가 `inner.prekey != null`이면 거부하고 type 0x02는 `receivePrekey`로만 받게 하거나(내부 함수로 나눔), 최소한 시작 정보의 sender 열쇠가 세션 AD의 시작자 열쇠와 같은지 확인한다. 테스트 추가. | 고침(e4ea654): `sessionReceive`가 type 0x02를 `use_receive_prekey`로 거부, `receivePrekey`는 내부 `_decryptInSession` 사용. PROTOCOL 7장 2. 테스트 `session_receive_rejects_prekey_inner`(ek 바꾼 것 거부 포함) |
| 3 | A15-Q022, A15-Q067 | 낮음 | app/lib/src/crypto/ratchet.dart:441-474, docs/stages/S3.md·S4.md | 같은 상태로 두 번 암호화하면 같은 헤더·key·nonce가 나와 두 평문의 XOR가 드러난다(테스트 A1: `ct1⊕ct2 = pt1⊕pt2` 확인). 설계상 순수 함수라 막는 책임은 부르는 쪽(S3·S4)에 있고 PROTOCOL 6.3·11장에 적혀 있지만, S3.md 테스트 목록에 "상태와 outbox를 한 트랜잭션으로 저장", "재시도는 저장한 바이트를 그대로"를 확인하는 테스트가 없다. | S3/S4 명세에 `send_saves_ratchet_and_outbox_atomically`, `retry_resends_stored_bytes_no_reencrypt`, `crash_between_encrypt_and_save_does_not_reuse_mk` 같은 테스트를 넣는다(S2 코드는 그대로 둬도 됨). | 고침(문서, e4ea654): S3.md 할 일 + 테스트 `send_saves_ratchet_and_outbox_atomically`, `retry_resends_stored_bytes_no_reencrypt`, `crash_between_encrypt_and_save_does_not_reuse_mk`. S2 코드는 그대로(순수 함수) |
| 4 | A15-Q112, A16-Q022 | 낮음 | app/lib/src/crypto/x3dh.dart:112-119, session.dart:161-168, seal.dart:249-257, ratchet.dart:337-342 | 테스트용 고정 열쇠 인자(`ephemeral`, `ratchetKey`, `dhs`)가 공개 API에 그대로 있다. 앱 코드가 실수로 같은 값을 넘기면 EK·봉인 e·ratchet 열쇠가 재사용된다. 주석("테스트용으로만")에만 기대고 있다. | 공개 함수에서 빼고 `@visibleForTesting` 붙인 내부 함수(예: `startSessionForTest`)로 나누거나, 최소한 S3 이후 lib/ 안에서 이 인자를 쓰지 않는지 검사하는 테스트(`only_primitives_imports_cryptography`처럼)를 둔다. | 고침(e4ea654): `seal`·`startSession`·`ratchetInitInitiator`에서 고정 열쇠 인자 삭제, `x3dhInitiate`는 `@visibleForTesting x3dhInitiateWithEphemeralForTesting`로 분리(`meta` 의존성 직접 표시, Flutter SDK가 이미 쓰는 판). 테스트 `test_only_crypto_apis_not_used_in_lib` |
| 5 | A16-Q053, A15-Q053 | 낮음 | app/lib/src/crypto/envelope.dart:30-36, padding.dart:175-185, docs/PROTOCOL.md 7장 | inner 전체를 256 배수로 맞춰 "정확히 176바이트 차이"는 없앴지만, type 0x02의 머리(250바이트)가 커서 **실제 type 0x02 봉투는 절대 가장 작은 칸(inner 256 = body 329)에 들어가지 않는다**(hello JSON ≥157바이트, 가장 짧은 text JSON 97바이트 → 0x02는 항상 inner ≥512, 짧은 0x01은 256). 서버는 body 329바이트 봉투를 "확실히 보통 메시지"로 안다. 명세가 말한 "크기 구분 막기"는 부분적이다. | 둘 중 하나: (a) inner 최소 길이를 512로(모든 봉투 ≥585바이트) 정해 PROTOCOL 7장·`minInnerLength`를 고침, (b) 남는 누출을 PROTOCOL 7장에 그대로 적고 받아들임(제안). | 보류(받아들임, e4ea654): 고치려면 inner 최소 512 + 패딩 규칙(1~256바이트·0x00 최대 255개)을 함께 바꿔야 하는데 얻는 것은 한 칸 구분뿐. PROTOCOL 7장에 남는 누출을 (제안)으로 적음 — 사용자 확인 대상 |
| 6 | A21-Q017, A16-Q017 | 낮음 | app/lib/src/crypto/payload.dart:47-57, 83-88, docs/PROTOCOL.md 8장 | 이름 금지 문자에 방향 표시 **U+061C(ARABIC LETTER MARK)** 가 빠졌다(Unicode 양방향 서식 문자, "Trojan Source" 목록에 포함). 또 보이지 않는 글자만으로 된 이름(`U+200B`, `U+3164` 한글 채움 문자 등)이 `isValidName`을 통과한다(테스트 A11) → 빈 이름처럼 보이는 친구·사칭. 구현은 명세 목록과 같으므로 명세 빈틈이다. 정리 함수 멱등성은 20,000개 퍼징으로 확인(문제 없음). | PROTOCOL 8장 금지 목록에 U+061C를 더하고 (제안)으로 "보이는 글자가 하나 이상"(기본 무시 가능 문자 Default_Ignorable·U+3164·U+115F·U+1160·U+FFA0 등만으로 된 이름 거부) 규칙을 넣은 뒤 구현·테스트. | 고침(e4ea654): U+061C 금지 문자 추가, 보이지 않는 글자(Default_Ignorable·White_Space·한글 채움·U+2800)만으로 된 이름 거부(섞인 ZWJ·ZWNJ·변형 선택자는 허용). PROTOCOL 8장 (제안). 테스트 `name_invisible_only_and_arabic_letter_mark` |
| 7 | A21-Q065, A15-Q007 | 낮음 | app/lib/src/crypto/session.dart:161-178, 342-369 | 내 카드로 나 자신과 세션을 만들 수 있다(`startSession(me: R, card: R의 카드)` → `receivePrekey` 성공, 테스트 A16). 초대 링크를 자기 기기에서 열면 "나"가 친구로 생긴다. | `startSession`에서 `card.signPub == me.signPub`이면 거부, `receivePrekey`에서 보낸 이가 나면 거부(`CryptoFailure('self')`). 테스트 추가. | 고침(e4ea654): `startSession`(카드 sign_pub/dh_pub이 내 것)·`receivePrekey`(보낸 이가 나) → `self`. PROTOCOL 7장. 테스트 `self_connection_rejected` |
| 8 | A15-Q060, A21-Q060 | 낮음 | app/lib/src/crypto/session.dart:415-424 | 서버가 순서를 바꿔 type 0x02의 n=1(text)이 hello(n=0)보다 먼저 오면 `not_hello`로 거부되고, 명세대로 "버리고 ack" 하면 그 글은 영영 사라진다. hello가 나중에 와 세션이 생겨도 n=1은 이미 ack돼 없다. | 새 세션 경로에서 `header.n != 0`이면 다른 코드(예: `too_early`)로 알려 S4가 ack하지 않고 다음 가져오기 때 다시 처리하게 하거나(봉투 만료까지), PROTOCOL 7장에 "순서가 바뀌면 잃을 수 있음"을 적는다. | 고침(e4ea654): 명세 결정 — 새 세션 경로에서 복호화 성공 + hello 아님 + `n ≥ 1`이면 `too_early`(`CryptoFailure.retryLater`): 저장·ack 안 함, 같은 가져오기에서 hello 뒤 다시 처리, 끝내 안 오면 서버 만료. `n = 0`이면 `not_hello`(버림). PROTOCOL 7장 2·4·11장, S5.md 할 일·테스트. 테스트 `prekey_out_of_order_before_hello_retried` |
| 9 | A23-Q019, A16-Q019 | 낮음 | app/lib/src/crypto/payload.dart:145-159, 189-194 | 글 한도는 4,000 코드 포인트인데 JSON 이스케이프(제어 문자는 `\u0001`처럼 6바이트) 때문에 4,000자 안의 글도 20KiB를 넘어 `encode()`가 `bad_payload`를 던질 수 있다. 화면(S6)이 4,000자만 보고 보내면 알 수 없는 실패가 된다. | S6 명세에 "보내기 전 `encode()` 실패를 잡아 너무 길다고 안내" 테스트를 넣거나, 보내는 글에서 제어 문자를 미리 거르는 규칙을 (제안)으로 정한다. | 고침(문서, e4ea654): S6.md에 보내기 전 `encode()` 실패 → 보내지 않고 한 줄 안내 할 일 + `input_payload_over_20k_shows_too_long` |
| 10 | A15-Q085, A17-Q016 | 낮음 | app/lib/src/crypto/ratchet.dart:192-246, session.dart:110-134 | 상태 해석이 판·길이·개수·중복·시각 부호는 보지만 서로 맞는지는 보지 않는다: CKr 있는데 DHr 없음, DHs 공개 열쇠가 비밀 열쇠와 안 맞음(`DhKeyPair.unchecked`), 세션 AD 앞머리 `CONTACT-v1`·시작자 device_id = SHA-256(AD 안 시작자 sign_pub)[0:16] 불일치. 저장은 `db_key`로 인증 암호화되므로 위험은 작다(망가진 저장값만 해당). | `fromBytes`에서 flags 조합(bit2 ⇒ bit0), AD 앞머리, 시작자 ID 일치를 확인하고, 가능하면 DHs 공개 열쇠를 다시 계산해 비교(비동기가 싫으면 S3 로드 때). 테스트 `ratchet_state_inconsistent_rejected`. | 고침(e4ea654): ratchet flags는 0/3/7만(0이면 번호·건너뛴 열쇠 없음), 세션 AD 앞머리·대기 시작 정보 = AD 시작자 열쇠 검사(동기). 비동기 `restoreSession`/`restoreRatchetState`가 시작자 device_id·DHs 공개 열쇠까지 확인, S3.md에서 쓰도록 적음. 테스트 `ratchet_state_inconsistent_rejected` |
| 11 | A15-Q025, A15-Q033 | 낮음 | app/lib/src/crypto/x3dh.dart:119-134, 146-149, ratchet.dart:342-345 | 중간 비밀 지우기가 실패 경로에서 빠진다: `x3dhInitiate`·`x3dhRespond`에서 DH2·DH3가 `zero_dh`로 실패하면 이미 만든 DH1(·DH2)이 지워지지 않고, `ratchetInitInitiator`는 X25519 실패 때 새 열쇠 `mine`을 지우지 않는다(최선 노력 규칙과 어긋남). | `try/finally`로 만든 순서대로 모두 지운다(이미 쓰는 `temps` 목록 방식과 같게). | 고침(e4ea654): `x3dhInitiate`·`x3dhRespond`는 DH1~3을 목록에 모아 `finally`에서 지움, `ratchetInitInitiator`는 `mine`·dh·rk·cks를 `finally`에서 지움. 테스트 `x3dh_and_ratchet_init_failure_paths`(실패 동작; 메모리 지우기 자체는 코드 검토) |
| 12 | A15-Q065 | 낮음 | app/lib/src/crypto/session.dart:441-452 | `chooseSendSession`은 시작자 device_id가 같은 세션이 둘이면(같은 사람이 두 번 시작) 목록 순서로 고른다. 두 기기의 목록 순서가 다르면 서로 다른 세션으로 보낼 수 있다(7일 뒤 받기 전용 세션이 지워지면 깨짐). 세션에는 양쪽이 함께 아는 구분값이 없다. | 세션에 양쪽이 같은 값을 갖는 ID(예: `SHA-256(ek_pub)` 또는 SK에서 유도한 세션 ID)를 두고 같은 시작자면 그것으로 고른다. 또는 "같은 시작자 세션은 재연결로 바꿔 둘이 되지 않음"을 PROTOCOL 7장·classifyHello 테스트로 못 박는다. | 고침(e4ea654): `chooseSendSession`이 같은 시작자 세션 둘을 `ArgumentError`로 거부. PROTOCOL 7장: 보내기 후보는 시작자마다 하나, 재연결 때 옛 세션은 받기 전용(S3.md 할 일·`reconnect_marks_old_session_receive_only`). 테스트 `choose_send_session_rejects_same_initiator_twice` |
| 13 | A30-Q118, A14-Q118 | 낮음 | app/lib/src/crypto/primitives.dart:5-6 | 파일 머리 주석이 "main.dart가 `FlutterCryptography.enable()`로 가속을 켠다"고 한다. 실제로는 부르지 않는다(main.dart 주석·S2.md·PROTOCOL 6.5와 다름). 패키지 소스로 확인: 2.3.4의 `enable()`은 deprecated이고 `registerWith()`가 `Cryptography.instance`를 바꾼다. 또 그 가속은 iOS(CryptoKit)의 X25519·Ed25519뿐이고 Android는 순수 Dart다. | 주석을 "플러그인이 스스로 등록(iOS는 CryptoKit 사용, Android는 대부분 순수 Dart)"으로 고친다. | 고침(e4ea654): 머리 주석을 "플러그인이 스스로 등록, iOS CryptoKit X25519·Ed25519, Android 대부분 순수 Dart"로, PROTOCOL 6.5도 같게 |

## 공격 테스트 결과 (문제 없음으로 확인한 것)

- **상태 제자리 변경**: `ratchetEncrypt`·`ratchetDecrypt`(성공·실패·건너뛴 열쇠 경로) 앞뒤로 입력 상태의 `toBytes()`가 바이트까지 같음. 새 상태를 `destroy()` 해도 옛 상태가, 옛 상태를 지워도 새 상태가 멀쩡함.
- **실패 시 상태 오염**: 60통 × 15번 비트 뒤집기(헤더·암호문·sender_id·시작 정보) 900건 퍼징 — 헤더·암호문은 모두 거부(`bad_tag` 654, `limit` 3, `replay` 1, `wrong_sender` 19, `bad_inner` 3), 매번 세션 바이트 그대로, 그 뒤 진짜 메시지는 열림. `CryptoFailure` 말고 다른 예외는 0건. (시작 정보 176바이트 변조가 통과한 것은 위 문제 2.)
- **파서 퍼징**: `Session.fromBytes`·`RatchetState.fromBytes`(바이트 바꿈·자르기) 3,000건, `Inner.parse`·`parseCard`·`unpadPlaintext`·`Payload.decode`·`cardBytesFromAddress` 무작위 입력 각 3,000건 — `CryptoFailure`(또는 null) 말고 다른 예외 0건. JSON 타입 혼동(`null`, `1e3`, 큰 수, 배열·문자열 최상위) 모두 거부.
- **nonce·열쇠 재사용**: ratchet 메시지 열쇠는 매번 새 mk(테스트 `ratchet_message_keys_unique` + 직접 확인), 봉인·`sealWithRandomNonce`는 매번 무작위 24바이트, 같은 열쇠에 고정 nonce 쓰는 곳 없음. 재사용은 API 오용 때만(문제 3·4).
- **반사 공격**: I가 보낸 메시지를 sender_id만 R로 바꿔 다시 봉인해 I에게 넣으면 거부(AD가 양방향 같아도 체인 열쇠가 달라 태그 실패).
- **봉인 변형**: `e.pub` 최상위 비트 뒤집기(X25519는 같은 결과) → HKDF salt·AAD가 달라 거부. 작은 부분군 점 7개 × 최상위 비트 2가지 = 14개 모두 거부.
- **일정 시간 비교**: 비밀 비교는 `constantTimeEquals`(길이 고정 XOR 누적), 태그 비교는 `cryptography`의 `Mac ==`(내부 `constantTimeBytesEquality`, 패키지 소스로 확인). 길이·공개 값 비교만 짧게 끝남.
- **패딩·길이**: JSON 1~1,199바이트 전부에서 type 0x01·0x02 inner 길이가 256 배수, 풀면 원래 길이. body = 73 + 256k(Go 쪽에서도 확인). 0x80 없음·256개 0·빈 JSON 거부.
- **카드**: 229바이트 카드의 모든 바이트 × 비트 2개(458건) 뒤집기 전부 거부(서명이 서명 앞 모든 바이트를 덮음). 맥락 문자열 `CONTACT-v1-card`·`-hello`·`-auth\n`는 서로 앞부분이 겹치지 않아 서명 섞어 쓰기 불가.
- **주소 해석기**: 정상 https·앱 링크·끝 `/` 있는 설정값만 통과. 줄바꿈·앞 공백·`HTTPS`·http·`%69`·`:443`·`user@`·`&x=1`·`intent://`·`=` 패딩·표준 base64 모두 거부. 가장 긴 카드의 주소 497글자 < 600.
- **hello 검증**: 서명 범위 = `R.sign_pub ‖ sender_dh_pub ‖ ek_pub ‖ opk_id`(보낸 이 sign_pub은 검증 열쇠). 이름·토큰·ttl은 X3DH(DH1에 I.dh 비밀 필요) 열쇠의 AEAD가 지킨다. 다른 ek로 같은 opk 재사용 → `opk_used`, 기한 경계(`== valid_until`) 통과·1ms 넘으면 거부(기존 테스트), 다시 온 hello → `replay`.
- **DoS 비용**: 가짜 새 DH 단계(pn 차이 1,000 + n 1,000) 한 통에 약 165ms(JIT, 테스트 기기) 후 `bad_tag`, 상태 그대로. 배달 토큰이 필요한 친구만 할 수 있어 받아들일 만함.
- **깊은 JSON**: 모르는 필드에 깊이 10,000 배열(20KiB 안)도 스택 넘침 없이 처리.
- **로그·예외**: `CryptoFailure`는 고정 낱말만, `SecretBytes`·열쇠쌍·상태·카드 `toString()`은 내용 없음, lib/src/crypto에 `print`·로그 없음.
- **의존성**: `cryptography` 2.9.0·`cryptography_flutter` 2.3.4·`unorm_dart` 0.3.4가 lock에 sha256과 함께 고정. `package:cryptography`는 primitives.dart만 import(테스트가 지킴).
