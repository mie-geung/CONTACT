# S3 넓은 검정 보고 (PR #4, 브랜치 `s3-storage-expiry`)

- 대상: `git diff origin/main...origin/s3-storage-expiry` (커밋 e814ab6), 명세 `docs/stages/S3.md`, `docs/PROTOCOL.md` 7·9·13장, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다(검정용 코드는 모두 /tmp 복사본, 커밋 안 함):
  - **로컬 재실행**(작업 폴더): `dart format --set-exit-if-changed` 0 변경, `flutter analyze` 문제 없음. 복사본에서 `flutter test test/data test/expiry` 58개 통과. CI(e814ab6): changes·app·android-build·ios-build·ci-ok success, server skipped(서버 변경 없음).
  - **명세 테스트 이름 대조**: S3.md 테스트 목록 43개 이름이 모두 있다(`repos_crud_each`는 group 이름).
  - **플러그인 소스 직접 읽기**: `flutter_secure_storage` 11.2.0 Android(`FlutterSecureStorage.java`)와 `flutter_secure_storage_darwin` 0.4.3(`FlutterSecureStorage.swift`)의 read·readAll·write·deleteAll·resetOnError 처리.
  - **직접 공격 테스트**(복사본 `test/attack/`, sqflite_common_ffi + MemorySecretStore + FakeClock): 아래 "공격 테스트 결과" 참고. 문제로 이어진 것은 문제 목록에 적었다.

## 확인한 부분과 관점 수

이번 PR이 건드린 부분과 영향받는 부분 10개 × 120 = **1,200개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A14 앱 열쇠 만들기·보관 | SecretStore·db_key·신분 열쇠 저장·첫 실행 | 35 | 85 |
| A15 앱 X3DH식 시작·Double Ratchet | 세션 저장 규칙(ver·잠금), `pruneSessionSkipped`, restoreSession | 30 | 90 |
| A17 앱 기기 DB·필드 암호화 | db.dart·field_cipher·repos·pragma·백업 제외 | 62 | 58 |
| A18 앱 사라지기 엔진·Clock | MonotonicClock·HighWaterKeeper·ExpiryEngine·칸 열쇠 | 58 | 62 |
| A21 앱 친구 연결 | opk 저장·사용됨 표시·재연결 세션 | 14 | 106 |
| A23 앱 대화방·보내기·받기·지우기 | saveSent/ReceivedEnvelope·outbox·processed·메시지 지우기 | 30 | 90 |
| A24 앱 사진 보내기·보기 | media 폴더·file_trash·사진 이름 | 12 | 108 |
| A25 앱 시간 변경 요청·수락 | rooms pending 열·만료 | 8 | 112 |
| A28 앱 차단·신고·앱 잠금·설정 | contacts.blocked·차단 상대 받기 저장 | 6 | 114 |
| A30 CI·빌드·의존성·문서 | pubspec·lock·iOS Swift·PROTOCOL·S3.md | 20 | 100 |
| **합계** | | **275** | **925** |

해당 없음의 대부분은 S3에 없는 것(서버·네트워크 Q001~Q005·Q039~Q045, 화면·디자인·언어 Q087~Q104, 알림 등)이다. 다른 부분(A01~A13, A16, A19, A20, A22, A26, A27, A29)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 2 · 낮음 15

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 | 처리 |
|---|---|---|---|---|---|---|
| 1 | A18-Q073, A18-Q080, A18-Q076 | 중간 | app/lib/src/expiry/expiry_engine.dart:82, 252-296 | **타이머 폭주.** `nextDeadline()`은 SecretStore에 남은 칸 열쇠의 끝 시각을 넣는데, 그 열쇠 지우기가 계속 실패하면(보관함 delete 오류) 끝 시각이 이미 지난 값으로 남는다 → `arm`이 대기 0ms로 걸림 → sweep → 또 실패 → 0ms … 끝없이 돈다. 직접 확인: `failDeletes = true`로 두고 `scheduleNext()` 하면 **1초에 sweep 222번**(매번 DB 트랜잭션 + 실기기에선 보관함 전체 읽기, 문제 2). 배터리·화면 끊김. | sweep 뒤 `nextDeadline() <= now`면 `now + 최소 간격`(예: 1분, 실패가 이어지면 늘림)으로 건다. 또는 지우기에 실패한 칸은 다음 시도 시각을 메모리에 두고 그 전에는 마감 시각 계산에서 뺀다. 테스트 `timer_no_busy_loop_when_key_delete_fails`(fake_async로 sweep 횟수 셈). | |
| 2 | A17-Q033, A14-Q033, A18-Q050 | 중간 | app/lib/src/data/secret_store.dart:105-114, app/lib/src/data/expiry_keys.dart:106-109, expiry_engine.dart:183-198·267 | `readAllKeys()`가 `FlutterSecureStorage.readAll()`을 쓴다. 이 함수는 이름만이 아니라 **모든 값을 풀어서** 돌려준다(플러그인 소스 확인: Android `readAllUnsafe`가 항목마다 `decodeRawValue`, iOS는 `kSecReturnData`). 그래서 sweep·`scheduleNext`마다 `id_sign`·`id_dh`·`db_key`·모든 `exp_*` 값이 지울 수 없는 Dart `String`으로 메모리에 퍼진다(PROTOCOL "메모리에 남는 비밀 줄이기"와 어긋남). 또 Android는 **항목 하나만 풀리지 않아도 readAll 전체가 오류**(resetOnError 끔이라 재시도 없음) → `storedBuckets()`가 늘 실패 → `_deleteFinishedBucketKeys`가 조용히 0을 돌려 **끝난 칸 열쇠가 영영 지워지지 않는다**("칸 끝 뒤 열쇠 없음" 약속이 소리 없이 깨짐). | 칸 열쇠 목록을 보관함 값 읽기로 얻지 않는다. 예: 열쇠를 만들 때(`keyForWrite`, 보관함 쓰기 **전**) DB 표 `expiry_key_buckets(bucket)`에 번호를 넣고, sweep은 그 표의 끝난 칸만 `delete`(값 읽기 없음)한 뒤 표에서 뺀다. 시작 때 맞추기의 "고아 열쇠"는 이 표 + 행 칸 번호로 찾고, 보관함 전체 목록이 꼭 필요하면 시작 때 한 번만(실패해도 sweep의 칸 열쇠 지우기는 계속 됨). 테스트 `bucket_key_deleted_even_if_secret_list_fails`, `sweep_does_not_read_all_secret_values`(가짜 보관함이 readAll 호출 수를 셈). | |
| 3 | A15-Q072, A15-Q065 | 낮음 | app/lib/src/data/repos/session_repo.dart:156-171, envelope_store.dart:198-247 | `SessionRepo.insert`가 옛 보내기 후보를 받기 전용으로 돌릴 때 **`ver`를 올리지 않는다**(`markReceiveOnly`는 같은 이유로 올림 — 주석과 어긋남). `saveStartedSession`은 상대 잠금 밖에서 불리므로, 같은 상대의 `encryptAndSave`가 옛 세션을 읽어 둔 사이 재연결이 저장되면 그 보내기가 받기 전용 세션에 그대로 저장·발송된다. 직접 확인: retire 뒤 옛 `ver`로 `updateState` → 통과(A4). mk 재사용은 아니지만(판은 한 번만 씀) "받기 전용으로 보내지 않음" 규칙이 깨진다. | `insert`의 retire UPDATE에도 `ver = ver + 1`. `saveStartedSession`도 `withPeerLock` 안에서 부르도록 문서화하거나 함수 안에서 잠근다(잠금 이름은 상대 device_id). 테스트 `retire_bumps_ver_so_stale_send_rejected`. | |
| 4 | A18-Q058, A18-Q067 | 낮음 | app/lib/src/data/high_water.dart:20-46, docs/PROTOCOL.md 9장 | 되감기 막기는 **앱이 본 시각까지만** 지킨다. 앱이 뒤로 간(paused, 최고 시각 저장) 뒤 OS가 앱을 멈춘 채 실제 시간이 흘러 메시지 만료가 지나고, 사용자가 앱을 강제 종료 → 기기 시계를 되감기 → 비행기 모드로 켜면 그 메시지가 다시 보인다(직접 확인 A3: 저장된 최고 시각 이후 만료분이 되살아남). 설계 한계라 S3 코드 잘못은 아니지만 PROTOCOL 9장에 적혀 있지 않고, 서버 시각으로 **올리는** 길도 없다(`lowerHighWaterTo`만 있음). | PROTOCOL 9장에 한계를 적고, S4에 (제안) "서버 응답 시각(왕복 2초 이하)이 최고 시각보다 늦으면 최고 시각을 서버 시각으로 올림"(`raiseHighWaterTo`) 할 일·테스트를 더한다. | |
| 5 | A24-Q012, A24-Q050, A17-Q037 | 낮음 | app/lib/src/data/repos/message_repo.dart:114-146, file_trash_repo.dart:26-44 | 사진 경로 조작 자체는 막힌다(지울 때 b64u 22글자만, 직접 확인: `../outside.txt`·절대 경로 모두 폴더 밖 파일을 지우지 않음). 하지만 `insert`가 `photoName` 모양을 검사하지 않아, S6이 실수로 절대 경로·다른 이름을 저장하면 만료 때 **파일은 남고 file_trash 항목만 조용히 사라진다**(A8: 파일 그대로). 또 22글자 이름이 폴더(디렉터리)면 `deleteSync`가 늘 실패해 file_trash에 영원히 남아 sweep마다 다시 시도한다. | `MessageRepo.insert`에서 `photoName`이 `Storage.mediaFile`이 받는 모양이 아니면 `StorageException('bad_photo_name')`. file_trash에서 디렉터리면 목록에서 빼거나 따로 셈. 테스트 `photo_name_must_be_media_name`. | |
| 6 | A14-Q055, A17-Q085 | 낮음 | app/lib/src/data/bootstrap.dart:101-117 | `db_key`가 없는데 DB가 있으면 DB·media만 지우고 SecretStore의 `id_sign`·`id_dh`·`exp_*`는 남는다(직접 확인 A10: 리셋 뒤 `{first_run_marker, id_sign, id_dh, db_key}`, `loadKeys()`가 신분을 돌려줌). 신분 열쇠는 있는데 identity 행(이름·배달 토큰·등록 상태)·친구는 없는 어긋난 상태라 S4의 "신분 있음/없음" 판정이 헷갈릴 수 있다. | 이 경로에서는 `first_run_marker`를 뺀 SecretStore 항목도 모두 지우고(첫 실행과 같은 "새로 시작") 결과에 `resetReason`을 알린다. 또는 PROTOCOL 13장에 "신분 열쇠는 남김"을 명시하고 S4가 identity 행 없음을 처리하게 한다. 테스트 추가. | |
| 7 | A18-Q063, A18-Q081, A15-Q076 | 낮음 | app/lib/src/data/envelope_store.dart:345-376, session_repo.dart:87-90 | sweep마다 **모든 세션**을 풀고 `restoreSession`(X25519 다시 계산)한다 — sweep은 메시지 만료마다 돌므로 친구가 많으면 느려진다. 또 되살리지 못한 세션이 있으면 sweep마다 `session_restore_failures`가 1씩 늘어(직접 확인 A13: 깨진 세션 1개, sweep 5번 → 5) "실패 개수"가 아니라 "시도 횟수"가 된다. | 건너뛴 열쇠 정리는 하루 한 번(VACUUM처럼 settings에 마지막 시각) 또는 세션 행에 "가장 오래된 건너뛴 열쇠 저장 시각" 열을 두어 7일 지난 세션만 푼다. 실패 개수는 세션 id별로 한 번만 세거나 이름을 "시도 수"로 고친다. | |
| 8 | A18-Q016, A17-Q016 | 낮음 | app/lib/src/data/repos/message_repo.dart:115, outbox_repo.dart:68 | 저장소가 만료 시각의 **위쪽 한계**를 보지 않는다(직접 확인 A14: 10년 뒤 만료 메시지 저장됨). S6의 계산 실수·잘못된 서버 시각 하나로 "정한 시간이 지나면 흔적 없음"이 깨진 행이 생긴다. | `expiresAt > now + 7일 + 여유(예: 10분)`면 `StorageException('expiry_too_far')`(메시지·outbox·pending). 테스트 추가. | |
| 9 | A21-Q025, A17-Q050 | 낮음 | app/lib/src/expiry/expiry_engine.dart:154-158, repos/opk_repo.dart | **쓰이지 않은 opk 비밀 열쇠**가 카드 기한(`valid_until`) 뒤에도 7일 더 DB에 남는다. 기한이 지나면 S2 `receivePrekey`가 거부하므로 쓸 일이 없는 비밀이다(앞으로의 비밀·흔적 남김). 7일 보관이 필요한 것은 "사용됨" 기록뿐이다. | sweep에서 `valid_until <= now AND used_by_sign_pub IS NULL`인 행은 바로 지우거나 `priv = NULL`(CHECK 때문에 행 삭제가 간단). 테스트 `unused_opk_priv_removed_at_valid_until`. | |
| 10 | A18-Q085, A17-Q071 | 낮음 | app/lib/src/data/bootstrap.dart:120-170 | DB를 연 뒤 단계(최고 시각 읽기·`reconcileKeys`·`sweep`·`keeper.save`)에서 예외가 나면 DB가 열린 채 남고 `dbKey`가 메모리에서 지워지지 않는다. S4가 시작 실패 뒤 `run()`을 다시 부르면 같은 파일에 두 번째 연결이 생긴다. | 열기 뒤 단계를 `try/catch`로 감싸 실패 시 `storage.close()`(DB 닫기·열쇠 지우기) 후 다시 던진다. | |
| 11 | A14-Q085, A14-Q119 | 낮음 | app/lib/src/data/bootstrap.dart:110-115, secret_store.dart | 오래가는 보관함 오류(`bad_db_key`, Android Keystore 열쇠 무효화, 플러그인 알고리즘 이전 실패 — resetOnError를 꺼서 플러그인이 스스로 지우지 않음)는 매번 `BootstrapException`이 되어 **앱을 영영 못 켠다**. "일시 오류로 지우지 않음"은 맞지만 사용자가 빠져나갈 길이 없다. | S4.md에 (제안) 시작 실패 화면: "다시 시도"와, 확인을 거친 "처음부터 다시"(첫 실행 지우기 실행)를 둔다. Android 플러그인 이전 실패도 같은 길로. | |
| 12 | A18-Q075, A30-Q118 | 낮음 | app/lib/src/data/high_water.dart, expiry_engine.dart:300-305, docs/stages/S4.md | S3에서는 `HighWaterKeeper.start()`·생명주기 등록과 `ExpiryEngine.onResume()` 연결을 아무도 하지 않는다(파일 주석: "S4에서 화면과 함께 연결"). 그런데 S4.md 할 일에 이 연결이 없다 → 빠지면 최고 시각이 앱 시작 때만 저장되고 resume sweep·VACUUM이 돌지 않는다. | S4.md 할 일에 "Bootstrap 뒤 `highWater.start()` + `WidgetsBinding.addObserver(highWater)`, resumed 때 `engine.onResume()`, 종료 때 `stop/dispose`"와 테스트를 적는다. | |
| 13 | A15-Q072, A23-Q072 | 낮음 | app/lib/src/data/envelope_store.dart:139-192, 345-348 | 봉투 바이트를 커밋 전에 볼 수 있는 길이 API에 남아 있다: `encryptAndSave`는 `encrypt` 콜백이 `sessionSend`를 부르게 하므로 콜백 작성자는 커밋 전 `body`를 손에 쥔다. `saveSentEnvelope`도 잠금 없이 공개돼 있다(ver 확인이 막아 주긴 함, 직접 확인 A5). 또 sweep의 `pruneSkippedKeys`가 상대 잠금을 잡으므로, 상대 잠금 안에서 `engine.sweep()`을 기다리면 교착된다. | `encryptAndSave`가 payload·신분을 받아 안에서 `sessionSend`를 부르게 하고(콜백 없앰) `saveSentEnvelope`는 `@visibleForTesting`/내부로. `withPeerLock` 주석에 "안에서 sweep을 기다리지 말 것"을 적는다. | |
| 14 | A17-Q113 | 낮음 | app/test/data/plaintext_test.dart:77-112 | `no_plaintext_in_db_file_after_sweep`은 **원래 암호화되어 들어가는 평문 표식**만 찾으므로 secure_delete가 꺼져 있어도 통과한다(지운 암호문·행 ID·msg_id·사진 이름이 남는지는 보지 않음). 직접 확인(A1): VACUUM 없이도 지운 행의 nonce·암호문 조각 80개, 행 ID·msg_id·사진 이름 120개가 DB·저널 어디에도 없고 저널은 0바이트 — 지금 동작은 맞다. 테스트가 그것을 지키지 못할 뿐. | 지우기 전에 DB에서 암호문 조각·행 ID·msg_id를 뽑아 두고, sweep 뒤(VACUUM **없이**) 파일 바이트에 없는지 확인하도록 테스트를 강화한다. 친구 지우기(CASCADE)도 같은 방식(A1b 통과). | |
| 15 | A17-Q085, A17-Q111 | 낮음 | app/lib/src/data/db.dart:144-203 | Android 9+는 앱이 정하지 않으면 "호환 WAL"을 켤 수 있다. 코드는 `journal_mode=TRUNCATE`를 다시 읽어 아니면 **열기 실패**로 막으므로 약속은 지켜지지만, 실기기에서 실패하면 앱이 켜지지 않는다. 테스트(ffi)로는 확인할 수 없다. | S12 점검표(실기기)에 "Android·iOS에서 pragma 세 값 확인·앱 시작"을 넣는다(코드는 그대로). | |
| 16 | A30-Q118 | 낮음 | app/pubspec.yaml:35-38 | `sqflite`를 넣으면서 `unorm_dart`의 주석("이름 NFC 정규화…")이 `sqflite` 위로 밀려, 두 의존성의 설명이 뒤섞였다. | 주석을 `unorm_dart` 바로 위로 옮긴다. | |
| 17 | A18-Q064, A18-Q065 | 낮음 | app/lib/src/expiry/expiry_engine.dart:183-198, storage.dart:118-137 | 칸 끝 바로 앞 만료 행을 쓰는 중(`keyForWrite` 뒤 INSERT 전)에 칸 끝을 넘긴 sweep이 돌면, `stillEmpty`가 참이라 열쇠를 지운 뒤 행이 들어갈 수 있다(직접 확인 A11: 순서에 따라 이미 만료된 행 1개가 다음 sweep까지 남음). 행은 이미 만료라 보이지 않고 다음 sweep(마감 시각이 과거라 바로)에서 지워지므로 피해는 없지만, 문제 1과 겹치면 폭주 조건이 된다. | 문제 1을 고치면 충분. 원하면 `insert`의 만료 확인을 트랜잭션 안 INSERT 직전에 한 번 더. | |

## 공격 테스트 결과 (문제 없음으로 확인한 것)

- **만료 뒤 DB 파일 흔적(VACUUM 없이)**: 만료 메시지 40개(본문 300바이트·사진 열쇠·사진 파일) + outbox를 sweep한 직후 `contact.db`·`-journal`·`-wal`·`-shm` 바이트를 뒤짐 → 지운 행의 nonce+암호문 조각 80개, 행 ID·msg_id·사진 이름 120개 모두 **없음**, 저널 0바이트, WAL 없음, 사진 파일 40개 모두 지워짐. secure_delete가 실제로 지운 칸을 덮는다. 친구 지우기(CASCADE)도 이름 암호문·device_id·사진 파일 모두 남지 않음.
- **칸 열쇠**: 칸 끝 sweep 뒤 `exp_<칸>` 없음, 캐시도 비움(`deleteKey`가 보관함 지우기 전에 캐시를 0으로 덮음). 같은 칸 `keyForWrite` 50개 동시 호출 → 값 하나, 돌려받은 배열을 0으로 덮어도 캐시는 멀쩡(복사본을 줌).
- **만료 경계**: `expires_at == now`에서 `messages.get`·`listByRoom`·`earliestExpiry`·`outbox.envelope`·`outbox.all` 모두 숨김, 1ms 전에는 보임, sweep은 `== now`에서 지움, `expiresAt == now` 저장은 `already_expired`로 거부. pending·opk(`valid_until + 7일`)·받기 전용 세션도 SQL `<=`/`>`가 서로 맞물림. 건너뛴 열쇠는 정확히 7일에 지워지고 1ms 전엔 남음.
- **시계**: 앱이 켜진 동안 기기 시계를 3시간 앞으로 갔다가 되감아도 만료 메시지는 계속 숨김(메모리 최고 시각). 저장한 최고 시각 이후 앱이 보지 못한 시간은 문제 4.
- **세션 ver 경쟁**: 같은 판을 읽은 두 `saveSentEnvelope`를 동시에 → 하나만 성공, 다른 하나 `StaleSessionException`, 트랜잭션 전체 되돌림(outbox·메시지 없음). 기존 `concurrent_prune_and_send_no_lost_update`·`envelope_bytes_returned_only_after_commit`도 다시 돌려 통과.
- **`pruneSessionSkipped`(S2 파일에 더한 함수) 안전성**: 지울 것이 없어 `null`을 돌려줄 때 안에서 부르는 `pruned.destroy()`가 원래 세션을 망가뜨리지 않음 — `RatchetState._`가 모든 비밀(DHs·RK·CK·건너뛴 mk)을 새로 복사하므로. 직접 확인: null 경로 뒤에도, 정리한 새 상태를 `destroy()`한 뒤에도 원래 세션으로 건너뛴 메시지가 열림. 입력 세션의 건너뛴 열쇠 개수는 그대로.
- **첫 실행·읽기 오류**: `first_run_marker` 읽기 오류, `db_key` 읽기 오류 → 둘 다 시작 실패, 메시지 행 그대로. 칸 열쇠 하나만 읽기 오류 → 시작 맞추기가 그 칸의 행을 지우지 않음. 보관함 목록 실패 중 sweep → 조용히 넘어감(문제 2의 Android 영향 참고).
- **Android `resetOnError: false`의 영향**(플러그인 소스): 켜 두면 read/readAll/write 실패 때 그 키 또는 **전부**를 지우고 재시도하므로 끈 것이 맞다. 끈 결과 (1) 읽기 실패는 `PlatformException` → `SecretStoreException`으로 올라와 "없음"과 구분됨, (2) 대신 오래가는 오류에서 앱이 갇힘(문제 11), (3) readAll은 항목 하나만 깨져도 전체 실패(문제 2). 쓰기는 `SharedPreferences.apply()`(비동기 디스크 쓰기)라 쓰고 곧바로 전원이 꺼지면 값이 사라질 수 있으나, 결과는 "없음" → DB 리셋·행 지움(데이터 손실 쪽)이라 흔적이 남는 방향은 아님.
- **iOS**: `first_unlock_this_device`·`synchronizable: false`, `deleteAll`은 동기화 여부 둘 다 지움(소스 확인). 백업 제외 Swift 채널은 경로·내용을 로그에 찍지 않음, 폴더를 지웠다 만들면 Bootstrap이 매번 다시 표시.
- **사진 경로 조작**: `../outside.txt`·절대 경로·22글자 아닌 이름 → 폴더 밖 파일을 지우거나 열지 않음(파일이 남는 문제는 5).
- **필드 암호화**: aad `"<표>.<열>:<행 ID>"`의 행 ID는 b64u(`.`·`:` 없음) → 다른 행·열로 옮겨 붙이기 불가(기존 테스트). 칸 열쇠 이름 해석은 `0|[1-9][0-9]{0,15}`만 받아 앞 0·음수·문자 섞임을 무시.
- **로그**: lib/src/data·expiry·platform·core에 `print`·로그 없음. 예외는 종류 낱말만(`StorageException`, `SecretStoreException`, `BootstrapException`, `DbOpenException`).
- **의존성**: `flutter_secure_storage` 11.2.0, `sqflite` 2.4.x, `path_provider` 2.1.7, dev `sqflite_common_ffi`·`fake_async` — lock에 sha256과 함께 고정. `package:cryptography`는 여전히 primitives.dart만 import(S2 테스트 통과).
