# S11b 넓은 검정 보고 (PR #17, 브랜치 `s11b-lock-report`)

- 대상: `git diff origin/main...origin/s11b-lock-report`(main 81ea817 S9b 위, 브랜치 머리 77e557b, 40개 파일). main 이 브랜치보다 앞서 있지 않아 합치기는 필요 없었다.
- 기준: `docs/verification/PERSPECTIVES.md`, 명세 `docs/stages/S11.md`(S11b), `docs/PROTOCOL.md` 13장(앱 잠금·신고 줄), CLAUDE.md.
- 검정자는 개발자 설명을 믿지 않고 직접 읽고 시험했다. 검정용 코드는 모두 /tmp 복사본(`/tmp/s11b-wide/repo-app`, 시험 `test/attack/s11b_wide_test.dart` W1~W9, `test/features/room/screenshot_test.dart` 의 W10)에서 만들고 돌렸으며 커밋하지 않았다. 플러그인 동작은 pub 캐시의 원본(local_auth_android 2.4.0 `AuthenticationHelper.kt`·`LocalAuthPlugin.kt`, local_auth_darwin 2.2.0, url_launcher_android 6.3.35)을 읽어 확인했다.

## 로컬 검사와 CI

- app: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed` 변경 없음, `flutter analyze` 문제 없음, `flutter test` **749 통과**·27 건너뜀(e2e).
- web: `node --test web/test/*.test.mjs` 9 통과. 서버는 이 PR 에서 바뀌지 않음.
- CI(77e557b): `app`·`e2e`·`web`·`android-build`·`ios-build`·`changes`·`ci-ok` 모두 success, `server` skipped(바뀐 것 없음). 저장소가 공개로 바뀌어 CI 가 다시 돌므로 **Android/iOS 빌드는 CI 로 확인됨**(USER_TODO 8절 ☑ 와 같음). 실기기 동작(Face ID·지문·기기 암호, AppCompat 테마)은 여전히 USER_TODO 6절.
- 명세 시험 이름 17개 모두 있음(`app_lock_wiped_by_delete_everything` 은 `delete_everything_test.dart` 안 주석·검사, `app_lock_cover_blocks_screenshot_notice` 는 `screenshot_test.dart`).

## 직접 시험(재현)

| # | 시험 | 결과 |
|---|---|---|
| W1 | 잠김 → 자동 인증 실패 → 진짜로 뒤로 감(inactive·hidden·paused) → 돌아옴(resumed) | 인증 **1번**(자동으로 다시 묻지 않음). 명세는 "잠긴 채 resumed 가 되면 한 번 자동"(문제 5) |
| W2 | 앱 잠금 켠 뒤 휴대폰 화면 잠금을 끔(`canAuthenticate`·`authenticate` false) → "잠금 풀기" 3번 | 계속 잠김, 덮개에는 버튼만 — 왜 안 풀리는지 알 길 없음(문제 3) |
| W3 | 방 위에서 잠김 → Android 뒤로 버튼(`handlePopRoute`) | 덮개 아래 Navigator 가 방을 닫음(handled=true)(문제 7) |
| W4 | 신고 화면에서 글의 시간이 지남, 대화 엔진 바뀜 알림 없음 | 지난 글이 화면에 그대로 보임(문제 6) |
| W5 | 신고 메일 주소 길이(한국어 4000자 글 n개) | n=1 36,036자, n=10 360,090자(Parcel ≈ 720KB), n=50 180만 자 — 한도 없음(문제 1) |
| W6 | 인증 창이 떠 있는 동안 진짜로 뒤로 감(무시됨) → 인증이 성공으로 끝남 | 앱은 paused 인데 **풀린 채** 남고, 돌아올 때 묻지 않음(문제 4) |
| W7 | inactive(분할 화면에서 다른 앱에 초점·알림 창) 10분 | 흰 화면, 버튼 없음, 입력 칸 초점 풀림(문제 9) |
| W8 | 앱 잠금을 켠 적 없음 + settings 읽기 실패 + 화면 잠금 없음 | 잠김, 풀 길 없음(문제 3) |
| W9 | 신고 본문 모양 | 글 사이 구분이 빈 줄뿐이라 줄바꿈이 있는 글과 경계가 안 보임(문제 12 에 묶음) |
| W10 | 실제 `ContactApp` + 켜진 잠금 + 인증 실패, 처음 200 프레임(5ms) | 대화 목록이 보인 프레임 **0** — 준비 직후 첫 프레임부터 덮개 |
| — | 덮개 위 캡처 알림(개발 시험 `app_lock_cover_blocks_screenshot_notice` 다시 읽음) | 잠김·inactive 덮개 모두 `covering` → 보내지 않음, 풀면 다시 보냄 — 좋음 |
| — | 모두 지우기 뒤 잠금(개발 시험 다시 읽음 + `app_state.dart` 흐름) | DB 파일째 지워 `app_lock` 사라짐, 백엔드가 바뀌면 `attach` 가 꺼짐으로 되돌림 — 좋음(지우는 동안 덮개는 문제 8) |

## 개발자가 짚은 위험별 결론

| 위험 | 결론 |
|---|---|
| inactive 덮개가 분할 화면·생체 창에서 | 생체 창(인증 중)은 무시되어 문제 없음. 분할 화면·알림 창·Android 의 모든 창 초점 잃음에서 앱 전체가 흰 화면이고 입력 초점이 풀림 — USER_TODO 에 한계로 적혀 있음(문제 9, 낮음) |
| 인증 중 생명주기 무시 — 진짜로 뒤로 가면 플러그인 취소에 기댐 | Android: 비고정(sticky=false)이라 androidx BiometricPrompt 가 멈출 때 `ERROR_CANCELED` → false. iOS: 시스템 취소 → false. 실패 쪽은 안전. 다만 **성공**과 뒤로 감이 겹치면 풀린 채 뒤에 남는다(문제 4, 낮음), 취소된 뒤 돌아오면 자동으로 다시 묻지 않는다(문제 5, 낮음) |
| AppCompat 테마 영향 | `Theme.AppCompat.Light.NoActionBar` 는 밝은 테마·제목 줄 없음 그대로, 창 바탕 흰색 명시(values·values-night 같음), `values-v31` 없음. CI `android-build` 초록. 시작 화면 동안 상태 표시줄 색이 AppCompat 기본(`colorPrimaryDark`, 회색)으로 바뀔 수 있음(Android 14 이하, Flutter 가 첫 프레임 뒤 반투명으로 바꿈) — 실기기 확인(문제 11) |
| iOS 돌아올 때 첫 프레임 내용 비침 | 잠금은 paused·hidden 에서 켜지고 덮개 프레임은 앞으로 올 때 새로 그려진다. ScreenGuard 의 흰 덮개는 `didActivate` 에서 걷히는데, 그 순간 Flutter 가 아직 새 프레임을 못 냈다면 뒤로 가기 직전 마지막 프레임(빠르게 잠그면 inactive 덮개 프레임이 그려지기 전일 수 있음)이 한 프레임 비칠 수 있다. 이 환경에서는 확인 불가 — 실기기 확인(문제 10) |
| mailto 본문 길이 한도 없음 | 맞음. 긴 글 여러 개면 Android 에서 Intent 가 너무 커서 실패하고 "메일 앱을 찾지 못했어요"가 뜸(문제 1, 중간) |
| 읽지 못한 잠금 상태를 잠김으로 | 켠 적 없는 사람도 잠기고, 화면 잠금이 없으면 풀 길이 없음(문제 3) |
| 지원 메일 설정 | 모양 검사는 mailto 에 안전한 글자만 받음(`?`·`&` 없음) — 좋음. 릴리스 빌드에서 빠뜨리면 신고가 소리 없이 사라짐(문제 13) |

## 추가 확인(문제 없음)

- **잠금 우회 길**: 덮개는 `MaterialApp.builder` 안·Navigator 바깥이라 대화 상자·시트·SnackBar(Scaffold 안)까지 가린다. Offstage → 그리지 않음·누를 수 없음, `ExcludeSemantics` → 화면 읽기에 안 잡힘, `TickerMode` 끔. 초대 링크·앱 링크는 덮개 아래에 I3 화면을 쌓을 뿐이고 연결은 버튼을 눌러야 함(`connect_confirm_screen.dart`). 알림 누름 → 앞으로 옴 → 잠김이면 인증. 앱 전환 미리보기: Android FLAG_SECURE, iOS ScreenGuard. 백엔드를 못 만든 준비 상태는 PairingScope 가 없어 내용이 없다. 복사(Clipboard·SelectableText) 길 없음.
- **FLAG_SECURE**: `MainActivity.onCreate` 에서 `window.setFlags(FLAG_SECURE)` 가 `super.onCreate` 앞에 그대로(`FlutterFragmentActivity`). 알림 채널 붙이기·떼기·권한 결과 넘기기도 옮겨짐. 알림의 PendingIntent 대상 클래스 이름은 같음.
- **신고 메일 내용**: 상대가 보낸 `text` 만(사진·내 글·이름 바뀜 줄 없음), 머리 한 줄 + 고른 글, 이름·시각·ID 없음, 누를 때 지난 글 뺌. 로그 없음. url_launcher_android 는 `launchUrl` 에서 주소를 로그에 찍지 않음(`canLaunchUrl` 의 디버그 로그는 부르지 않음).
- **문구 위치**: 새 화면 글자는 arb(en·ko 모두, 빠진 키 0). Face ID 권한 문구는 `Info.plist` 기본값 + `InfoPlist.strings`(en·ko), `CFBundleLocalizations` en·ko 라 iOS 인증 창의 시스템 버튼도 한국어. Android 인증 창의 **부제는 빠짐**(문제 2).
- **v2 디자인·(제안)**: 잠금 덮개 = 흰 바탕 + 강조 버튼 하나, 신고 화면 = 뒤로·제목·회색 한 줄·목록·강조 버튼 하나, 알림 화면 = 강조 버튼 하나, 설정 행 = 기존 행 모양(켬/끔). 모두 USER_TODO 1절에 (제안)으로 있음. 장식·색 없음.
- **설정 열기**: Android 8+ 알림 설정 → 실패면 앱 정보, `ActivityNotFoundException`·`SecurityException` 잡음, 결과 한 번만. iOS 16+ 알림 설정 URL, 완료 처리기에서 한 번만.
- **켜기·끄기**: 켤 때 인증 성공해야 저장, 끌 때 인증 없음, 저장 실패면 그대로. 세대 번호로 백엔드가 바뀐 뒤 늦은 결과를 버림.

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 12개 × 120 = **1,440개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A08 서버 정적 페이지 | `privacy.html` 신고 절 | 10 | 110 |
| A17 앱 기기 DB | settings `app_lock`, 읽기 실패 | 10 | 110 |
| A18 앱 사라지기 엔진 | 신고 화면의 만료 처리 | 10 | 110 |
| A20 앱 처음 켜기 | 준비 직후 첫 프레임, 모두 지우기 중 덮개 | 10 | 110 |
| A21 앱 친구 연결 | 잠긴 동안 앱 링크 | 10 | 110 |
| A22 앱 대화 목록 | 덮개 아래 목록 | 10 | 110 |
| A23 앱 대화방 | 상대 메뉴 "신고", 신고 화면 | 20 | 100 |
| A26 앱 캡처 막기 | FLAG_SECURE·FragmentActivity, ScreenGuard, 캡처 알림 막기 | 25 | 95 |
| A27 앱 알림 | `openSettings`(Android·iOS), 알림 누름 | 15 | 105 |
| A28 앱 차단·신고·앱 잠금·설정 | 이번 PR 의 중심 | 95 | 25 |
| A29 앱 언어·디자인 | arb 17키, InfoPlist, 인증 창 문구, (제안) 화면 | 45 | 75 |
| A30 CI·의존성·문서 | local_auth 3.0.4·local_auth_android 2.4.0·appcompat 1.7.1, PROTOCOL·USER_TODO·S11.md, 시험 | 30 | 90 |
| **합계** | | **290** | **1,150** |

다른 부분(서버 A01~A07·A09~A13, 암호 A14~A16, A19, A24, A25)은 이번 변경이 닿지 않아 보지 않았다.

## 문제 목록

심각도: 높음 0 · 중간 2 · 낮음 11

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A28-Q019, A23-Q019, A28-Q119, A28-Q063 | **중간** | app/lib/src/features/safety/report_screen.dart:22-34(`reportMailUri`)·100-128(`_send`) | **신고 메일 주소 길이에 한도가 없다.** 글 하나는 최대 4000자, 한국어는 퍼센트 인코딩으로 글자당 9자라 글 하나가 약 36,000자다(W5). Android 는 주소를 Intent 에 실어 보내는데(Parcel 에 글자당 2바이트) 고른 글이 많거나 길면(한국어 긴 글 7~10개 ≈ 0.5~0.7MB) `TransactionTooLargeException` 으로 `startActivity` 가 실패한다. url_launcher 는 `ActivityNotFoundException` 만 false 로 바꾸고 나머지는 PlatformException → `UrlLauncherLinks.open` 이 false → 사용자는 **"메일 앱을 찾지 못했어요"**(틀린 말)를 본다. 괴롭힘이 길고 많을수록 신고가 안 되는 셈. 메일 앱도 긴 mailto 본문을 자를 수 있다. | 본문 전체에 한도(예: 인코딩 뒤 주소 32,000자 또는 글 수·글자 수 상한)를 두고, 넘으면 고르기를 막거나 작은 한 줄 "Pick fewer messages."/"조금만 골라 주세요."(arb, 제안)로 알린다. 한도 안에서만 버튼이 켜지게 하면 가장 단순. 시험: 한국어 4000자 글 10개 → 메일 열기를 부르지 않고 한 줄. |
| 2 | A29-Q097, A29-Q098, A28-Q105 | **중간** | app/lib/src/platform/app_lock_auth.dart:64-67(`AndroidAuthMessages`) | **Android 인증 창 부제가 늘 영어 "Verify identity"다.** local_auth_android 2.4.0 은 `signInHint` 를 BiometricPrompt 부제(`setSubtitle`)로 쓰고, 넘기지 않으면 번역 안 된 영어 기본값을 넣는다(`auth_messages_android.dart:60`). 이 앱은 `signInTitle`·`cancelButton` 만 넘겨서 한국어 휴대폰에서도 잠금을 풀 때마다 "CONTACT 잠금 풀기 / Verify identity / 얼굴·지문 또는…"이 뜬다. CLAUDE.md "화면 글자는 arb" 규칙과 영·한 둘 다 원칙에 어긋난다. | `signInHint` 도 arb 에서 넘긴다(예: 새 키 `appLockHint` "Confirm it's you"/"본인 확인", 또는 부제를 비우고 싶으면 설명과 같은 글 대신 짧은 글). `AppLockTexts` 에 칸 추가, 시험은 가짜 대신 `LocalAuthAppLock` 이 넘기는 `AuthMessages` 를 확인. |
| 3 | A28-Q093, A28-Q119, A28-Q085, A17-Q076 | 낮음 | app/lib/src/features/safety/app_lock.dart:159-170(`_load` 읽기 실패 → 잠김)·355-388(덮개) | **풀 수 없는 잠금에서 빠져나올 길·안내가 없다.** ① 앱 잠금을 켠 뒤 휴대폰 화면 잠금을 끄면 `authenticate` 가 늘 false → 흰 화면 + "잠금 풀기"만(W2). 화면 잠금을 다시 켜면 풀리지만 덮개는 그 사실을 알려 주지 않는다. ② settings 읽기가 실패하면 **켠 적 없는 사람도** 잠기고, 화면 잠금이 없으면 같은 상태(W8). 그동안 메시지는 받아지고 보지 못한 채 사라진다. | 잠긴 채 인증이 실패하면 `canAuthenticate()` 를 보고 false 면 덮개 버튼 아래에 이미 있는 회색 한 줄 `appLockUnavailable`("휴대폰에 화면 잠금을 먼저 설정해 주세요.")을 보인다. ②는 읽기 실패 + 인증 불가일 때 잠그지 않는 것(지킬 수단이 없음)도 생각할 수 있음 — 사용자 결정. |
| 4 | A28-Q075, A28-Q072, A28-Q001 | 낮음 | app/lib/src/features/safety/app_lock.dart:176-178(인증 중 무시)·215-226(`unlock`) | **인증 성공과 뒤로 가기가 겹치면 풀린 채 뒤에 남는다.** 인증 중 생명주기를 모두 버리고, 끝난 뒤 지금 상태를 다시 보지 않는다. 얼굴 인증이 성공하는 순간 홈으로 넘기면(아주 짧은 틈) 앱은 paused 인데 `locked=false` 로 남고, 다음에 누가 열어도 묻지 않는다(W6). 성공한 사람은 주인이라 위험은 작다. | 인증 중 paused·hidden 을 받았는지 표시해 두고, 성공 뒤 첫 생명주기가 `resumed` 가 아니라 이미 지금 상태가 paused·hidden 이면(그리고 Android 기기 암호 화면에서 돌아오는 경우와 구별되게 성공 뒤 일정 시간(예: 2초, [Elapsed]) 안에 resumed 가 안 오면) 다시 잠근다. 시험: W6. |
| 5 | A28-Q075, A28-Q118 | 낮음 | app/lib/src/features/safety/app_lock.dart:186-191 | **한 번 실패한 뒤에는 뒤로 갔다 와도 자동 인증이 다시 뜨지 않는다.** `_autoPrompted` 는 "풀림 → 잠김"일 때만 되돌리므로, 이미 잠긴 채 paused 가 와도 그대로다(W1). iOS 에서 Face ID 창을 홈으로 넘겨 취소하면 이 상태가 되고, 다시 열면 "잠금 풀기"를 눌러야 한다. 명세·주석("잠긴 채 resumed 가 되면 인증을 한 번 자동")과 다르다. | paused·hidden 에서 잠겨 있어도 `_autoPrompted = false`(인증 중이 아닐 때만). 시험: W1 이 2번 부르는지. |
| 6 | A28-Q050, A18-Q050, A23-Q057 | 낮음 | app/lib/src/features/safety/report_screen.dart:62·74-98 | 신고 화면은 대화 엔진의 바뀜 알림이 와야만 지난 글을 뺀다. 만료 엔진 sweep 이 늦거나 실패해 다시 시도를 기다리는 동안(최대 1시간까지 늘어남) 시간이 지난 글이 화면에 남는다(W4). 방 화면은 자체 마감 타이머(`DeadlineTimer`)와 그리기 직전 거르기로 이를 막는다(S6b). 메일에는 들어가지 않음(누를 때 다시 거름). | 방 화면처럼 목록 중 가장 이른 `expiresAt` 에 `DeadlineTimer` 를 걸어 `_load()` 하거나, `build` 에서 `expiresAt <= now` 를 거른다. 시험: W4. |
| 7 | A28-Q001, A28-Q075 | 낮음 | app/lib/src/features/safety/app_lock.dart:355-388, app/lib/src/app.dart(builder) | 잠긴 동안 Android 뒤로 버튼이 덮개 아래 Navigator 에 그대로 가서 방·시트·대화 상자를 닫는다(W3). 내용이 보이지는 않지만 잠긴 앱의 상태가 바뀌고, 풀었을 때 보던 화면이 사라져 있다. | 덮개가 가리는 동안 뒤로 가기를 덮개가 받는다(덮개에 `PopScope(canPop: false)` 는 Navigator 바깥이라 안 먹으므로 `WidgetsBindingObserver.didPopRoute` 에서 `covering` 이면 true 를 돌려 삼키거나, 앱을 뒤로 보내기 `SystemNavigator.pop`). 시험: W3. |
| 8 | A20-Q075, A28-Q074 | 낮음 | app/lib/src/app_state.dart:611(`_set(const Booting())`)·731(`_backend = null` — 알림 없음), app/lib/src/app.dart(`_syncLock`) | 모두 지우기 중에는 화면이 시작 화면(Booting)인데 잠금 저장소가 그대로 붙어 있다(백엔드를 null 로 바꿔도 알리지 않음). 지우는 동안(최대 20초+) 앱을 뒤로 보냈다 오면 시작 화면 위에 잠금 덮개와 인증 창이 뜬다 — 명세 "시작 전(Booting)에는 덮개 없음"과 다름. 지우기가 끝나 이름 화면이 되면 걷힌다. | `_syncLock` 이 `phase is Ready` 일 때만 저장소를 붙이게(`attach(phase is Ready ? backend?.safety?.appLock : null)`). 시험: 지우는 중 paused → resumed → 인증 0번. |
| 9 | A28-Q092, A28-Q075, A29-Q094 | 낮음 | app/lib/src/features/safety/app_lock.dart:179-185(inactive 덮개)·333-341(초점 풀기) | Android 는 창 초점을 잃기만 해도 inactive 다(분할 화면에서 다른 앱 누름, 알림 창, 시스템 대화 상자, 어시스턴트). 그동안 앱 전체가 버튼 없는 흰 화면이고(W7), 덮개가 켜질 때 입력 칸 초점도 풀어 쓰던 키보드가 닫힌다(알림 창을 잠깐 내렸다 올리면 다시 칸을 눌러야 함). 또 Android 사진 고르기(전체 화면 시스템 창)는 paused 라 사진을 고르고 오면 인증을 다시 묻는다. 분할 화면은 USER_TODO 에 한계로 적혀 있으나 키보드 닫힘·사진 고르기는 없다. | 사용자 결정(제안 목록에 보탬): inactive 덮개에서는 초점을 풀지 않기(덮개가 키보드를 가리지 못하는 것만 문제이므로 iOS 앱 전환 때만), 사진 고르기·공유처럼 앱이 띄운 시스템 창 동안은 `VisibleRoom.suspend` 처럼 잠금도 잠시 멈추기. USER_TODO 1절 잠금 항목에 두 가지를 적는다. |
| 10 | A26-Q050, A28-Q075 | 낮음 | app/ios/Runner/ScreenGuard.swift:223-225(`sceneDidActivate` 에서 흰 덮개 걷음) | iOS 에서 돌아올 때 ScreenGuard 흰 덮개는 `didActivate` 에 바로 걷히는데, Flutter 가 그때까지 잠금 덮개 프레임을 아직 내지 못했으면 뒤로 가기 직전의 마지막 프레임(빠르게 잠그면 inactive 덮개 프레임이 그려지기 전의 대화 화면)이 한 프레임 비칠 수 있다. 이 환경에서 확인 불가. | 실기기 확인을 USER_TODO 6절 잠금 항목에 보탠다("잠근 채 돌아올 때 대화가 한 순간도 보이지 않는지, 화면 녹화로 확인"). 비치면 앱 잠금이 켜져 있을 때는 Dart 가 덮개를 그린 뒤 알려 줄 때까지 흰 덮개를 남긴다. |
| 11 | A30-Q113, A29-Q087 | 낮음 | app/android/app/src/main/res/values(-night)/styles.xml | AppCompat 테마는 `android:statusBarColor` 를 `colorPrimaryDark`(기본 회색 #757575)로 잡는다. Android 14 이하에서 시작 화면(첫 프레임 전) 동안 상태 표시줄이 회색으로 보일 수 있다(이전 `Theme.Light` 와 다름). 첫 프레임 뒤에는 Flutter 가 반투명으로 바꿈. | 실기기 확인 항목에 보태고, 다르면 두 테마에 `android:statusBarColor`(흰색)·`android:windowLightStatusBar`(true, API 23+) 를 둔다. |
| 12 | A28-Q054, A28-Q056, A08-Q054 | 낮음 | web/contact/privacy.html:55(영)·113(한), app/lib/src/l10n/app_*.arb `reportNotice`·`reportMailIntro` | ① 처리방침·신고 안내가 "고른 메시지만 나가요"라고만 하고, 메일을 받는 쪽(지원)이 **보낸 사람 메일 주소**를 보게 되고 보낸 메일·임시 보관함에는 그 글이 **사라지지 않고 남는다**는 말이 없다(앱 밖에서는 시간이 지나도 지워지지 않음). ② 본문에서 글 사이 구분이 빈 줄뿐이라 줄바꿈이 있는 글은 경계가 안 보인다(W9). | ① 처리방침 신고 절에 "지원 담당은 보낸 사람의 메일 주소를 봐요. 메일로 보낸 글은 CONTACT 의 시간이 지나도 메일에 남아요." 한 문장(초안, 사용자 확인). ② 글마다 `---` 같은 구분 줄(arb 아님 — 기호만) 또는 번호. |
| 13 | A30-Q112, A28-Q109, A30-Q113 | 낮음 | app/lib/src/config.dart:61-110(`parseSupportEmail` → null 이면 숨김) | 릴리스 빌드에서 `CONTACT_SUPPORT_EMAIL` 을 빠뜨리면 신고가 **소리 없이** 사라진다. 사용자 생성 콘텐츠 앱은 신고 수단이 있어야 해서(App Store 1.2) 심사에서 걸리거나, 신고 없는 앱이 나간다. USER_TODO 7절에 적혀 있으나 빌드가 알려 주지 않는다. 또 시험 공백: 문제 1~9 를 잡는 시험이 없음(긴 신고, Android 인증 창 문구, 실패 뒤 자동 인증, 인증 중 뒤로 감 성공, 뒤로 버튼, 신고 화면 만료). | 앱 동작은 그대로 두고(신고만 숨김), CI 의 릴리스 빌드 단계(S12)에서 `--dart-define=CONTACT_SUPPORT_EMAIL` 이 있는지 검사하는 줄을 둔다(USER_TODO 8절에 "S12 릴리스 빌드 검사" 추가). 시험은 위 W1~W9 를 정식 시험으로. |

## 고칠 목록(② 고침 작업자용)

1. (중간) 신고 메일 길이 한도 + 넘으면 작은 한 줄(문제 1).
2. (중간) Android 인증 창 부제 `signInHint` 를 arb 에서(문제 2).
3. (낮음) 풀 수 없는 잠금 안내 한 줄(문제 3), 성공 뒤 뒤에 남은 경우 다시 잠그기(문제 4), 잠긴 채 뒤로 가면 자동 인증 되돌리기(문제 5), 신고 화면 마감 타이머(문제 6), 잠긴 동안 뒤로 버튼 삼키기(문제 7), Ready 일 때만 잠금 붙이기(문제 8).
4. (낮음, 사용자 확인·문서) inactive 덮개의 초점 풀기·사진 고르기 잠금(문제 9), iOS 돌아올 때 한 프레임·AppCompat 상태 표시줄 실기기 확인(문제 10·11), 처리방침 신고 절 문장·본문 구분(문제 12), 릴리스 빌드의 지원 메일 검사·시험 보탬(문제 13).

## 처리 결과(② 고침, 커밋 628e3eb)

고친 것 10개(중간 2 + 낮음 8, 낮음 중 일부는 부분), 보류 3개(사용자 결정·실기기 확인이라 이 환경에서 할 수 없음). 검정자의 재현 시험 W1·W3·W4·W6·W9 는 고친 코드에서 모두 "재현 안 됨"(재현 기대가 깨짐)으로 확인했고, 같은 내용을 정식 시험으로 넣었다(`app/test/safety/s11b_test.dart` "넓은 검정 고침" 묶음 11개, `app/test/features/room/screenshot_test.dart` 실제 `ContactApp` 2개 — 두 시험은 고치기 전 코드로 되돌리면 실패하는 것도 확인).

| 번호 | 심각도 | 처리 | 내용 |
|---|---|---|---|
| 1 | 중간 | 고침 628e3eb | mailto 주소 전체 64,000자 한도(`reportMailMaxChars`, Android 넘기기 ≈128KB — 가장 긴 한국어 글 하나는 늘 들어감). 넘으면 버튼 꺼짐 + 버튼 위 회색 한 줄 `reportTooLong`, 메일 앱을 부르지 않음(누를 때 한 번 더 막음). 못 열었을 때 글을 "메일 앱을 열지 못했어요"(`reportMailFailed`)로 — 까닭을 단정하지 않음. 시험 `report_too_long_notice`·`report_mail_limit_bounds`·`report_no_mail_app_line` |
| 2 | 중간 | 고침 628e3eb | `AppLockTexts.androidHint` → `AndroidAuthMessages.signInHint`, arb `appLockHint` "Confirm it's you"/"본인 확인". 시험 `app_lock_android_messages_localized`(실제 `LocalAuthAppLock` 이 넘기는 `AuthMessages` 확인)·`app_lock_texts_ko` |
| 3 | 낮음 | 고침(①·② 안내) 628e3eb / ② 정책은 사용자 결정 | 잠긴 채 인증이 실패하면 `canAuthenticate()` 를 다시 보고 false 면 덮개 버튼 아래 회색 한 줄 `appLockUnavailable`. 화면 잠금을 켜고 돌아오면(문제 5 고침으로) 자동 인증이 다시 떠 풀린다 — 이것이 빠져나갈 안전한 길(인증 없이 푸는 길은 두지 않음). 시험 `app_lock_no_device_lock_hint_and_way_out`·`app_lock_read_error_without_device_lock_hint`·`app_lock_cancel_no_hint`. "읽기 실패 + 화면 잠금 없음이면 아예 잠그지 않기"는 보안 정책 바꿈이라 USER_TODO 1절 "결정 필요"로 |
| 4 | 낮음 | 고침 628e3eb | 인증 성공 때 지금 생명주기가 `resumed`(또는 모름)가 아니면 잠긴 채 `resumeGrace`(2초) 동안 `resumed` 를 기다려 그때 풂(Android 기기 암호 화면·iOS Face ID 창에서 돌아오는 길). 안 오면 그대로 잠김, 다음에 돌아오면 다시 물음. 기다리는 동안 버튼 숨김. 시험 `app_lock_success_while_backgrounded_stays_locked`·`app_lock_success_then_quick_resume_unlocks` |
| 5 | 낮음 | 고침 628e3eb | hidden·paused 에서 이미 잠겨 있어도 `_autoPrompted = false`. inactive→resumed(알림 센터)는 그대로 버튼으로만. 시험 `app_lock_auto_prompt_again_after_background`(기존 `app_lock_failure_keeps_cover` 도 통과) |
| 6 | 낮음 | 고침 628e3eb | 신고 화면이 목록 중 가장 이른 `expiresAt` 에 `DeadlineTimer` 를 걸어 다시 읽음(고른 것에서도 빠짐). 시험 `report_drops_expired_on_time` |
| 7 | 낮음 | 고침 628e3eb | `AppLockController` 가 `didPopRoute`·`handleStartBackGesture`(Android 14+ 뒤로 몸짓)에서 `covering` 이면 받아 버림. 이 관찰자는 `ContactApp` 상태가 만들 때 등록되어 MaterialApp 보다 먼저 불린다. 시험 `app_lock_back_button_does_not_pop_under_cover`, 실제 앱 `app_lock_back_button_keeps_room` |
| 8 | 낮음 | 고침 628e3eb | `_syncLock` 이 `phase is Ready` 일 때만 저장소를 붙임. 시험(실제 앱, 백엔드 닫기에서 지우기를 붙잡음) `app_lock_not_during_delete_everything` |
| 9 | 낮음 | 보류: 사용자 결정 | inactive 덮개의 초점 풀기·사진 고르기 뒤 다시 묻기는 동작(제안) 바꿈이라 USER_TODO 1절 "결정 필요"에 두 가지를 적음. 지금 동작은 안전 쪽(더 많이 가림)이라 그대로 둠 |
| 10 | 낮음 | 보류: 실기기 확인 | iOS 돌아올 때 한 프레임은 이 환경에서 볼 수 없음. USER_TODO 6절 S11b 앱 잠금 항목에 "화면 녹화로 한 프레임씩" 확인을 보탬 |
| 11 | 낮음 | 보류: 실기기 확인 | AppCompat 상태 표시줄 색. USER_TODO 6절에 보탬(회색이면 테마에 흰색·밝은 상태 표시줄). 확인 없이 테마를 바꾸면 CI 빌드만으로는 맞는지 알 수 없음 |
| 12 | 낮음 | 고침 628e3eb(② 구분 줄) / ① (초안) 문장 넣고 사용자 확인 | ② 본문 글 사이 `---` 줄(`reportMailSeparator`, 기호라 arb 아님), 시험 `report_mail_uri_encodes`. ① `privacy.html` 신고 절 영·한에 "담당자는 보낸 사람 메일 주소를 봄, 보낸 메일에는 남음" 한 문장을 (초안)/(Draft) 표시로 넣고 USER_TODO 1절에 문구 확인 |
| 13 | 낮음 | 고침(시험) 628e3eb / 릴리스 검사는 S12 로 | 시험 공백은 위 13개로 메움. 릴리스 빌드의 `CONTACT_SUPPORT_EMAIL` 검사는 릴리스 빌드 단계가 S12 에 생기므로 USER_TODO 8절에 "S12 릴리스 빌드 검사" 항목으로 |

고친 뒤 로컬 검사: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed` 변경 없음, `flutter analyze` 문제 없음, `flutter test` **762 통과**·27 건너뜀, e2e(실제 Go 서버 `-web-dir web`) 27 통과, `node --test web/test/*.test.mjs` 9 통과, 서버 `gofmt -l` 없음·`go vet`·`go test -race` 통과(서버는 바뀌지 않음). PROTOCOL 13장 앱 잠금·신고 줄도 같은 커밋에서 고침.
