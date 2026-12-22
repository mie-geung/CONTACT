# 사용자 손이 필요한 일

개발 작업자가 대신할 수 없는 일(결정·계정·기기·배포)을 **할 순서대로** 모았다. ☐ 아직 · ☑ 끝남.
S12(출시 준비)에서 다시 묶었다 — 단계별로 흩어져 있던 (제안) 화면·문구의 자세한 원문은 `docs/proposed_ui.md` 로 옮겼다.
2026-12-22: **iPhone 먼저, Android 나중**(사용자 결정, DAY 방식)에 맞춰 2절(iPhone)·3절(Android 때)로 다시 나눴다. 옛 항목은 하나도 빼지 않고 옮겼다.
저장소가 **공개**이므로 이 파일·이슈·PR 에 실제 메일 주소·도메인·Apple Team ID·열쇠를 적지 않는다(필요한 곳은 `<지원 메일>`·`<서버 주소>`·`<Apple Team ID>` 같은 자리표시자). 진짜 값은 사용자가 빌드할 때(`--dart-define`)나 라즈베리파이에 올린 파일에만 넣는다 — 저장소 밖에 둔다.

## 사용자 할 일 — 지금 할 것 (iPhone, 이 순서대로)
1. ☐ **Apple 번들 ID 등록**: Apple Developer → Identifiers 에 `app.mie.connect` 등록, Push Notifications·Associated Domains 켜기, APNs 키(.p8) 만들기(2.1절). 거절되면 거기서 멈추고 문구를 알려 준다.
2. ☐ **라즈베리파이 설치**: `server/deploy/PI_GUIDE.md` 를 처음부터 따라 한다(웹은 Pi 가 직접 내보냄 — 6절에서 `<지원 메일>`·`<Apple Team ID>` 를 Pi 복사본에만 채움). 그 전에 Cloudflare Bot Fight Mode 가 켜져 있는지 본다(1.1절 23번).
3. ☐ **TestFlight 확인**: 빌드가 올라오면 iPhone 에서 `docs/device_checklist.md` 의 iPhone 항목을 해 본다(2.3·2.4절).
4. ☐ **"제출해"라고 말하기**: 확인이 끝났을 때만. 그 전에 App Store Connect 에서 수출 규정·나라·가격(1.1절 18·20·21번 — 추천안으로 정해 둠)이 맞는지 보고, DSA(19번, 제안 "거래자 아님")는 직접 고른다.

그 밖에 남은 결정: 1.1절 23번(Bot Fight Mode), Figma 로 확인할 화면 문구(1.1절 5~11·15·16번, 1.3절).

| 순서 | 절 | 무엇 | 자세한 안내 |
|---|---|---|---|
| 0 | 0 | 정해진 것(2026-12-22) | 이 파일 |
| 1 | 1 | 결정·(제안) 확인 | 이 파일, `docs/proposed_ui.md`, `docs/PLAN.md` 6장 |
| 2 | 2 | **iPhone 출시**: 계정 → 라즈베리파이·웹 → 실기기 → TestFlight → 심사 | `server/deploy/PI_GUIDE.md`, `docs/release.md` 4절, `docs/device_checklist.md` |
| 3 | 3 | Android 때(나중에): Firebase·Play | `docs/release.md` 3·5절 |
| 4 | 4 | CI 로 확인할 것 | — |

## 0. 정해진 것 (사용자 결정 2026-12-22)

1. ☑ **지원·신고 메일**: MIE/DAY 의 공개 연락 메일 주소를 함께 쓴다. 값은 저장소에 적지 않는다 — 빌드할 때 `--dart-define=CONTACT_SUPPORT_EMAIL=<지원 메일>`, 웹 페이지는 라즈베리파이에 올린 복사본에서 `support@example.com` 을 바꾼다(`server/deploy/PI_GUIDE.md` 6절). 저장소의 웹 페이지에는 사용자가 넣거나 저장소를 비공개로 바꿀 때까지 자리표시자가 남는다.
2. ☑ **출시 순서**: iPhone 먼저, Android 나중(DAY 방식을 기본으로 적용). → 2절·3절.
3. ☑ **언어**: 앱 언어는 휴대폰 언어를 따른다(영어·한국어, 그 밖은 영어). 스토어 기본 언어는 **영어(미국)**, 한국어 현지화를 더한다(DAY 방식을 기본으로 적용).
4. ☑ **심사·출시**: TestFlight 에서 사용자가 직접 확인하고 "제출해"라고 말한 뒤에만 심사에 낸다. 통과해도 **수동 출시**(사용자가 출시 버튼을 누름)(DAY 방식을 기본으로 적용).
5. ☑ **서버**: **라즈베리파이 3B+**(Firebase·Supabase 와 비교한 뒤 결정). 다른 서버들과 다른 기기. 도메인은 Cloudflare 에 있고 다른 서브도메인들은 다른 기기에서 각자 터널을 쓴다 → 이 앱은 **이 Pi 전용 새 터널 + 새 서브도메인 하나**(`<서버 주소>`, 저장소에는 자리표시자). 이미 있는 터널·DNS 기록은 건드리지 않는다. Cloudflare 계정 있음. 설치 안내: `server/deploy/PI_GUIDE.md`(64비트 OS, 메모리 1GB 로 충분 — 그 1절).

## 1. 결정·확인

### 1.1 꼭 정해야 하는 것 (물음)
정하기 전까지는 괄호 안의 지금 상태로 둔다. 답은 번호로 알려 주면 된다.

1. ☑ **앱 이름**: **CONNECT**, 스토어 이름 "CONNECT: Make it easy", 홈 화면 이름 "CONNECT", 번들 ID `app.mie.connect`(사용자 결정 2026-12-22). 바꾼 곳·그대로 둔 내부 식별자는 `docs/release.md` 9절.
2. ☑ **지원·신고 메일 주소** — 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. MIE/DAY 의 공개 연락 주소를 함께 쓴다. 값은 **공개 저장소에 절대 적지 않는다**: 릴리스 빌드에 `--dart-define=CONTACT_SUPPORT_EMAIL=<지원 메일>`(없으면 **빌드가 실패**함, S12), 웹 `web/contact/privacy.html`·`support.html` 의 `support@example.com` 자리는 Pi 에 올린 복사본에서 `sed` 로 바꾼다(`server/deploy/PI_GUIDE.md` 6절).
3. ☑ **웹 페이지 호스팅** — **B(라즈베리파이 서버가 `-web-dir` 로 직접 내보냄)**, 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. 웹 주소 = `<서버 주소>/contact`, 앱 빌드에 `CONTACT_WEB_BASE` 는 비워 둔다. 까닭: 앱 링크 확인 파일(`/.well-known/…`)이 같은 호스트 맨 위에 저절로 놓이고, 터널·서브도메인이 하나로 끝나며, 진짜 메일 주소·Team ID 를 Pi 복사본에만 넣을 수 있다. 한계: Pi 가 꺼지면 안내·처리방침 페이지도 안 보인다 — **심사 중에는 Pi 를 켜 둔다**. 나중에 A(GitHub Pages)로 바꾸려면 `web/README.md` A.
4. ☑ **봉투 크기 칸 누출** — **정함 — 막기(같은 크기로 채우기), 2026-12-22 사용자가 맡긴 결정**(출시 전 쉬운 결정을 맡겨 두어 대신 정함). 모든 봉투가 가장 작은 칸 585바이트부터 시작해, 서버가 크기로 연결 시작 봉투를 가려낼 수 없다. 대가: 짧은 글 봉투가 329 → 585바이트(약 1.8배). 내용·보낸 사람은 전과 같이 드러나지 않음. 자세한 규칙은 `docs/stages/S13.md`, `docs/PROTOCOL.md` 7장. 되돌리고 싶으면 출시 전에 말해 주세요(출시 뒤에는 옛 앱과 호환이 깨짐).
5. ☐ **이름 바뀜 한 줄**(S11a 넓은 검정 6번): 친구가 이름을 바꾸면 대화방 가운데 작은 회색 한 줄 "Mia changed their name to Mina"/"Mia 님이 이름을 Mina(으)로 바꿨어요" + 목록 미리보기 "이름이 바뀌었어요"(지금 있음). 디자인에 없는 줄이라 둘지, 빼고 "이름 흉내 가능"을 한계로 둘지.
6. ☐ **캡처 알림 글 색**(S9b 넓은 검정 6번): 지금 시안대로 연한 회색 #ADADAD(대비 약 2.3:1). 진한 회색 #757575(약 4.6:1)로 바꿀지.
7. ☐ **시작 화면 작은 글자 대비**(S0 검정 7번): "Make talk easy" 11pt #ADADAD(2.24:1, 권장 4.5:1 미만). 디자인 그대로(지금) / 진하게.
8. ☐ **내가 보낸 사진의 보기 화면 위 이름**(S7): 지금 비워 둠. "You"/"나" 로 쓸지.
9. ☐ **앱 잠금 — 지킬 수단이 없을 때**(S11b 넓은 검정): 기기 DB 를 읽지 못했고 휴대폰 화면 잠금도 없을 때 지금처럼 잠가 둘지(화면 잠금을 켜야 풀림) / 잠그지 않을지.
10. ☐ **앱 잠금 — Android 초점·사진 고르기**(S11b 넓은 검정 9번): 지금은 창 초점만 잃어도(분할 화면, 알림 창, 시스템 대화 상자) 흰 화면이 되고 키보드가 닫히며, 사진 고르기에 다녀오면 인증을 다시 물음. ① 흰 화면에서는 키보드를 닫지 않기 ② 앱이 띄운 사진 고르기·공유 동안은 잠그지 않기 — 원하는 것.
11. ☐ **차단 문구**(S11a 넓은 검정 9번): "이 사람의 메시지가 보이지 않아요. 상대에게는 알리지 않아요."(내용 없는 알림은 올 수 있음) — 이 문구로 충분한지.
12. ☐ **iPhone 보안 칸 방식 심사 대응**(S9): 2.5.1(또는 비공개 API 이름 문자열 자동 검사)로 거절되면 `app/ios/Runner/Info.plist` 의 `ContactSecureLayer` 를 false 로 바꿔 다시 낼지(캡처 알림·녹화 가림·앱 전환 가림은 남음).
13. ☐ **Android ML Kit 사용 통계**(S5, Android 때): 3.3절 확인 결과에 따라 처리방침·Play 데이터 보안에 "앱 상호작용·진단(Google ML Kit)"을 적을지. 안 보여도 안전하게 적어 둘지.
14. ☐ **처리방침·지원 페이지 최종 문구**(`web/contact/privacy.html`·`support.html`, 지금 "(초안)"): 신고 절의 "신고를 받는 담당자는 보낸 사람의 메일 주소를 봐요. 메일로 보낸 글은 CONNECT에서 시간이 지나도 메일(보낸 편지함)에는 남아요." 포함. 확정하면 "(초안)" 표시를 뗀다.
15. ☐ **앱 아이콘**(S12): 디자인에 없어 지금은 Flutter 기본 아이콘. 1024×1024 그림 준비 — (제안) 흰 바탕에 CONNECT 밑줄 로고 축소형. 바꾸는 법은 `docs/release.md` 8절.
16. ☐ **오픈소스 라이선스 화면**(S12 보안 점검 8번, 제안): 앱 안에 라이선스를 볼 곳이 없다. 설정 "도움" 묶음에 "Open-source licenses"/"오픈소스 라이선스" 한 행(Flutter 기본 화면)을 넣을지(BSD·MIT 계열 패키지의 고지 조건 때문에 넣는 것을 권함).
17. ☐ **스토어 글·개인정보 라벨**(S12): 스토어 글은 "서버는 누가 보냈는지 **남기지 않는다**"까지만 말한다(서버를 고친 운영자·Cloudflare 는 IP·시각으로 짐작할 수 있음 — `docs/THREAT_MODEL.md` 3절, S12 넓은 검정 3번). 처리방침의 같은 (초안) 문장(Cloudflare·알림 시각·Firebase 설치 ID·`next_seq` 뜻)도 14번과 함께 확인. `docs/release.md` 6절(영어 기본 + 한국어 초안)·7절(App Store "Identifiers — App Functionality, 연결 안 됨"·Play "기기 ID — 앱 기능" 제안) 확인. 스크린샷은 캡처 막기 때문에 Figma v2 시안 이미지를 쓸지(제안).
18. ☑ **수출 규정(암호 사용) 답** — 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. 답: "**표준 암호 알고리즘을 쓴다(직접 만든 알고리즘 아님), 처음에는 프랑스에 배포하지 않는다**". Apple 문서상 이 경우 올릴 서류가 없으므로 `app/ios/Runner/Info.plist` 에 `ITSAppUsesNonExemptEncryption = false` 를 넣었다(빌드마다 묻지 않음). 근거·App Store Connect 에서 고를 것·프랑스를 넣을 때 할 일은 `docs/release.md` 4.1절. **제출할 때 App Store Connect 에서 이 답이 맞는지 사용자가 확인한다.**
19. ☐ **EU 디지털 서비스법(DSA) "거래자(trader)" 여부** — (제안) **거래자 아님**(무료, 앱 안 결제·광고 없음 — 돈을 벌지 않음). 거래자라고 답하면 주소·전화번호·메일이 EU 스토어 페이지에 공개로 보인다. 답하지 않으면 EU 에 배포되지 않는다. **App Store Connect 에서 사용자가 직접 고른다**(제출할 때 확인).
20. ☑ **출시 나라** — **프랑스를 뺀 모든 나라**, 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. 프랑스는 나중에 프랑스 암호 신고를 올리고 더할 수 있다(18번, `docs/release.md` 4.1절).
21. ☑ **가격** — **무료**(앱 안 결제·광고 없음), 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음.
22. ☑ **iPad 지원** — **1.0 은 iPhone 전용**(`TARGETED_DEVICE_FAMILY = 1`, Runner 의 모든 설정), 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. iPad 스크린샷이 필요 없고, iPad 에서는 iPhone 호환 모드로 설치·실행된다. 나중에 iPad 를 **더하는 것은 쉽지만**, 출시 뒤 iPad 지원을 **빼는 것은 Apple 이 허락하지 않는다** — 그래서 좁게 시작한다. iPad 를 더할 때 할 일은 `docs/release.md` 4절.
23. ☐ **Cloudflare Bot Fight Mode**(2026-12-22 더함): 도메인 **전체** 설정이라 이 서브도메인만 끌 수 없다(무료 요금제에서는 WAF 건너뛰기 규칙·Page Rules·Configuration Rules 로도 못 뺌 — Cloudflare 문서). 켜져 있으면 앱 요청(API·실시간 연결)이 막힐 수 있다. 대시보드 Security → Settings → Bot traffic(옛 화면 Security → Bots)에서 지금 켜져 있는지 확인하고, 켜져 있으면 고른다: ① 일단 두고 9절 확인 ② 도메인 전체에서 끔(다른 서브도메인 서버에도 꺼짐) ③ Pro 요금제의 Super Bot Fight Mode + 이 서브도메인만 건너뛰는 규칙. 자세히는 `server/deploy/PI_GUIDE.md` 8.3절.
24. ☑ **App Store 분류·연령 등급·심사 시험 방법** — `docs/release.md` 4.2절의 제안대로, 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음: 분류 소셜 네트워킹, 연령 설문은 "사용자 간 메시지·사진 주고받기 있음, 신고·차단 있음"으로 정직하게, 심사 시험은 두 기기 연결(iPhone 두 대, 또는 iPhone 앱을 iPad 호환 모드로) + 화면 녹화 + 심사 중 내 시험 기기 대기.
25. ☑ **권한 안내 화면 "나중에" 버튼**(App Store 5.1.1(iv)) — 확인 결과 해당 없음(카메라·알림 모두 앱이 먼저 띄우는 안내 화면 없이 바로 OS 권한 창), 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음. 쓰지 않던 `later`("Later"/"나중에") 글자는 지웠다(2026-12-22). `notNow`("Not now")는 초대 연결 확인 화면(I3) 버튼으로 권한과 상관없다. 자세히는 `docs/release.md` 4.2절.

### 1.2 계획에서 정한 기술 결정 확인 (`docs/PLAN.md` 6장)
- ☐ 읽음 표시를 v1에서 뺌
- ☐ 보내기 = 배달 토큰(서명 없음), 봉인 발신자
- ☐ 만료 시각 규칙(서버 시각·받은 때 중 이른 것, 시계 되감기 막기)
- ☐ 알림은 네이티브, iOS에 Firebase 없음
- ☐ 백그라운드 청소 없음(앱을 열 때 청소) — 한계는 `docs/THREAT_MODEL.md` 3절
- ☐ 사라지는 시간 3가지(1시간/24시간/7일), 기본 24시간
- ☐ 사라지기 직전 말풍선 흐림(마지막 10%, 35%까지)
- ☐ 화면은 세로로만(1.0 은 iPhone 전용 — iPad 에서는 iPhone 호환 모드)
- ☐ (S12 보안 점검 1·5번에서 더함 — PLAN 6장 밖) 서버 로그에 청소 건수도 남기지 않음, 로그 보관 7일(journald `MaxFileSec=1day` 와 함께, rsyslog 없음 — S12 넓은 검정 1번)

### 1.3 (제안) 화면·문구 훑어보기
Figma 에 없는 작은 화면·문구는 v2 스타일로 만들고 (제안)으로 표시했다. 원문은 `docs/proposed_ui.md` — 화면별로 훑어 보고 바꿀 것만 알려 주면 된다.
- ☐ 시작·이름·등록 실패·설정 오류 화면(S4) · 빈 대화 목록 문구
- ☐ 친구 연결: 화면 4 영어 문구, QR 찍기 화면, 카메라 거부·없음 한 줄, 초대 웹 페이지(S5)
- ☐ 대화 목록·대화방: 사라진 대화 줄, 링 설명, 보내기 실패·더 보낼 수 없음 줄, 길게 누르기 메뉴, 시각 표시(S6)
- ☐ 사진 보내기·보기: 회색 상자, 크기, 안내 문구, 권한 문구, 형식(S7)
- ☐ 시간 바꾸기 시트·요청 한 줄·새 대화 기본 시간 화면(S8)
- ☐ 녹화 중 가림 화면, iPhone 앱 전환 흰 덮개, 캡처 알림 문구·동작(S9)
- ☐ 알림 아이콘·문구·권한 묻는 때(S10b)
- ☐ 설정·이름 바꾸기·차단·차단 목록·안전 번호·알림 안내·사용법·모두 지우기(S11a)
- ☐ 앱 잠금·잠금 화면·인증 창 문구·신고 화면(S11b)

## 2. iPhone 출시 (먼저)

### 2.1 계정·열쇠 준비
값은 내 컴퓨터·라즈베리파이·비밀번호 관리자에만 둔다(저장소·메신저 금지). 순서는 `docs/release.md` 4절.
- ☐ **Apple Developer**(유료 — Push 때문에 무료 팀은 서명 실패). **맨 먼저 번들 ID `app.mie.connect` 를 등록한다**(Certificates, Identifiers & Profiles → Identifiers → ＋ → App IDs → App, "Explicit" 에 `app.mie.connect`). 그다음 그 ID 에 Associated Domains·Push Notifications 켜기, **APNs 키(.p8)**·Key ID·Team ID(키 환경을 고르게 되어 있으면 Sandbox & Production 둘 다). `docs/release.md` 4·5절.
  - **등록이 거절되면**("not available" — DAY 도 `com.mie.day` 가 거절돼 `app.mie.day` 로 바꿨음): 그 자리에서 멈추고 거절 문구를 개발 담당에게 알린다. 새 ID(예: `app.mie.connectapp`)를 정해 주면 개발 작업으로 바꾼다 — 바꿀 곳은 `docs/release.md` 9절 "번들 ID 가 든 곳" 목록 전부(Android·iOS·메서드 채널·웹 `.well-known`·서버 `apns_topic`·CI 검사)이고, 한 PR 로 함께 바꾼다. 출시 전이라 지금은 바꿔도 된다(출시 뒤에는 못 바꿈).
- ☐ **도메인·Cloudflare**(0절 5번): 계정 있음. 이 Pi 전용 새 터널과 새 서브도메인 `<서버 주소>` 하나 — `server/deploy/PI_GUIDE.md` 8절.
- ☐ GitHub 브랜치 보호: main 에 `ci-ok` 필수 검사 걸기.
- ☐ (선택, S12 넓은 검정 14번) CI 의 남이 만든 동작은 커밋 SHA 로 고정했다. 새 판을 자동으로 알려 주는 Dependabot(`.github/dependabot.yml`, github-actions)을 켤지 — 켜면 GitHub 가 판 올리기 PR 을 스스로 연다.

### 2.2 배포 (라즈베리파이·웹)
- ☐ 라즈베리파이 3B+: **`server/deploy/PI_GUIDE.md`**(코드를 몰라도 따라 하는 안내 — 64비트 OS 굽기, SSH, 서버·systemd·journald, 새 Cloudflare 터널, 건강 주소 확인, 업데이트·되돌리기, 정전·인터넷 끊김). 자세한 까닭은 `server/deploy/README.md` 0~5절(OS 64비트·자동 보안 업데이트, 빌드·복사, 시계 동기화, systemd, Cloudflare Tunnel — `trust_cf_header: true`, Bot Fight Mode 는 1.1절 23번).
- ☐ 설치 뒤 보호 설정 확인(README 4절): `systemd-analyze security contact-server` OK, `journalctl -u contact-server` 에 SIGSYS·권한 오류 없음, 진짜 데이터 폴더 `/var/lib/private/contact` 0700(`/var/lib/contact` 는 바로가기) (S1b — 작업 환경에 systemd 가 없어 실제로 띄워 보지 못함).
- ☐ 로그 보관 7일(README 7절 — `deploy/journald-contact.conf` 의 `MaxRetentionSec=7day`+`MaxFileSec=1day` 두 줄, rsyslog 가 꺼져 있는지 확인, 며칠 뒤 가장 오래된 줄이 8일 안인지), 백업 원칙 — DB·사진 폴더(진짜 위치 `/var/lib/private/contact`)·SD 카드 통째 백업 금지(README 10절). SD 카드 대신 USB SSD 가 있으면 SSD 권장(PI_GUIDE 1.3절).
- ☐ Cloudflare 열쇠 파일(README 5절): 터널 열쇠 JSON 을 `/etc/cloudflared/`(0600 root)로 옮기고, 계정 인증서 `~/.cloudflared/cert.pem` 은 비밀번호 관리자로 옮기거나 지운다(다시 필요하면 `cloudflared tunnel login`).
- ☐ 알림 켜기(iPhone): 비밀 파일 `/etc/contact/secrets/apns.p8`(0600) + `systemctl edit` 로 `LoadCredential` **apns 한 줄** + config.json 의 `apns_*` → 로그 "알림: APNs 켬"(README "알림 켜기", FCM 은 3.2절).
- ☐ 웹(1.1절 3번 — B 로 정함): B 면 서버에 `web/` 복사 + config.json `"web_dir"` + Pi 복사본에서 메일 자리 바꾸기(PI_GUIDE 6절). A 면 사용자 사이트 저장소에 `web/contact/` → `/contact/`, `web/.well-known/` → `/.well-known/`, 루트에 `.nojekyll`, 앱 빌드에 `CONTACT_WEB_BASE`.
- ☐ 앱 링크(iPhone): `web/.well-known/apple-app-site-association` 의 `TEAMID` 를 `<Apple Team ID>` 로(B 면 Pi 복사본에서 — PI_GUIDE 6절). iOS `app/ios/Flutter/ContactLinks.xcconfig` 의 `CONTACT_LINK_HOST` 를 웹 주소의 호스트(`<서버 주소>`)로 — 내 Mac 에서 빌드할 때만 바꾸고 커밋하지 않는다.
- ☐ App Store 주소가 생기면 초대 페이지 버튼("Coming soon")에 넣기(Play 주소는 3.4절).

### 2.3 실기기 확인 (iPhone, 배포한 서버가 있어야 함)
Mac·실기기가 없어 개발 중에는 iOS·Android 를 빌드만 확인했다. **`docs/device_checklist.md` 의 iPhone 항목**(1~13절)을 TestFlight 빌드로 한다(Android 항목은 3.3절). Android 기기가 없으면 iPhone 끼리(또는 iPhone+iPad) 연결한다. 특히:
- ☐ iPhone 캡처 막기(보안 칸 가림·녹화 가림·캡처 알림, 켠 상태에서 터치·키보드·QR·VoiceOver 정상, iPad 에서는 iPhone 호환 모드로 정상, iPhone 미러링(macOS)) — 점검표 6절.
- ☐ 알림(iPhone 개발·TestFlight) — 9절.
- ☐ 앱 잠금·신고·설정 열기 — 10·11절.
- ☐ 재설치 뒤 옛 친구가 남지 않음·백업 제외 — 12절. DB 설정(앱이 켜짐)·`-wal` 없음 — 1절.
- ☐ (S11a 넓은 검정 8번, S12 넓은 검정 8번에서 되살림) **모두 지우기 뒤 다시 친구를 연결하면 알림이 다시 오는지**(iPhone) — 12절.
- ☐ 휴대폰 언어를 영어·한국어로 바꿔 화면 글자가 따라 바뀌는지(0절 3번).

### 2.4 TestFlight·심사·출시 (iPhone)
- ☐ **빌드 번호는 올릴 때마다 1씩 올린다**: `app/pubspec.yaml` 의 `version: 1.0.0+1` 에서 `+` 뒤 숫자(+2, +3 …). 같은 번호는 App Store Connect 가 받지 않는다(`docs/release.md` 1절).
- ☐ 릴리스 빌드: `docs/release.md` 2절(`CONTACT_SERVER=https://<서버 주소>`·`CONTACT_SUPPORT_EMAIL=<지원 메일>` — 빠지면 빌드 실패) → iOS ipa(4절).
- ☐ App Store Connect 앱 만들기: 기본 언어 **영어(미국)** + 한국어 현지화(0절 3번), 분류·연령 등급(1.1절 24번, `docs/release.md` 4.2절), 가격 무료·나라(프랑스 뺀 모든 나라)·DSA(거래자 아님 제안)(1.1절 19~21번).
- ☐ App Store Connect 수출 규정: `Info.plist` 에 답(false)을 넣어 두어 빌드마다 묻지 않는다. 제출 전에 App Information → App Encryption Documentation 에서 1.1절 18번 답이 맞는지 확인(`docs/release.md` 4.1절).
- ☐ **스크린샷 크기**: iPhone 은 **1206×2622** 또는 **1179×2556**(세로)로 낸다 — 2026-12 에 받아들여진 크기. 다른 MIE 앱에서 1320×2868 은 거절됐다. 캡처 막기 때문에 기기에서 찍으면 빈 화면일 수 있어 (제안) Figma v2 시안을 이 크기로 내보낸다(1.1절 17번). 1.0 은 iPhone 전용이라 iPad 스크린샷은 필요 없다(1.1절 22번).
- ☐ TestFlight 내부 시험 → 2.3절 실기기 확인 → 스토어 글·개인정보 라벨(1.1절 17번).
- ☐ **사용자가 TestFlight 에서 직접 확인하고 "제출해"라고 말한 뒤에만** 심사 제출(0절 4번). 심사 메모는 `docs/release.md` 4.2절 (제안).
- ☐ 심사 통과 뒤 **수동 출시**("이 버전을 수동으로 출시" 선택 — 사용자가 출시 버튼을 누름).
- ☐ **출시 전 외부 보안 점검**(권장): 암호 조합(X3DH식 시작 + Double Ratchet + 봉인)을 직접 엮었기 때문. 함께 볼 것: `docs/THREAT_MODEL.md`, `docs/SECURITY_REVIEW.md`, `docs/PROTOCOL.md`.

## 3. Android 때 (iPhone 출시 뒤에)

### 3.1 계정·열쇠 준비
- ☐ **Firebase** 프로젝트(Analytics 끔) + Android 앱 `app.mie.connect` → 네 값을 `~/.gradle/gradle.properties` 에(`contactFirebaseAppId`·`contactFirebaseApiKey`·`contactFirebaseProjectId`·`contactFirebaseSenderId` — JSON 안의 자리는 `docs/release.md` 5절, 넷 중 일부만 넣으면 빌드가 일부러 실패), **FCM 서비스 계정 JSON**(라즈베리파이로).
- ☐ **Google Play Console** 등록(기본 언어 영어(미국), 한국어 추가), **업로드 키**(`app/android/key.properties`, 저장소 밖 키 파일 — `docs/release.md` 3절), Play 앱 서명.
- ☐ **릴리스는 절대 디버그 키로 서명하지 않는다**: `key.properties` 가 없으면 릴리스 빌드가 디버그 키로 서명되고 빌드 출력에 `경고: key.properties 가 없어 디버그 키로 서명합니다` 가 나온다 — 이 경고가 보이면 그 AAB 는 올리지 않는다(Play 도 받지 않음). 올리기 전에 경고가 없는지 확인한다.
- ☐ (나중에) FCM 토큰 API(`getToken`)는 firebase-messaging 25.1 부터 "권장 안 함". 지금은 동작함. Firebase 출시 노트에 "token 필드 제거" 소식이 나오면 새 방식(Firebase 설치 ID `register()` + 서버 발송 필드 `fid`)으로 앱·서버를 함께 바꿔야 함.

### 3.2 배포 (라즈베리파이·웹에 Android 몫 더하기)
- ☐ 알림 켜기(Android): `/etc/contact/secrets/fcm.json`(0600) + `systemctl edit` 에 `LoadCredential=fcm.json:…` 한 줄 + config.json `fcm_credentials_path` → 로그 "알림: APNs 켬, FCM 켬"(README "알림 켜기").
- ☐ 앱 링크(Android): `assetlinks.json` 의 0 자리에 Play 앱 서명 SHA-256(B 면 Pi 복사본에서 — PI_GUIDE 6절). Android 앱 링크 호스트는 빌드 값에서 자동.
- ☐ Play 주소가 생기면 초대 페이지 버튼("Coming soon")에 넣기.

### 3.3 실기기 확인 (Android)
`docs/device_checklist.md` 의 Android 항목과 iPhone↔Android 연결을 내부 테스트 트랙 빌드로 한다.
- ☐ 알림(Firebase 속성 없는 빌드·있는 빌드) — 9절. 합쳐진 매니페스트에 다른 datatransport 통로가 없는지.
- ☐ (S5) Android QR 찍기(Google ML Kit)의 통계 전송: 전송 통로(cct)를 매니페스트에서 뺀 **비공식 방법**이라 확인 필요. QR 을 몇 번 찍은 뒤 `firebaselogging.googleapis.com`·`firebaselogging-pa.googleapis.com` 으로 나가는 연결이 없는지(PCAPdroid, 공유기·Pi-hole 로그). 결과로 1.1절 13번을 정한다. 다른 길(zxing 스캐너)은 인식이 느려 보류.
- ☐ 릴리스 빌드(R8)에서 알림·캡처 막기·잠금이 디버그와 같게 되는지 — 13절.
- ☐ 앱 잠금·신고·설정 열기, 재설치·백업 제외 — 10~12절(Android).
- ☐ **모두 지우기 뒤 다시 친구를 연결하면 알림이 다시 오는지**(Android) — 12절. Firebase 설치 ID 도 지운 뒤(S12) 새 토큰으로 오는지.

### 3.4 출시 (Android)
- ☐ 릴리스 빌드: `docs/release.md` 2절 → Android AAB(3절, 업로드 키 서명 — 3.1절 디버그 키 금지).
- ☐ Play "데이터 보안"·콘텐츠 등급(IARC 설문: 사용자 간 소통·사진 공유 있음)·스토어 글(`docs/release.md` 6·7절).
- ☐ 내부 테스트 → 3.3절 → 사용자가 "제출해"라고 말한 뒤 프로덕션 검토 제출, 출시도 사용자가(iPhone 과 같은 방식).

## 4. CI 로 확인할 것
GitHub Actions 가 결제 문제로 멈췄던 동안(2026-12-21~22) 빌드하지 못한 PR 들의 Android/iOS 네이티브 변경은, 저장소를 공개로 바꾼 뒤 S12 PR 의 CI(`android-build`·`ios-build` 가 main 전체 + S12 를 빌드)로 함께 확인한다.
- ☑ PR #8(S5 친구 연결)·#7(S9a 캡처 막기)·#15(S11a 설정)·#14(S7 사진)·#12(S10b 알림) 의 Android/iOS 빌드: S12 PR #18 의 1bb32de 에서 `android-build`(디버그·가짜 Firebase 속성·릴리스 APK·값 없는 릴리스 실패 확인)·`ios-build`(디버그·릴리스 no-codesign) 모두 초록 — main 의 모든 네이티브 변경이 함께 빌드됨. 실기기 동작은 2.3·3.3절.
- ☑ PR #17(S11b) Android/iOS 빌드: 37b986a 에서 `android-build`·`ios-build` 초록.
- ☑ (S11b 넓은 검정 13번) 릴리스 빌드에 `CONTACT_SUPPORT_EMAIL` 검사 — S12 에서 빌드 단계 검사로 넣음(Android Gradle·iOS 빌드 단계·CI "값 없는 릴리스 빌드는 실패").
