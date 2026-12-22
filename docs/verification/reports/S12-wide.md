# S12 넓은 검정 보고 (PR #18, 브랜치 `s12-release`)

- 대상: **코드 전체**(S12.md 계획 확인 1번 — ③ 넓은 검정의 범위를 "전부"로). 브랜치 머리 03634dc, main(2206c84 위) 이 브랜치보다 앞서 있지 않아 합치기는 필요 없었다. 이번 PR 의 차이(`git diff origin/main...origin/s12-release`, 22개 파일)는 한 줄씩 읽었고, 그 밖의 코드는 아래 "우선 본 것" 순서로 읽었다.
- 기준: `docs/verification/PERSPECTIVES.md`(30부분 × 120질문), `docs/stages/S12.md`, CLAUDE.md, PLAN·PROTOCOL·THREAT_MODEL·SECURITY_REVIEW·release.md·USER_TODO·proposed_ui·device_checklist·`server/deploy/README.md`, `web/contact/*.html`.
- 검정자는 개발자 설명을 믿지 않고 직접 읽고 시험했다. 시험용 코드는 모두 `/tmp/s12-wide/` 에서 만들고 돌렸으며 커밋하지 않았다. 앞 단계 넓은·최종 검정(`docs/verification/reports/S0~S11b`)이 이미 깊게 본 부분은 그 결론이 지금 코드에도 맞는지(바뀐 곳이 없는지)를 확인하고, **여러 단계에 걸친 것**(만료 흔적·로그·지우기·빌드·배포·문서와 실제 동작)을 새로 봤다.
- 저장소가 공개이므로 이 보고서에도 실제 값·개인 정보는 적지 않았다.

## 로컬 검사와 CI

- app: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed` 210파일 변경 없음, `flutter analyze` 문제 없음, `flutter test` **769 통과**·27 건너뜀(e2e).
- e2e: 실제 Go 서버(`-web-dir web`, CI 와 같은 설정 파일)를 켜고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **27 통과**. 그 동안 서버 로그는 시작·종료 단계·권한 경고뿐(요청마다 남는 줄 0개 — 청소 건수 줄도 없음, 보안 점검 1번 고침 확인).
- server: `gofmt -l` 없음, `go vet ./...` 통과, `go test -race ./...` 모든 패키지 통과.
- web: `node --test web/test/*.test.mjs` 9 통과.
- CI(03634dc): `changes`·`web`·`server`·`app`·`e2e`·`android-build`·`ios-build`·`ci-ok` **모두 success**. 즉 Android 디버그·가짜 Firebase·값 없는 릴리스 실패·릴리스 APK(R8, 디버그 서명), iOS 디버그·릴리스 no-codesign(가짜 값으로 "Check release values" 통과), govulncheck 가 모두 초록.

## 직접 시험(재현)

| # | 시험 | 결과 |
|---|---|---|
| R1 | iOS 값 검사 스크립트 `app/tool/check_release_defines.sh` 를 dash 로 10가지 입력 | 정상 값 0, 메일 없음 1, http 1, 앞 공백 1, 뒤에 빈 값으로 덮음 1, 쓰레기 항목 섞임 0(무시), Debug·소문자 `release` 0(건너뜀). 경로 붙은 서버 0(앱이 "설정 오류"로 막음 — 명세가 허용한 느슨함). 좋음 |
| R2 | 빌드 검사(Gradle 정규식·iOS `case`) 와 앱 `parseSupportEmail` 을 같은 주소로 비교(`/tmp/s12-wide/email/email_test.dart`) | `support@example.com.`(끝 점)·`"support@example.com"`(따옴표째)·`support@exa_mple.com`·`support@example.c`·`o'brien@example.com` 은 **빌드는 통과, 앱은 거절 → 신고 기능이 소리 없이 숨음**(문제 6) |
| R3 | `DynamicUser=yes` + `StateDirectory=contact` 의 실제 배치(`/var/lib/contact` → `private/contact` 심볼릭 링크)를 흉내 내 README 명령 실행 | `du -sh /var/lib/contact` = **0**, `ls -ld` = `lrwxrwxrwx`(README 가 기대하는 `drwx------` 아님)(문제 4) |
| R4 | 옛 USER_TODO(origin/main) 의 따옴표·코드 글 298개가 새 USER_TODO·proposed_ui·device_checklist·release.md 에 있는지 | 40개 없음 — 38개는 ☑ 로 끝난 CI 빌드 확인 항목의 파일 이름·가져온 판 번호, 1개는 바뀐 GitHub Pages 기본값. **1개는 빠진 확인 항목**("모두 지우기 뒤 다시 친구를 연결하면 알림이 다시 오는지")(문제 8). (물음)·"결정 필요" 13개는 모두 1.1절에 있음 |
| R5 | 추적 파일·전체 히스토리에서 메일 주소·개인 열쇠·API 키·서명 비밀번호·`DEVELOPMENT_TEAM` 찾기 | 예시·시험용 주소와 시험 코드의 PEM 글자뿐. 실제 비밀 없음. `key.properties`·`*.jks`·`*.p8`·`google-services.json`·`GoogleService-Info.plist`·`server/secrets/` 는 `git check-ignore` 로 막힘 확인 |
| R6 | 서버 로그 호출 전수(`grep` slog·Log·Fprint) | 고정 문구 + 개수·종류 낱말뿐. ID·IP·경로·토큰·내용 없음. SECURITY_REVIEW 2.4 와 같음 |
| R7 | 앱 로그 전수(Dart `print`·`debugPrint`·`log(`·`developer.log`, Kotlin·Swift `Log.`·`print`·`NSLog`·`os_log`) | 0개(만들어지는 `GeneratedPluginRegistrant.java` 의 플러그인 등록 실패 줄만 — 저장소에 없음). 다만 잡히지 않은 예외의 기본 출력 경로는 막혀 있지 않음(문제 13) |
| R8 | iOS 의존 플러그인의 개인정보 매니페스트(`PrivacyInfo.xcprivacy`) | 네이티브 코드가 있는 플러그인 모두 있음, Runner 자체 Swift 는 "이유가 필요한 API" 를 쓰지 않음, iOS SQLite 는 시스템 라이브러리(sqflite_darwin). 문제 없음 |

## 우선 본 것과 결론

| 항목 | 결론 |
|---|---|
| 암호·프로토콜 | 원시 연산은 `cryptography`·Go 표준만, 난수는 `Random.secure()`·`crypto/rand`, 서명 바이트·맥락 문자열은 앱↔서버 시험 벡터로 묶임, 배달 토큰은 상수 시간 비교 + 없는 기기도 가짜 해시. S2·S1a·S1b 결론이 지금 코드와 같음. 새 문제 없음. 다만 "보낸 사람을 모른다"는 문서의 약속이 IP·시각 맞추기를 빼먹음(문제 3) |
| 서버 인증·요청 제한·DoS | 헤더 정확히 한 번·엄격 b64u·±5분·서명 뒤 nonce 기록, HTTP 시간 제한(헤더 5초·읽기 30초·쓰기 60초·유휴 120초·헤더 16KiB), `ErrorLog` 고정 문구, IP(/64·/48)·받는 사람·전체 제한. 바뀐 곳 없음 |
| 만료 "흔적 없음"(앱·서버·알림·파일·로그·백업) | 서버 청소 30초·WAL TRUNCATE 10분·secure_delete, 청소 건수 로그 없앰(확인), 알림 TTL·`apns-expiration`·Android `setTimeoutAfter`, 앱 만료 열쇠 통·사진 파일 암호문·임시 파일 지움, 백업 제외(Android 규칙 전부·iOS 속성). **로그 보관 7일 설정이 실제로는 몇 주까지 남김**(문제 1), 서버의 누적 번호(문제 15) |
| 모두 지우기 | 표시 파일 → 서버 기기 삭제 → 기기 안 전부 → 토큰 버림 순서 그대로. Firebase 설치 ID 는 남음(문제 10) |
| 앱 잠금·사진 | S11b·S7 고침 그대로(바뀐 곳 없음) |
| 처리방침 ↔ 실제 | 서버 표 4개·열 이름이 `store.go` 와 정확히 같음, 받으면 바로 지움(봉투 ack·사진 DELETE) 맞음, 신고 문장 맞음. 알림 시각·Firebase 설치 ID 가 빠짐(문제 11) |
| 릴리스 빌드 | Gradle `preReleaseBuild` 가 검사를 기다림(appbundle 도 같은 작업), 오류에 값 없음. iOS 첫 빌드 단계가 Release 에서만 검사. CI 양쪽 초록. 느슨한 메일 규칙(문제 6), 디버그 키 경고 없음(문제 7) |
| 서명 설정 누출 | 값은 `key.properties`(무시됨)에서만, 오류에는 빠진 이름만. 문제 없음 |
| 스토어 라벨·글·수출 | 라벨 제안은 THREAT_MODEL·처리방침과 대체로 같음. **수출 규정(암호 사용) 안내가 어디에도 없음**(문제 2). 스토어 글 "누가 보냈는지 알 수 없다"(문제 3) |
| USER_TODO 다시 묶기 | 결정 물음은 하나도 빠지지 않음(R4). 실기기 확인 한 줄 빠짐(문제 8), 절 순서(문제 9) |
| 배포 문서 | systemd 보호·LoadCredential·Bot Fight Mode·`trust_cf_header`·SD 카드 통째 백업 금지 좋음. journald(문제 1), DynamicUser 경로(문제 4), cloudflared 열쇠 파일(문제 5) |

## 확인한 부분과 관점 수

30부분 × 120질문 = **3,600개 관점을 모두 확인**했다(해당 없음 포함). "해당 있음"은 그 부분에서 질문이 실제 코드·문서에 걸리는 것, "해당 없음"은 그 부분과 무관한 질문(예: 서버 부분의 Q087 디자인, 앱 화면 부분의 Q011 SQL 주입).

| 부분 | 해당 있음 | 해당 없음 | 문제 |
|---|---|---|---|
| A01 서버 기기 등록·삭제 | 38 | 82 | 15 |
| A02 서버 요청 서명 | 34 | 86 | — |
| A03 서버 봉투 보내기 | 40 | 80 | 3 |
| A04 서버 가져오기·확인 삭제 | 36 | 84 | 3 |
| A05 서버 만료 청소 | 30 | 90 | 1·15 |
| A06 서버 사진 blob | 36 | 84 | — |
| A07 서버 초대 | 32 | 88 | 3 |
| A08 서버 웹 페이지·정적 페이지 | 34 | 86 | 11·12 |
| A09 서버 실시간 연결 | 32 | 88 | 3 |
| A10 서버 요청 제한·남용 | 30 | 90 | — |
| A11 서버 알림 발송 | 30 | 90 | — |
| A12 서버 SQLite | 30 | 90 | 15 |
| A13 서버 설정·시작·배포 파일 | 44 | 76 | 1·4·5·16 |
| A14 앱 열쇠 | 30 | 90 | — |
| A15 앱 X3DH·Ratchet | 30 | 90 | — |
| A16 앱 봉투 | 28 | 92 | 3 |
| A17 앱 기기 DB | 32 | 88 | — |
| A18 앱 사라지기 엔진 | 34 | 86 | — |
| A19 앱 서버 클라이언트 | 32 | 88 | — |
| A20 앱 처음 켜기 | 30 | 90 | 13 |
| A21 앱 친구 연결 | 34 | 86 | — |
| A22 앱 대화 목록 | 26 | 94 | — |
| A23 앱 대화방 | 34 | 86 | — |
| A24 앱 사진 | 34 | 86 | — |
| A25 앱 시간 변경 | 26 | 94 | — |
| A26 앱 캡처 막기 | 28 | 92 | — |
| A27 앱 알림 | 34 | 86 | 8·10·11 |
| A28 앱 차단·신고·잠금·설정 | 38 | 82 | 6·10·12 |
| A29 앱 언어·디자인 | 30 | 90 | — |
| A30 CI·빌드·의존성·문서 | 72 | 48 | 2·3·6·7·8·9·14·16·17·18 |
| **합계** | **1,000** | **2,600** | 18 |

## 문제 목록

심각도: **높음 0 · 중간 3 · 낮음 15**

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A13-Q050, A13-Q035, A05-Q050, A30-Q118 | **중간** | server/deploy/README.md:213-222(7절), 255(`--vacuum-time`) | **로그 보관 "7일"이 실제로는 지켜지지 않는다.** journald 의 `MaxRetentionSec=` 은 **다 쓴(보관된) 일지 파일만** 통째로 지운다. 지금 쓰고 있는 파일은 `MaxFileSec=`(기본 **1달**)이나 크기 한도에 닿아야 넘겨지는데, 요청마다 줄을 남기지 않는 조용한 라즈베리파이에서는 크기로 넘겨질 일이 거의 없다. 그래서 오류 줄(알림 발송 실패 등 — "그 무렵 무언가 오갔다")이 **최대 약 5주** 남는다(1달 + 7일). `journalctl --vacuum-time=7d` 도 같은 규칙(보관된 파일만). 또 rsyslog 가 깔린 OS 판이면 같은 줄이 `/var/log/syslog`·`daemon.log` 에 따로 복사돼 logrotate(보통 주 1회 × 4) 동안 남는데, README 는 이를 확인하라고 하지 않는다. 7절의 목적("가장 긴 방 시간보다 오래 두지 않는다")과 THREAT_MODEL·USER_TODO 1.2 의 약속이 문서대로 해도 이루어지지 않음. | 설정에 `MaxFileSec=1day` 를 함께 넣는다(`[Journal]\nMaxRetentionSec=7day\nMaxFileSec=1day\n`). 확인 명령 `journalctl --header \| grep -i 'head timestamp'`(가장 오래된 줄이 7일 안인지)·`systemctl is-active rsyslog`(active 면 `sudo apt purge rsyslog` 또는 그 보관 설정을 7일로) 을 7절에 보탠다. `TestDeploy…` 에 README 의 설정 줄에 `MaxFileSec` 가 있는지 검사를 더해도 좋다 |
| 2 | A30-Q110, A30-Q031 | **중간** | docs/release.md:55-70(4절)·133-(7절), app/ios/Runner/Info.plist, docs/USER_TODO.md 1.1·5절 | **수출 규정(암호 사용 신고) 안내가 어디에도 없다.** 앱은 운영체제 암호가 아닌 자체 종단간 암호(X25519·XChaCha20-Poly1305 등, `cryptography` 패키지)를 쓴다. App Store Connect 는 빌드를 올릴 때마다 "암호를 쓰는가 / 면제 대상인가"를 묻고, 답하기 전에는 TestFlight 빌드가 "수출 규정 정보 누락"으로 멈춘다. 표준 알고리즘만 써서 대개 대량 시장 면제로 갈 수 있지만, 그때 필요한 서류(미국 BIS 연간 자체 분류 보고 여부, 프랑스 배포 신고 등)를 사용자가 판단해야 한다. `Info.plist` 에 `ITSAppUsesNonExemptEncryption` 도 없다. S12 목표("사용자가 계정 일만 하면 출시")에 빠진 한 단계. | release.md 4절에 "수출 규정" 항목(무엇을 쓰는지 — 표준 알고리즘·종단간 메시지 암호, App Store Connect 질문에 답하는 법, 연간 보고는 사용자·전문가 확인)을 (제안)으로, USER_TODO 1.1 에 "수출 규정 답 정하기" 물음, 5절 출시 단계에 한 줄. 답이 정해지면 `Info.plist` 에 `ITSAppUsesNonExemptEncryption`(그 답대로)을 넣어 매번 묻지 않게. Play 는 따로 묻지 않지만 같은 판단이 적용됨을 함께 적는다 |
| 3 | A30-Q056, A03-Q053, A04-Q053, A09-Q053, A16-Q053, A07-Q053 | **중간** | docs/THREAT_MODEL.md:12·20·22, docs/release.md:101·118 | **"서버·Cloudflare 는 누가 보냈는지 모른다"가 IP·시각 맞추기를 빼먹었다.** 봉인은 **저장된** 봉투에서 보낸 사람을 숨길 뿐이다. 서버를 고친 운영자(THREAT_MODEL 2절이 "메모리를 본다"고 적은 공격자)나 TLS 를 푸는 Cloudflare 는 요청마다 IP 와 함께 ① 서명 요청(가져오기·실시간 연결)의 `X-Contact-Device`(= 보내는 사람의 기기 ID) ② 보내기 요청의 `to`(받는 기기 ID)를 본다. 같은 IP·비슷한 시각이면 "A 기기가 B 기기에게 보냄"을 바로 잇는다 — 연락 관계가 드러난다. 또 2절 서버 행의 "서버가 아는 것은 … 뿐" 목록에 `sign_pub`·초대(`owner_id`·만든 시각)·`last_seen_day`·`next_seq` 가 빠졌다. 스토어 글은 "The server can't … see who sent them"/"누가 보냈는지 알 수도 없어요"라고 단정한다. THREAT_MODEL 머리말("앱 안내·처리방침·스토어 글이 이 문서보다 큰 약속을 하면 안 된다")과 어긋남. 처리방침은 "저장하지 않는다(doesn't store)"라 맞음. | THREAT_MODEL 1절 "누가 누구와" 행을 "서버는 보낸 사람을 **저장하지 않는다**(봉인). 다만 서버를 고친 운영자나 Cloudflare 는 IP·시각으로 짐작할 수 있다"로, 2절 서버·Cloudflare 행과 3절 "서버와 통로가 아는 것"에 같은 문장 + 빠진 열. 스토어 글을 "The server can't read your messages and doesn't keep who sent them."/"서버는 메시지를 읽을 수 없고, 누가 보냈는지 남기지 않아요."(초안)로. (설계 대응 — 보내기를 실시간 연결과 다른 연결로 늦춰 보내기 등 — 은 v1.1 (제안)) |
| 4 | A13-Q118, A13-Q050, A13-Q036 | 낮음 | server/deploy/README.md:79·254·263-264 | `DynamicUser=yes` 에서는 `StateDirectory=contact` 가 실제로 **`/var/lib/private/contact`** 에 만들어지고 `/var/lib/contact` 는 그쪽을 가리키는 심볼릭 링크다(R3). ① 확인 명령 `ls -ld /var/lib/contact # drwx------` 는 `lrwxrwxrwx` 를 보여 사용자를 헷갈리게 함 ② `du -sh /var/lib/contact` 는 0 ③ 백업 원칙 "꼭 해야 하면 `/var/lib/contact` 를 뺀다"대로 하면 백업 도구가 링크만 빼고 **진짜 DB·사진 폴더(`/var/lib/private/contact`)는 백업에 넣는다** — 약속을 지키려는 바로 그 지시가 효과가 없음. | ① `sudo ls -ld /var/lib/private/contact`(0700) ② `du -sh /var/lib/contact/` 또는 `/var/lib/private/contact` ③ 10절에 "실제 위치는 `/var/lib/private/contact` — 백업에서 이 경로를 뺀다" |
| 5 | A13-Q031, A13-Q036, A13-Q118 | 낮음 | server/deploy/README.md:186-192(5절)·266(10절), server/deploy/cloudflared-config.example.yml:4 | `cloudflared tunnel login` 은 **계정 인증서 `~/.cloudflared/cert.pem`**(그 도메인의 터널·DNS 를 만들고 지울 수 있음)을, `tunnel create` 는 **`~/.cloudflared/<TUNNEL_ID>.json`** 을 사용자 홈에 만든다. README 는 그 JSON 을 예시 설정이 가리키는 `/etc/cloudflared/` 로 옮기라는 말·권한(0600 root)·cert.pem 을 설치 뒤 지우거나 옮기라는 말이 없고, 10절 비밀 목록에도 cert.pem 이 없다. 따라 하면 서비스가 열쇠 파일을 못 찾아 실패하거나, 사용자가 홈 폴더를 통째로 백업·복사하면서 계정 인증서가 퍼질 수 있다. | 5절에 `sudo install -m 0600 -o root -g root ~/.cloudflared/<TUNNEL_ID>.json /etc/cloudflared/` 와 "설치가 끝나면 `~/.cloudflared/cert.pem` 은 비밀번호 관리자로 옮기고 Pi 에서 지운다(터널을 바꿀 때만 필요)", 10절 비밀 목록에 cert.pem |
| 6 | A30-Q112, A28-Q109, A30-Q113 | 낮음 | app/android/app/build.gradle.kts:92, app/tool/check_release_defines.sh:38-41, app/lib/src/config.dart:102-110 | 빌드 검사의 메일 규칙이 앱보다 느슨해, **끝 점·따옴표째·밑줄 도메인·한 글자 최상위 도메인** 같은 실수가 빌드를 통과하고 앱은 `parseSupportEmail` → null → **신고 기능이 소리 없이 숨는다**(R2). 서버 주소는 앱이 "설정 오류" 화면으로 크게 알리므로 느슨해도 되지만(명세), 메일은 실패가 조용해 S11b 넓은 검정 13번이 막으려던 상황이 남는다. Gradle 은 값의 앞뒤 공백을 지우고 iOS 스크립트는 안 지우는 차이도 있음(iOS 는 실패 쪽이라 안전). | 두 검사의 메일 규칙을 앱의 `_emailShape`(`^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$`, 254자 이하)와 같게(sh 는 `grep -Eq`). `release_test.dart` 에 R2 의 다섯 주소가 스크립트에서 실패하는 시험, Gradle 정규식 글자가 앱 정규식과 같은지 보는 시험 |
| 7 | A30-Q112, A30-Q118 | 낮음 | app/android/app/build.gradle.kts:165-170 | 명세 "key.properties 가 없으면 디버그 키 + **경고**"인데 경고가 없다. 업로드 키를 깜빡한 사람이 `flutter build appbundle --release` 가 조용히 성공한 AAB 를 Play 에 올렸다가 거절당해야 안다. | `uploadKey == null` 이고 릴리스 작업일 때 `logger.warn("key.properties 가 없어 디버그 키로 서명합니다 — Play 에 올릴 수 없음(docs/release.md 3절)")`(예: `checkContactReleaseDefines` 의 `doLast` 안) |
| 8 | A27-Q050, A30-Q118 | 낮음 | docs/device_checklist.md:121-124(9절)·143-148(12절) | USER_TODO 다시 묶기에서 **확인 항목 하나가 빠졌다**(R4): 옛 USER_TODO 8절 PR #15 줄의 "실제 기기에서 **모두 지우기 뒤 다시 친구를 연결하면 알림이 다시 오는지**"(S11a 넓은 검정 8번 고침 — `deleteToken`·`unregisterForRemoteNotifications` 뒤 새 토큰 등록). 빌드 확인은 ☑ 로 지웠지만 실기기 동작 줄은 어디에도 옮겨지지 않음. | device_checklist 12절에 "모두 지우기 → 이름 → 친구 다시 연결 → 앱을 뒤로 보내고 상대가 보냄 → 알림이 온다(Android·iPhone)" 한 줄 |
| 9 | A30-Q118, A30-Q092 | 낮음 | docs/USER_TODO.md:7-13·37 | 완료 기준 "위에서부터 차례로 할 수 있는 목록"인데 표의 순서(3 = 4절 배포, 4 = 3절 실기기)와 절 번호가 어긋나 위에서부터 읽으면 실기기 확인(서버가 있어야 함)이 배포보다 먼저 나온다. 1.2 는 "PLAN 6장"이라면서 S12 결정(청소 건수·로그 7일)도 섞음. | 절을 할 순서대로 다시 번호 매기기(3 배포, 4 실기기) 또는 3절 머리에 "4절 배포 뒤에" 한 줄. 1.2 의 S12 항목에 "(S12 보안 점검)" 출처 표시 |
| 10 | A28-Q050, A27-Q053, A28-Q054 | 낮음 | app/android/app/src/main/kotlin/app/mie/contact/PushChannel.kt:190-210, docs/THREAT_MODEL.md:46·54 | "모두 지우기"는 FCM **토큰**만 지운다(`deleteToken`). Firebase 설치 ID(FID, 앱 파일 폴더의 `PersistedInstallation…json` 과 Google 서버의 기록)는 남아, 지운 뒤 다시 시작한 앱의 새 토큰이 같은 FID 아래 나온다 — Google 은 "지우기 전과 뒤가 같은 설치"임을 안다. 처리방침·THREAT_MODEL 은 이를 말하지 않는다. | `FirebaseInstallations.getInstance().delete()` 를 `deleteToken` 다음에 부른다(실패는 무시, 다음 시작에 새 FID). 또는 THREAT_MODEL 3절 "모두 지우기" 줄에 "Android 의 Firebase 설치 ID 는 앱을 지울 때까지 남음" 한 줄. 실기기 확인 줄 |
| 11 | A08-Q054, A27-Q054 | 낮음 | web/contact/privacy.html:50(영)·107 부근(한) | 처리방침이 Apple·Google 에 대해 "알림 토큰을 본다"만 적고, THREAT_MODEL 3절에 있는 ① **언제 알림이 갔는지(시각)** 를 안다 ② Android 는 Firebase Installations 에 설치 ID 를 만든다(그리고 문제 10)를 빠뜨렸다. THREAT_MODEL 머리말 "처리방침이 이 문서와 같은 말이어야" 와 어긋남. | (초안) 문장 보탬: "They can see when a notification is sent to your phone. On Android, Google's Firebase also creates an installation ID for the app." / 한국어 같은 뜻. USER_TODO 1.1 14번(처리방침 최종 문구)에 포함 |
| 12 | A28-Q109, A08-Q118 | 낮음 | web/contact/support.html:24-31(영)·같은 한국어 목록 | 지원 페이지 "자주 묻는 것"에 **신고하는 법**이 없다(차단만 있음). 지원 주소는 스토어에 올리는 주소라, 사용자 생성 콘텐츠 심사(1.2)에서 신고 수단을 찾는 사람이 먼저 보는 곳. | "How do I report someone? In a chat, tap their name, then Report, pick the messages and send the email." / "신고는 어떻게 하나요? 대화방 위 이름 → 신고 → 글 고르기 → 메일 보내기."(초안, arb 의 `contactMenuReport` 이름과 같게) |
| 13 | A20-Q035, A30-Q028, A30-Q038 | 낮음 | app/lib/main.dart(전역 오류 처리 없음), docs/SECURITY_REVIEW.md:44-48(2.4) | 로그 전수는 "우리가 부르는 출력"만 셌다. 잡히지 않은 Flutter·Dart 예외는 릴리스에서도 엔진이 기본으로 logcat/os_log 에 예외 글을 찍는다(`FlutterError.onError` 기본·`PlatformDispatcher.onError` 없음). 지금 읽은 경로(봉투·페이로드·사진 메타 해석)는 모두 try 안이라 실제 내용이 찍히는 길은 찾지 못했지만, `FormatException` 처럼 원문 조각을 메시지에 담는 예외가 앞으로 새 코드에서 새면 막는 장치가 없다. | 릴리스(`kReleaseMode`)에서 `FlutterError.onError` 와 `PlatformDispatcher.instance.onError` 를 "종류 이름만 남기거나 아무것도 찍지 않음"으로 바꾼다. SECURITY_REVIEW 2.4 에 이 경로를 적는다 |
| 14 | A30-Q117, A30-Q120 | 낮음 | .github/workflows/ci.yaml(모든 `uses:`) | 저장소가 공개가 됐는데 남이 만든 동작(`dorny/paths-filter@v3`·`subosito/flutter-action@v2`·`gradle/actions/setup-gradle@v4` 등)이 바뀔 수 있는 태그로 걸려 있다. 권한은 읽기뿐이고 비밀이 없어 피해는 작지만, 태그가 바뀌면 CI 가 몰래 다른 코드를 돌린다(`changes` 결과를 꾸며 검사를 건너뛰게 할 수도). | 커밋 SHA 로 고정(`uses: dorny/paths-filter@<sha> # v3.x`) + Dependabot(github-actions) 으로 올리기 |
| 15 | A12-Q049, A01-Q053, A05-Q050 | 낮음 | server/internal/store/store.go:146-191(`next_seq`·`AUTOINCREMENT`), web/contact/privacy.html:33 | 서버가 만료 뒤에도 남기는 누적 번호: `devices.next_seq`(이 기기가 지금까지 받은 봉투 수)와 `sqlite_sequence`(서버 전체 봉투 수). 내용·상대·시각은 없지만 "이 기기가 얼마나 많이 받았는지"가 기기 기록이 지워질 때(모두 지우기·90일)까지 남는다. 처리방침 표에 열 이름은 있으나 뜻은 없다. | THREAT_MODEL 3절 "받는 쪽과 크기"에 한 줄("기기별 받은 봉투 누적 수"), 처리방침 표 아래 설명에 `next_seq` 뜻(초안). 설계 변경(번호를 무작위 간격으로)은 v1.1 (제안) |
| 16 | A13-Q031, A30-Q031 | 낮음 | .gitignore:14-27, server/deploy/README.md:131(`service-account.json`) | FCM 서비스 계정 JSON(Firebase 가 `<project>-firebase-adminsdk-….json` 이름으로 내려줌, README 는 `service-account.json`)은 `.gitignore` 에 없다. 저장소 폴더 안에 내려받아 `git add -A` 하면 공개 저장소에 비밀 열쇠가 올라간다(`.p8` 은 막혀 있음). | `.gitignore` 에 `*firebase-adminsdk*.json`·`service-account*.json`·`fcm.json` |
| 17 | A30-Q118 | 낮음 | docs/release.md:58·62, docs/USER_TODO.md:4절 | 4절 2번은 "팀 ID 는 공개 저장소에 커밋하지 않는다"고 하고, 5번·USER_TODO 4절은 같은 팀 ID 를 `web/.well-known/apple-app-site-association`(저장소 안, 그리고 웹에 공개되는 파일)에 넣으라고 한다. 팀 ID 는 비밀이 아니다(AASA·앱 서명에 공개됨). 사용자가 AASA 를 커밋해도 되는지 헷갈림. | "팀 ID 는 비밀이 아니다(AASA 에 공개됨). `DEVELOPMENT_TEAM` 을 커밋하지 않는 까닭은 다른 사람의 빌드가 내 팀으로 서명하려다 실패하지 않게 하기 위함" 으로 고쳐 쓰고, AASA·assetlinks 를 커밋해도 됨을 적는다 |
| 18 | A30-Q113, A30-Q120 | 낮음 | .github/workflows/ci.yaml("값 없는 릴리스 빌드는 실패해야 함"), app/test/release_test.dart:81-88 | Gradle 검사의 실패 경로는 CI 에서 "메일 빠짐" 하나만 확인한다. 서버 값 빠짐·`http://` 는 Gradle 에서 한 번도 돌려 보지 않고, Dart 시험은 Gradle 파일 글자만 본다(iOS 스크립트는 Dart 시험이 직접 돌림 — 좋음). | CI 단계에 `--dart-define=CONTACT_SERVER=http://…`(메일 있음) 실패 확인 한 번 더(컴파일 전에 멈추므로 빠름) |

## 고칠 목록(② 고침 작업자용)

1. (중간) journald `MaxFileSec=1day` + rsyslog 확인 + 확인 명령(문제 1).
2. (중간) 수출 규정 안내·USER_TODO 물음·`ITSAppUsesNonExemptEncryption`(답이 정해진 뒤)(문제 2).
3. (중간) THREAT_MODEL·스토어 글의 "보낸 사람" 문장과 서버가 아는 것 목록(문제 3).
4. (낮음, 문서) DynamicUser 실제 경로(4), cloudflared 열쇠 파일·cert.pem(5), 실기기 확인 한 줄(8), USER_TODO 절 순서(9), 처리방침 알림 시각·FID(11), 지원 페이지 신고(12), 누적 번호 설명(15), 팀 ID 설명(17).
5. (낮음, 코드·빌드) 빌드 검사 메일 규칙을 앱과 같게 + 시험(6), 디버그 키 경고(7), 모두 지우기 때 FID 지우기 또는 문서(10), 릴리스 전역 오류 처리(13), CI 동작 SHA 고정(14), `.gitignore` 서비스 계정 JSON(16), CI 의 Gradle http 실패 확인(18).

## 처리 결과 (② 고침)

중간 3개는 모두 고쳤고, 낮음 15개 가운데 14개를 고쳤다. 1개(15번)는 문서로 밝히고 설계 변경은 미뤘으며, 14번의 Dependabot 부분은 사용자 결정으로 남겼다. 고침은 모두 이 표를 더한 커밋과 같은 커밋에 들어 있다(CI 를 고치느라 뒤 커밋이 생기면 아래에 적는다).

| 번호 | 심각도 | 처리 | 무엇을 했는지 | 시험 |
|---|---|---|---|---|
| 1 | 중간 | **고침** | `server/deploy/journald-contact.conf`(새 파일, `MaxRetentionSec=7day` + `MaxFileSec=1day`)를 README 7절이 설치하게 함. 두 줄이 모두 필요한 까닭, rsyslog·syslog-ng·`/var/log/syslog` 확인과 대처, 며칠 뒤 가장 오래된 줄 확인 명령을 보탬. SECURITY_REVIEW 5번·USER_TODO 1.2·3절도 맞춤 | `TestDeployJournaldRetention`(설정 두 줄, README 가 그 파일을 쓰고 rsyslog 확인이 있으며 옛 printf 명령이 없음) |
| 2 | 중간 | **고침(사용자 결정으로 남김)** | release.md 4.1절 "수출 규정" — 쓰는 알고리즘(공개 표준만, 자체 종단간 암호)·App Store Connect 질문·사용자가 정할 것(답, 연간 보고·국가 신고)·Play 도 같은 판단. USER_TODO 1.1 **18번 물음**, 5절 출시 단계에 한 줄. `ITSAppUsesNonExemptEncryption` 은 답을 몰래 고르지 않으려고 **일부러 넣지 않음**(답이 정해진 뒤 넣는 법을 적음) | 문서 |
| 3 | 중간 | **고침** | THREAT_MODEL 1절 "누가 누구와"(저장하지 않음 + IP·시각·기기 ID 로 짐작 가능), 2절 서버 운영자·Cloudflare 행(저장하는 것 전체 목록: `sign_pub`·`last_seen_day`·`next_seq`·초대 `owner_id` 포함, 못 막는 것), 3절 "IP·시각으로 연락 관계 짐작" 항목(`X-Contact-Device`·`to`, v1.1 설계 대응 (제안)). 스토어 글 en/ko 를 "doesn't keep who sent them"/"누가 보냈는지 남기지 않아요"로, 7절 서버가 갖는 것 목록 보탬. 처리방침에도 같은 뜻의 (초안) 한 줄(영·한) | `privacy_page_admits_timing_and_firebase_id`(웹) |
| 4 | 낮음 | **고침** | README 4절에 진짜 위치 `/var/lib/private/contact` 설명, 확인 명령을 진짜 폴더(0700)·바로가기(lrwxrwxrwx) 둘로, 9절 `df`·`du` 를 진짜 위치로, 10절 백업 제외 경로를 `/var/lib/private/contact` 로(바로가기만 빼면 안 되는 까닭). USER_TODO 3절도 | `TestDeployJournaldRetention` 이 README 에 진짜 경로가 있는지 봄 |
| 5 | 낮음 | **고침** | README 5절에 터널 열쇠 JSON 을 `/etc/cloudflared/`(0600 root)로 옮기는 명령, `cert.pem` 은 설치 뒤 비밀번호 관리자로 옮기고 Pi 에서 지우라는 안내, 10절 비밀 목록에 cert.pem. `.gitignore` 는 이미 `*.pem` 을 막음 | 문서 |
| 6 | 낮음 | **고침** | 앱 `supportEmailPattern`·`supportEmailMaxLength`(config.dart, 공개 상수)와 Gradle·iOS 스크립트가 **글자 그대로 같은 정규식 + 254자 + 앞뒤 공백 지우기**. iOS 스크립트는 줄바꿈 섞인 값을 거절(`grep` 이 줄마다 보는 틈) | `release_check_email_rule_is_same_as_app`(세 곳 정규식 글자 비교 + 14개 주소를 스크립트와 앱에 넣어 결과가 같은지 — R2 다섯 주소 포함), CI 에서 끝 점 메일 Gradle 실패 확인 |
| 7 | 낮음 | **고침** | `checkContactReleaseDefines` 가 `key.properties` 없을 때 `logger.warn("경고: key.properties 가 없어 디버그 키로 서명합니다 …")`. release.md 3절에 적음 | `android_release_with_debug_key_warns`, CI 릴리스 APK 단계가 검사 작업을 Gradle 로 직접 돌려 경고 줄을 확인(flutter build 는 Gradle 경고를 감춤 — 뒤 커밋) |
| 8 | 낮음 | **고침** | device_checklist 12절과 USER_TODO 4절에 "모두 지우기 → 다시 연결 → 알림이 다시 오는지"(Android 는 새 설치 ID·새 토큰) 되살림 | 문서 |
| 9 | 낮음 | **고침** | USER_TODO 절 번호를 할 순서대로(3 배포, 4 실기기) 바꾸고 그 번호를 가리키는 곳(release.md·THREAT_MODEL·device_checklist·배포 README·web README)을 모두 고침. 1.2 의 S12 항목에 "(S12 보안 점검에서 더함 — PLAN 6장 밖)" 출처 | 문서 |
| 10 | 낮음 | **고침** | Android `deleteToken` 이 FCM 토큰을 지운 뒤 `FirebaseInstallations.getInstance().delete()` 로 설치 ID 도 지우고 그 뒤에 답함(실패는 조용히 넘어감, 시간 한도 그대로). `firebase-installations` 을 BoM 아래 직접 의존으로(이미 messaging 안에 있던 모듈). PROTOCOL 모두 지우기 ⑤·THREAT_MODEL 3절·push.dart 설명 고침 | `android_delete_token_also_deletes_firebase_installation`, 의존성 목록 시험 갱신. 실제 동작은 CI 빌드 + 실기기(점검표 12절) |
| 11 | 낮음 | **고침** | 처리방침(영·한)에 Apple·Google 이 알림 시각을 안다, Android Firebase 설치 ID 와 모두 지우기 때 지우기 요청 — (초안) 표시. USER_TODO 1.1 17번이 14번과 함께 확인하게 함 | `privacy_page_admits_timing_and_firebase_id` |
| 12 | 낮음 | **고침** | 지원 페이지(영·한) 자주 묻는 것에 "신고는 어떻게 하나요?"(이름 → 신고 → 고르기 → 메일 쓰기, arb 의 `contactMenuReport`·`reportSend` 와 같은 낱말) | `support_page_explains_reporting` |
| 13 | 낮음 | **고침** | `lib/src/core/release_errors.dart` `installReleaseErrorGuard(release: kReleaseMode)` 를 `main()` 맨 앞에서 부름 — 릴리스에서 `FlutterError.onError` 는 아무것도 하지 않고 `PlatformDispatcher.onError` 는 true(처리함)를 돌려 엔진 기본 출력이 없음. 디버그·시험은 그대로. SECURITY_REVIEW 2.4 에 적음 | `test/core/release_errors_test.dart` 3개(디버그는 그대로, 릴리스는 `print`·`debugPrint` 0줄, main 이 부름) |
| 14 | 낮음 | **고침(Dependabot 은 보류)** | ci.yaml 의 `uses:` 17곳을 지금 태그가 가리키는 커밋 SHA(40자) + 판 주석으로 고정, 머리에 까닭. **보류: Dependabot** — 켜면 GitHub 가 PR 을 스스로 여는 저장소 바깥 동작이라 사용자 결정으로 USER_TODO 2절에 (선택) 항목 | `ci_actions_are_pinned_to_commit_sha` |
| 15 | 낮음 | **문서로 고침, 설계 변경은 보류** | THREAT_MODEL 3절 "받는 쪽과 크기"에 `next_seq`·`sqlite_sequence` 누적 수, 처리방침 표 설명에 `next_seq` 뜻(초안). **보류: 번호를 무작위 간격으로 주는 설계 변경** — 프로토콜(가져오기 커서)·DB 를 바꾸는 일이라 출시 준비 PR 범위 밖, v1.1 (제안) | 문서 |
| 16 | 낮음 | **고침** | `.gitignore` 에 `*firebase-adminsdk*.json`·`service-account*.json`·`fcm.json`(+ `cloudflared-cert.pem`) | `git check-ignore` 로 세 이름 확인(로컬) |
| 17 | 낮음 | **고침** | release.md 4절: 팀 ID 는 비밀이 아님(AASA·앱 서명에 공개), `DEVELOPMENT_TEAM` 을 커밋하지 않는 까닭은 다른 사람·CI 빌드가 내 팀으로 서명하려다 실패하지 않게 하기 위함, AASA·assetlinks 는 커밋해도 됨 | 문서 |
| 18 | 낮음 | **고침** | CI "값 없는 릴리스 빌드는 실패해야 함" 단계에 ① `http://` 서버(메일 있음) → `CONTACT_SERVER(https` 오류이고 메일 오류는 없어야 함 ② 끝 점 메일 → `CONTACT_SUPPORT_EMAIL` 오류. 릴리스 APK 단계는 `set -o pipefail` + 출력 저장 | `ci_checks_release_failure_paths`, CI android-build |

로컬 검사(고친 뒤): `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed` 212파일 변경 없음, `flutter analyze` 문제 없음, `flutter test` 777 통과·27 건너뜀(e2e), e2e(실제 Go 서버 `-web-dir web`) 27 통과 — 서버 로그는 시작·종료·권한 경고뿐, `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 모두 통과, `node --test web/test/*.test.mjs` 11 통과. iOS 값 검사 스크립트는 dash(시험)와 `bash --posix`(macOS `/bin/sh` 와 같은 꼴)에서 같은 결과.

뒤 커밋: 첫 고침 커밋(50f1bcf)의 CI 에서 `android-build` 가 "디버그 키 서명 경고가 없음"으로 실패했다 — 경고는 Gradle 이 찍었지만 `flutter build` 가 Gradle 의 경고 줄을 화면에 내보내지 않기 때문. CI 는 같은 값으로 `checkContactReleaseDefines` 만 `./gradlew` 로 직접 돌려 경고를 확인하게 바꿨다(나머지 작업은 모두 초록이었고, http 서버·끝 점 메일 실패 확인은 그 CI 에서 통과).
