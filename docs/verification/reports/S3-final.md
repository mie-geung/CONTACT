# S3 최종 검정 (PR #4, 브랜치 `s3-storage-expiry`)

- 판정: **불통과** — 새로 찾은 중간 문제 1개(아래 F1). 머지하지 않았다.
- 대상 커밋: `a70fcf5` (명세 `docs/stages/S3.md`, 넓은 검정 `docs/verification/reports/S3-wide.md`).
- 검정자는 앞 작업자(개발·넓은 검정·고침)와 따로 코드를 읽고 직접 돌려 확인했다.

## 확인 항목

| 항목 | 결과 | 근거 |
|---|---|---|
| (a) S3.md 완료 기준 | 충족 | 명세 테스트 이름 43개가 모두 `app/test` 에 있음(스크립트로 대조). 평문 표식 검색 테스트(`no_plaintext_in_db_file_before_expiry`·`_after_sweep`·`no_key_after_bucket_end`) 통과. `package:cryptography` import 는 `lib/src/crypto/primitives.dart` 하나뿐 |
| (b) 넓은 검정 중간 2개 실제로 고쳐짐 | 확인 | 1번: `expiry_engine.dart` `_keyRetry`·`_armBackoff`(지우기 실패 칸은 1분부터 두 배, 지난 마감이 남으면 1초부터 두 배, 최대 1시간). 2번: `readAll`/`readAllKeys` 가 lib 에 없음, 칸 목록은 `expiry_key_buckets` 표(행 INSERT 트랜잭션 안에서 먼저 추가, 보관함 삭제 뒤 제거). 낮음 고침 11개도 코드에서 확인 |
| (c) 로컬 검사 | 통과 | `dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음, `flutter test` 173개 모두 통과. 서버는 이 PR에서 바뀌지 않음(CI server 작업도 skipped) |
| (d) CI | 초록 | `a70fcf5`: changes·app·android-build·ios-build·ci-ok success, server skipped |
| (e) 비밀·개인정보·디버그 코드 | 없음 | 바뀐 lib·ios 코드에 print/debugPrint/log/NSLog/TODO 없음. 예외는 종류 낱말만 |
| (f) 사용자 확정 사항 | 어기지 않음 | 화면·디자인 변경 없음, 사라지는 시간 3가지 값 그대로(`CHECK (ttl IN (3600, 86400, 604800))`) |

## 따로 보라고 한 판단

- **넓은 검정 9번 보류(쓰이지 않은 opk 비밀 열쇠를 `valid_until + 7일`까지 둠)**: 타당하다. PROTOCOL 5.3(244줄)이 "hello 의 `server_ts − offset` 이 `valid_until` 이하이면 받는다 — 늦게 처리해도 서버가 받은 시각으로 판단"이라고 정해 두었으므로, 기한 안에 서버에 도착한 hello 를 기한 뒤(최대 봉투 ttl 7일 안)에 처리하려면 비밀 열쇠가 그때까지 있어야 한다. 기한 직후 지우면 정상 연결이 실패한다. 까닭은 PROTOCOL 13장에 적혀 있다.
- **DB 판 번호를 1로 둔 채 표(`expiry_key_buckets`, `sessions.prune_at`)를 바꾼 것**: 타당하다. `app/lib/src/data/db.dart` 는 이 PR에서 처음 생기는 파일이라 main 에도, 어떤 기기에도 1판 DB 가 만들어진 적이 없다(배포 전). 이전 함수를 늘리는 것은 불필요한 복잡도다. 단, **이 PR이 머지된 뒤부터는** 표를 바꿀 때마다 `dbVersion` 을 올리고 `_migrations` 에 함수를 더해야 한다(다음 단계 작업자 주의).

## 새로 찾은 문제

| 번호 | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|
| F1 | 중간 | app/lib/src/expiry/expiry_engine.dart:204-245 (`reconcileKeys`) | **암호화한 열이 없는 메시지 행이 앱을 다시 켤 때마다 지워진다.** 시작 때 맞추기는 "행이 있는데 칸 열쇠가 없는 칸 → 행 삭제"를 칸 번호만 보고 한다. 그런데 `body`·`photo_key` 가 둘 다 NULL 인 메시지(`MessageDraft` 가 허용함 — PROTOCOL 11장 `screenshot`(추가 필드 없음) 줄, `hello` 의 "연결됐어요" 줄처럼 S6 이 내용 없이 넣을 표시 줄)는 칸 열쇠를 만들지 않으므로(`sealExpiring` 을 부르지 않음), 같은 시간 칸에 내용 있는 행이 없으면 그 칸에는 열쇠가 없다 → 다음 시작 때 **아직 만료되지 않은** 행이 지워진다. 직접 확인(임시 테스트, 커밋 안 함): `kind: 'connected'`, body 없음, 3시간 뒤 만료 행을 넣고 껐다 켜면 `messages` 가 0행. "ttl 뒤 사라짐"이 아니라 "재시작하면 사라짐"이 되어 PROTOCOL 11장 표시 줄 동작과 어긋나고, 현재 테스트는 이것을 잡지 못한다. | `reconcileKeys` 에서 열쇠가 없는 칸의 행을 지울 때 **열쇠가 필요한 행만** 지운다: messages 는 `exp_bucket = ? AND (body IS NOT NULL OR photo_key IS NOT NULL)`, outbox 는 그대로(봉투는 늘 암호화). `rowBuckets` 도 같은 조건으로 모으면(내용 없는 행만 있는 칸은 열쇠가 필요 없음) 고아 열쇠 판단과 맞는다. 사진 파일 file_trash 옮기기도 같은 조건. 테스트 `bodiless_row_kept_on_restart`(내용 없는 행은 재시작 뒤에도 남고, 같은 칸의 내용 있는 행은 열쇠가 없으면 지워짐) 추가, PROTOCOL 13장 "칸 열쇠가 없는 행은 … 지운다"에 "암호화한 열이 있는 행"이라고 고침. |

## 고칠 목록 (다음 ②' 고침 작업자)

1. F1 고치기 + 테스트 `bodiless_row_kept_on_restart` + PROTOCOL 13장 문구.
2. 검사(형식·분석·테스트)와 CI 초록 확인 뒤 다시 ④ 최종 검정.

그 밖의 항목(a~f)은 위와 같이 통과했으므로 F1 만 고치면 된다.

## F1 처리 결과 (②' 고침)

- **고침**: `expiry_engine.dart` `reconcileKeys` 는 이제 "열쇠가 필요한 행"(SQL 조건 `messageNeedsKeySql` = `body IS NOT NULL OR photo_key IS NOT NULL`, `message_repo.dart`)만 보고 칸을 모으고, 열쇠가 없는 칸에서도 그런 행만 지운다(사진 파일 file_trash 옮기기도 같은 조건). outbox 는 늘 암호화하므로 그대로 칸 전체.
- **같은 종류 빈틈 훑기**: 칸 열쇠 유무로 행을 지우는 곳은 `reconcileKeys` 하나뿐이다(`sweep` 은 `expires_at` 로만, `deleteByIds`·방/친구 지우기는 ID 로만, bootstrap 의 폴더 삭제는 `db_key` 를 잃었을 때의 설계된 초기화). 읽기(`MessageRepo._row`)는 내용 없는 행을 열쇠 없이도 돌려준다. 다만 열쇠 지우기 판단 `_bucketEmpty` 가 내용 없는 행까지 세어 쓸데없는 열쇠를 남기던 불일치가 있어 같은 조건으로 맞췄다(내용 없는 행만 남은 칸의 열쇠는 시작 때 지움, 행은 남김).
- **테스트 추가** (`app/test/data/expiry_keys_test.dart`): `bodiless_row_kept_on_restart`(열쇠가 없는 칸의 내용 없는 행은 재시작 뒤에도 남고, 같은 칸의 내용 있는 행·outbox 는 열쇠가 없으면 지워지며, 만료 시각이 지나면 sweep 이 지움), `bodiless_only_bucket_orphan_key_removed`. 두 테스트 모두 고치기 전 코드에서는 실패함을 확인했다. 테스트 도우미 `draft(body: null)` 로 내용 없는 행을 만들 수 있게 했다.
- **PROTOCOL 13장**: 시작 때 맞추기와 "칸 열쇠가 없는 행" 문장을 "암호화한 열이 있는 행"으로 고치고 내용 없는 표시 줄 규칙을 적었다((제안)).
- 로컬 검사: 형식 0 변경, analyze 문제 없음, `flutter test` 175개 통과. 이어서 main(S1b 머지, `e2d65be`)을 합쳤다 — 결과는 이 PR 의 커밋·CI 참고.
