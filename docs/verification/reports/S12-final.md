# S12 최종 검정 (④) — PR #18 출시 준비

판정: **통과** (2026-12-22)

## 이번에 한 일
- main 은 PR 브랜치를 만든 뒤 움직이지 않았다(합칠 것 없음).
- 앞 작업자와 따로, PR 전체 차이(35개 파일)를 적대적으로 다시 봤다. 새 높음·중간 문제는 없었다.
- 낮음 문서 1건을 이 커밋에서 바로 고침: THREAT_MODEL 2절 "서버가 **저장하는** 것 …뿐" 목록과 3절 "받는 쪽과 크기", release.md 7절에
  봉투의 **서버가 받은 시각(`server_ts`)**·`rseq`, 사진의 **바이트 수**가 빠져 있었다(PROTOCOL 3.3 표·처리방침 표에는 있음 — "뿐" 이라는 말이
  실제보다 작게 말함). 셋 다 받거나 만료되면 행과 함께 지워지므로 약속과 어긋나지는 않는다.

## 확인 (roles.md ④)
- (a) S12.md 완료 기준: 판 `1.0.0+1`, THREAT_MODEL·SECURITY_REVIEW·release.md·device_checklist·배포 README 완성, `release_has_no_debug_server_default`,
  릴리스 빌드 값 검사(Android·iOS·CI), 업로드 키 서명, gen_perspectives 웹 시험 명령, USER_TODO 다시 묶음 — 모두 있음.
- (b) 넓은 검정(높음 0·중간 3·낮음 15) 처리를 코드로 확인:
  - 중간 1(journald): `journald-contact.conf` 에 `MaxRetentionSec=7day`+`MaxFileSec=1day`, README 7절이 설치·rsyslog 확인·오래된 줄 확인. 두 줄이 필요한 까닭(넘겨진 파일만 지움)도 맞다.
  - 중간 2(수출 규정): release.md 4.1·USER_TODO 18번에 사실만 적고 답은 사용자 결정, `ITSAppUsesNonExemptEncryption` 은 넣지 않음 — 확인.
  - 중간 3(연락 관계 짐작): THREAT_MODEL 1·2·3절, 스토어 글 "doesn't keep who sent them"/"남기지 않아요", 처리방침 (초안) 문장 — 과장 없음.
  - 낮음 4~18: DynamicUser 진짜 경로 `/var/lib/private/contact`, cloudflared 열쇠 옮기기, 메일 규칙 세 곳 같음, 디버그 키 경고, Firebase 설치 ID 지우기,
    release_errors, SHA 고정(17곳 모두 40자 SHA), .gitignore, CI 실패 경로 — 모두 코드·시험에 있음. 15번 `next_seq` 설계 변경은 v1.1 (제안)로 보류, Dependabot 은 사용자 (선택) — 받아들임.
- 적대적 검토:
  - **릴리스 값 검사가 정말 실패하는가**: Gradle `checkContactReleaseDefines` 가 `preReleaseBuild` 앞(assembleRelease·bundleRelease 모두), 메일 정규식·254자·trim 이 앱 `supportEmailPattern` 과 글자 그대로 같음.
    CI 로그에서 값 없음·http 서버·끝 점 메일 세 경우 모두 "예상대로 실패" 확인. iOS 스크립트를 직접 돌림(`bash --posix`, macOS `/bin/sh` 꼴): 값 없음·메일 없음·http → rc=1, 맞는 값·앞뒤 공백 메일 → 0, Debug → 0.
    CI 의 iOS 릴리스 빌드가 가짜 값으로 **성공**했다는 것은 빌드 단계가 실제로 돌았고 `DART_DEFINES` 를 받았다는 뜻이다(못 받으면 빈 값이라 실패함).
  - **서명**: `key.properties` 없으면 디버그 키 + `logger.warn`, 값 일부만 있으면 빠진 이름만 적고 실패(값은 적지 않음). `.gitignore` 가 `key.properties`·`*.jks` 를 막고 저장소에 서명 파일 없음.
  - **FirebaseInstallations.delete**: `deleteToken` 은 FirebaseApp 이 없으면 바로 null 로 끝나므로 Firebase 가 없는 빌드에서는 부르지 않고, 불러도 try + 완료 콜백(성공·실패 모두) + 10초 시간 한도·한 번만 답함. 안전.
  - **release_errors**: `release: false`(디버그·시험)면 아무것도 바꾸지 않음(시험이 같은 처리기인지 `same` 으로 확인). `main()` 은 `kReleaseMode` 를 넘김.
  - **CI**: 모든 `uses:` 가 SHA + 판 주석. `ci-ok` 는 success·skipped 만 통과. (태그 ↔ SHA 대응은 이 환경에서 다른 저장소 API 를 못 봐 직접 대조하지 못했으나, 그 SHA 로 CI 가 실제로 돌아 초록.)
  - **배포 문서**: journald 의미, rsyslog 확인, DynamicUser 바로가기/진짜 폴더, cloudflared `loglevel: info`·열쇠 파일 0600·cert.pem 치우기 — 정확.
  - **THREAT_MODEL·스토어 글·처리방침**: PROTOCOL 3.3 표·코드(`store.go` 스키마, 청소 로그 삭제)와 맞음. 위의 `server_ts` 빠짐 하나만 고침.
  - **USER_TODO**: 옛 파일의 물음·"결정 필요"·"확인 부탁"(캡처 글 색, 이름 바뀜 줄, 앱 잠금 두 가지, 차단 문구, 사진 이름 칸, 시작 화면 대비, 봉투 크기 칸, ML Kit, 보안 칸 심사, 오류 줄 색 → proposed_ui)이 새 1.1절 18개·1.3절·proposed_ui.md 에 모두 있음. 계정·배포·실기기 항목도 2~4절과 device_checklist 로 옮겨짐.
- (c) 로컬 검사(직접): gen-l10n 변경 없음, dart format 212파일 변경 없음, flutter analyze 문제 없음, flutter test **777 통과**·27 건너뜀(e2e),
  gofmt 없음, go vet 통과, go test -race 전부 통과, e2e(실제 Go 서버 `-config app/test/e2e/server-config.json -web-dir web`) **27 통과**(서버 로그는 시작·종료·권한 경고뿐), `node --test web/test/*.test.mjs` **11 통과**.
- (d) CI: 고침 마지막 커밋 4198015 에서 changes·web·server·app·e2e·android-build·ios-build·ci-ok 모두 초록. 이 보고서 커밋의 CI 도 초록을 확인한 뒤 머지한다.
- (e) 비밀·개인정보·디버그 출력 없음: 차이의 메일 주소는 모두 `example`·`ci.example` 같은 자리표시자, 키·토큰·실제 ID 없음, 새 `print`·`debugPrint` 없음.
- (f) 사용자 확정 사항 어김 없음(수출 규정·아이콘·Dependabot·처리방침 문구는 사용자 결정으로 남김).

## 새로 찾은 문제
높음·중간 없음. 낮음: 위 THREAT_MODEL/release.md 저장 목록 빠짐(이 커밋에서 고침). 메모: iOS 의 "값 없으면 실패"는 CI 에서 실제로 돌려 보지 않았다(스크립트 단위 시험 + 성공 빌드로 연결 확인) — 받아들임.

## 사용자 할 일 (USER_TODO 순서)
1. 1.1절 물음 18개(앱 이름, 지원 메일 주소, 웹 호스팅 A/B, 봉투 크기 칸, 수출 규정 답 등).
2. 계정·열쇠: 도메인·Cloudflare, Apple Developer(APNs 키), Firebase, Play Console·업로드 키, 브랜치 보호 `ci-ok`.
3. 라즈베리파이 배포(journald 7일·백업 원칙 포함) → 실기기 점검표 → 스토어 출시, 출시 전 외부 보안 점검 권장.
