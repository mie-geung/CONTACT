# 출시 안내 (S12)

사용자가 직접 하는 출시 순서다. 저장소는 **공개**이므로 여기와 저장소 어디에도 실제 열쇠·비밀번호·메일 주소·ID 를 적지 않는다.
아래의 `<…>` 는 모두 자리표시자다. 앱 이름은 **CONNECT**(스토어 이름 "CONNECT: Make it easy", 홈 화면 이름 "CONNECT", 번들 ID `app.mie.connect` — 사용자 결정 2026-12-22). 내부 식별자는 CONTACT 를 그대로 쓴다(9절).

**정해진 것(사용자 결정 2026-12-22, 자세히는 `docs/USER_TODO.md` 0절)**
- 출시 순서: **iPhone 먼저**(4절), Android 는 그 뒤(3·5절의 Firebase·Play 는 "Android 때") — DAY 방식을 기본으로 적용.
- 언어: 앱은 휴대폰 언어를 따른다(영어·한국어). 스토어 기본 언어 **영어(미국)** + 한국어 현지화 — DAY 방식을 기본으로 적용.
- 심사: 사용자가 TestFlight 에서 확인하고 "제출해"라고 말한 뒤에만 제출, 통과 뒤 **수동 출시** — DAY 방식을 기본으로 적용.
- 지원·신고 메일: MIE/DAY 공개 연락 주소를 함께 쓴다. 값은 저장소 밖(빌드 값 `CONTACT_SUPPORT_EMAIL`, 라즈베리파이의 웹 복사본)에서만 넣는다.
- 서버: 라즈베리파이 3B+, 이 Pi 전용 Cloudflare 터널 + 새 서브도메인 하나(`<서버 주소>`) — `server/deploy/PI_GUIDE.md`.

**사용자가 맡겨서 정한 것** — 모두 "추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음"(USER_TODO 1.1절)
- 지원 메일(2번): MIE/DAY 공개 연락 주소. 공개 저장소에는 절대 적지 않는다 — Pi 웹 복사본(PI_GUIDE 6절 `sed`)과 빌드 값 `CONTACT_SUPPORT_EMAIL` 로만.
- 웹 호스팅(3번): **B** — Pi 서버가 `-web-dir` 로 직접 내보낸다(`CONTACT_WEB_BASE` 비움).
- 수출 규정(18번): "표준 암호 알고리즘(직접 만든 것 아님), 처음에는 프랑스에 배포 안 함" → `Info.plist` `ITSAppUsesNonExemptEncryption = false`(4.1절). 제출할 때 사용자가 App Store Connect 에서 확인.
- 출시 나라(20번): 프랑스를 뺀 모든 나라. 가격(21번): 무료.
- iPad(22번): 1.0 은 **iPhone 전용**(`TARGETED_DEVICE_FAMILY = 1`).
- 분류·연령 등급·심사 시험 방법(24번), 5.1.1(iv) 확인 결과(25번): 4.2절 제안대로. 쓰지 않던 `later` 글자는 지움.
- (제안, 제출할 때 사용자가 고름) EU DSA(19번): **거래자 아님**(무료, 돈을 벌지 않음).
- 아직 사용자 몫: Cloudflare Bot Fight Mode 확인(23번), Figma 로 확인할 화면 변경.
- 봉투 크기(4번): **막기** — 모든 봉투가 585바이트 칸부터(S13, 2026-12-22 사용자가 맡긴 결정). `docs/PROTOCOL.md` 6.4·7장.

## 1. 판 올리기

- 판은 `app/pubspec.yaml` 의 `version: 1.0.0+1` 한 줄이다. `+` 앞(1.0.0)은 사람이 보는 판(설정 화면 맨 아래 "CONNECT 1.0.0 · geung"), 뒤(1)는 스토어가 보는 빌드 번호다.
- 스토어에 올릴 때마다 **빌드 번호를 1씩 올린다**(같은 번호는 다시 못 올림). 기능이 바뀌면 판도 올린다(예: 1.0.1+2).
- 서버는 따로 판 번호가 없다. 빌드 시각(`-X main.buildTime=…`, `server/deploy/README.md` 1절)이 그 역할을 한다.

## 2. 릴리스 빌드에 꼭 넣는 값 (빌드 검사)

릴리스 빌드는 아래 두 값이 없으면 **일부러 실패**한다(Android: Gradle `checkContactReleaseDefines`, iOS: Xcode 첫 빌드 단계 "Check release values" = `app/tool/check_release_defines.sh`). 오류에는 빠진 이름만 나온다.

| 값 | 예(자리표시자) | 빠지면 |
|---|---|---|
| `CONTACT_SERVER` | `https://<서버 주소>` (origin 만, 끝에 경로 없음) | 빌드 실패. (검사를 피해 만들어도 앱이 "설정 오류" 화면으로 멈춤) |
| `CONTACT_SUPPORT_EMAIL` | `<지원 메일>` | 빌드 실패. 빌드 검사는 앱과 **같은 규칙**(앞뒤 공백을 지운 뒤 `이름@도메인.최상위`, 영문·숫자·`._%+-`, 254자 이하)이라 끝 점·따옴표·밑줄 도메인 같은 실수도 빌드에서 걸린다. (검사를 피하면 신고 기능이 숨어 App Store 1.2 심사에 걸릴 수 있음) |
| `CONTACT_WEB_BASE` (선택) | 비움 = `<서버 주소>/contact`((제안) 권하는 방식 B — USER_TODO 1.1절 3번). GitHub Pages 면 `https://<사용자>.github.io/contact` | 비우면 서버가 웹 페이지도 내보내는 방식(B) |

```sh
cd app
DEFINES="--dart-define=CONTACT_SERVER=https://<서버 주소> --dart-define=CONTACT_SUPPORT_EMAIL=<지원 메일>"
flutter build appbundle --release $DEFINES     # Android (Play 에 올리는 AAB)
flutter build ipa --release $DEFINES           # iOS (Xcode 아카이브)
```

iOS 는 `app/ios/Flutter/ContactLinks.xcconfig` 의 `CONTACT_LINK_HOST` 도 웹 주소의 호스트로 바꾼다(앱 링크, USER_TODO 2.2절). 이 값은 내 Mac 에서 빌드할 때만 바꾸고 커밋하지 않는다(공개 저장소).

## 3. Android 서명·AAB·Play (Android 때 — iPhone 출시 뒤)

1. 업로드 키 만들기(한 번, 내 컴퓨터에서 — 저장소 폴더 **밖**에 둔다):

   ```sh
   keytool -genkey -v -keystore ~/keys/contact-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```

2. `app/android/key.properties` 를 만든다(`.gitignore` 가 막고 있어 커밋되지 않음 — `git status` 로 한 번 더 확인):

   ```properties
   storeFile=/home/<나>/keys/contact-upload.jks
   storePassword=<키 저장소 비밀번호>
   keyAlias=upload
   keyPassword=<키 비밀번호>
   ```

   이 파일이 있으면 릴리스 빌드가 그 키로 서명한다. 없으면 디버그 키로 서명되어 Play 가 받지 않는다(시험용 빌드일 뿐) — 이때 빌드 출력에 `경고: key.properties 가 없어 디버그 키로 서명합니다` 가 나온다. **이 경고가 나온 빌드는 절대 올리지 않는다**(USER_TODO 3.1절). 네 값 중 하나라도 비면 빌드가 실패한다.
3. Firebase 값(알림, 5절)을 `~/.gradle/gradle.properties` 에 넣는다(없으면 알림만 꺼진 앱이 됨).
4. `flutter build appbundle --release …`(2절) → `app/build/app/outputs/bundle/release/app-release.aab`.
5. Play Console: 앱 만들기(기본 언어 영어 — 미국, 한국어 번역 추가) → **Play 앱 서명** 사용(Google 이 배포 키를 보관, 나는 업로드 키만) → 내부 테스트 트랙에 AAB 올리기.
6. Play 앱 서명의 **앱 서명 키 SHA-256 지문**을 `web/.well-known/assetlinks.json` 의 0으로 채운 자리에 넣고 웹을 다시 올린다(앱 링크).
7. 업로드 키·비밀번호는 비밀번호 관리자에 둔다. 잃으면 Play Console 에서 업로드 키 재설정을 요청해야 한다.

## 4. iOS 아카이브·TestFlight (먼저)

1. Apple Developer(유료 계정 — Push 때문에 무료 팀은 서명 실패): **맨 먼저** Identifiers 에서 `app.mie.connect` 등록, **Push Notifications**·**Associated Domains** 켜기. 등록이 "not available" 로 거절되면 멈추고 새 ID 를 정해 개발 작업으로 바꾼다(9절 "번들 ID 가 든 곳" 전부 — USER_TODO 2.1절).
2. Xcode 로 `app/ios/Runner.xcworkspace` 열기 → Runner 타깃 → Signing & Capabilities → 내 팀 선택(자동 서명). Xcode 가 `project.pbxproj` 에 넣는 `DEVELOPMENT_TEAM` 줄은 커밋하지 않는다(`git diff` 로 보고 되돌린다). **팀 ID 는 비밀이 아니다**(앱 서명과 5번의 AASA 파일로 누구나 볼 수 있음). 커밋하지 않는 까닭은 다른 사람(CI 포함)의 빌드가 내 팀으로 서명하려다 실패하지 않게 하기 위해서다.
3. `flutter build ipa --release …`(2절) → `app/build/ios/ipa/` → Transporter 앱 또는 Xcode Organizer 로 App Store Connect 에 올림. **올릴 때마다 빌드 번호(`+` 뒤)를 올린다**(1절).
4. App Store Connect: 앱 만들기(기본 언어 영어(미국), 한국어 현지화 추가) → TestFlight 내부 시험 → 실기기 점검표(`docs/device_checklist.md`) → **사용자가 확인하고 "제출해"라고 한 뒤** 심사 제출 → 통과하면 **수동 출시**(버전 출시 방법 "이 버전을 수동으로 출시").
   - 스크린샷: iPhone 은 **1206×2622** 또는 **1179×2556** 로 낸다(2026-12 에 받아들여진 크기, 다른 MIE 앱에서 1320×2868 은 거절됨). 1.0 은 iPhone 전용이라 iPad 스크린샷은 필요 없다(USER_TODO 1.1절 22번).
   - **iPad 를 나중에 더할 때**: Runner 세 설정(Debug·Release·Profile)의 `TARGETED_DEVICE_FAMILY` 를 `"1,2"` 로, `Info.plist` 에 `UISupportedInterfaceOrientations~ipad`(iPad 멀티태스킹은 네 방향을 요구함 — 세로만 쓰려면 `UIRequiresFullScreen`)를 다시 넣고, `app/test/platform_config_test.dart` 의 iPhone 전용 검사를 바꾸고, iPad 13형 스크린샷과 iPad 실기기 확인(`docs/device_checklist.md` 6절)을 더한다. 출시 뒤 iPad 를 **빼는 것은** 안 된다.
5. `web/.well-known/apple-app-site-association` 의 `TEAMID` 를 `<Apple Team ID>` 로 바꾸고 웹을 다시 올린다. 이 값은 원래 웹에 공개되지만, 이 공개 저장소에는 적지 않기로 했으므로 **라즈베리파이에 올린 복사본에서만** 바꾼다(`server/deploy/PI_GUIDE.md` 6절). 3절 6번의 `assetlinks.json` 지문도 같다.
6. **수출 규정(암호 사용)**: `Info.plist` 에 답(false)을 넣어 두었다(아래 4.1 — 추천안, 제출할 때 사용자가 확인).
7. 심사 메모(제안): 4.2절의 초안 + 짧은 화면 녹화 링크. 캡처 막기의 보안 입력 칸 방식 때문에 2.5.1 로 거절되면 `Info.plist` 의 `ContactSecureLayer` 를 `false` 로 바꿔 다시 제출할지 결정(USER_TODO 1절).

### 4.1 수출 규정(암호 사용) — 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음

App Store Connect 는 빌드를 올릴 때마다 "이 앱이 암호를 쓰는가 / 면제 대상인가"를 묻는다. 답하기 전에는 TestFlight·심사로 넘어가지 않는다("수출 규정 정보 누락"). `Info.plist` 에 답을 넣어 두면 묻지 않는다.

- **사실**: 앱은 운영체제가 주는 암호(HTTPS) 말고도 **자체 종단간 암호**로 메시지·사진을 암호화한다. 알고리즘은 모두 공개 표준이고 직접 만든 것이 없다(X25519·Ed25519·XChaCha20-Poly1305·HKDF-SHA256·HMAC-SHA256 — IETF RFC 로 공개된 것, Dart `cryptography` 패키지, 서버는 Go 표준 라이브러리). 무료로 일반에 배포한다.
- **정한 답**: "**운영체제 밖의 표준 암호 알고리즘을 쓴다(직접 만든 알고리즘 아님), 처음에는 프랑스 App Store 에 배포하지 않는다**".
- **Apple 문서가 말하는 것**(2026-12-22 확인):
  - "Export compliance documentation for encryption" 표: "Your app uses an industry standard algorithm, not provided within the Apple operating system" → 필요한 서류는 "French encryption declaration" 하나이고, 그 서류는 "only required if you're distributing your app on the App Store in France". 직접 만든(표준 기관이 받아들이지 않은) 알고리즘일 때만 미국 CCATS 가 더 필요하다. — https://developer.apple.com/help/app-store-connect/reference/export-compliance-documentation-for-encryption
  - "Complying with Encryption Export Regulations": `ITSAppUsesNonExemptEncryption` 을 "`NO` … if it only uses forms of encryption that are exempt from export compliance documentation requirements. Otherwise, set it to `YES`." — https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations
  - 서류가 필요 없으면 Info.plist 로 "암호를 안 쓰거나 서류 면제"라고 표시해 매번 묻지 않게 할 수 있다 — https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance , https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-export-compliance-information-for-beta-builds
  - 두 문서를 합치면: 표준 알고리즘 + 프랑스 배포 안 함 = 올릴 서류 없음 = `NO`(false). 그래서 `app/ios/Runner/Info.plist` 에 `ITSAppUsesNonExemptEncryption` = `false` 를 넣었다(이 키 하나만, `ITSEncryptionExportComplianceCode` 는 넣지 않음). `app/test/platform_config_test.dart` 가 지킨다.
- **App Store Connect 에서 직접 답해야 할 때**(키가 무시되거나 App Information → App Encryption Documentation 에서 다시 물을 때) 고를 것: 암호를 쓰는가 → **예**, 어떤 암호인가 → **표준 암호 알고리즘(운영체제 암호 대신 또는 함께 씀)**(직접 만든 알고리즘 아님), 프랑스 App Store 에 배포하는가 → **아니요**. 그러면 서류를 올리라는 단계가 없어야 한다. 서류를 요구하면 멈추고 알려 준다. (화면의 정확한 영어 문구는 바뀔 수 있다.)
- **제출할 때 사용자가 확인한다**: 이 답과 출시 나라(프랑스 뺌)가 맞는지. 위 Apple 문서는 앱 개발자에게 미국 수출 규정(EAR)을 스스로 확인할 책임이 있다고 하며, 면제되는 암호를 쓰면 미국 정부에 연말 자체 분류 보고가 필요할 **수도** 있다고 적는다(같은 "Complying…" 문서의 Important 상자) — 필요한지 애매하면 전문가에게 확인한다.
- **프랑스를 더할 때**: 프랑스 정부(ANSSI)에 암호 신고를 하고 그 서류를 App Store Connect 에 올린다 → Apple 이 준 코드를 `ITSEncryptionExportComplianceCode` 로 넣고 `ITSAppUsesNonExemptEncryption` 을 `true` 로 바꾼다(테스트도 함께 고침) → 출시 나라에 프랑스를 더한다.
- Google Play 는 따로 묻지 않지만 같은 수출 규정 판단이 적용된다(Android 때 Play Console 나라 선택에서 프랑스를 같은 방식으로 다룬다).

### 4.2 심사 대비 점검 (제안 — 2026-12-22, 사용자 확인 필요)

**(1) 권한 안내 화면의 "나중에" 버튼 — App Store 5.1.1(iv)**
- 규칙: 앱이 OS 권한 창 **전에** 자기 안내 화면을 띄울 때, 그 화면에 "나중에/건너뛰기" 같은 나가기 버튼을 두면 거절될 수 있다(안내 뒤에는 반드시 OS 권한 창으로 가야 함).
- 코드 확인 결과 **해당 없음**: 카메라·알림 모두 앱의 안내 화면이 없다.
  - 카메라: QR 찍기 화면(`app/lib/src/features/pairing/scan_screen.dart`)에 들어가면 바로 OS 카메라 권한 창이 뜬다. 거절하면 같은 자리 한 줄 "Allow camera access in Settings."만(버튼 없음). 이유 문구는 `Info.plist` `NSCameraUsageDescription`.
  - 알림: 첫 친구 연결 뒤 앱이 앞에 있을 때 한 번 바로 OS 창(`app/lib/src/app_state.dart` `_maybeAskPush` → `push_registrar.dart`). 앞 화면 없음.
  - 사진: PHPicker 라 보통 권한 창 자체가 없다.
  - `app_en.arb`·`app_ko.arb` 의 `later`("Later"/"나중에")는 **아무 화면에서도 쓰지 않는** 남은 글자다. `notNow`("Not now")는 초대 연결 확인 화면(I3)의 버튼으로 권한과 상관없다.
- 화면은 바꾸지 않는다(추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음). 쓰지 않던 `later` 글자는 지웠다(2026-12-22). 나중에 권한 안내 화면을 만들게 되면 버튼은 "계속(Continue)" 하나만 두고 그 뒤 OS 창을 띄운다.

**(2) 분류·연령 등급**
- (제안) 기본 분류 **소셜 네트워킹(Social Networking)**, 두 번째 분류는 비움(필요하면 유틸리티). Play 는 **통신(Communication)**(6절과 같음).
- 연령 등급 설문(Apple): 정직하게 "사용자 간 메시지·채팅 있음", "사용자 생성 콘텐츠(사진) 있음", 웹 무제한 접근·도박·폭력 등은 없음, 앱 안에 **신고·차단 있음**. 1:1 메시지·사진을 주고받는 메신저는 보통 13+ 안팎으로 나오며, 설문 결과가 정하는 대로 따른다(일부러 낮추지 않는다). Play 는 IARC 설문에 "사용자 간 소통·사진 공유 있음".
- 사용자 생성 콘텐츠 규칙(1.2): 신고(메일, `CONTACT_SUPPORT_EMAIL`)·차단이 있고 지원 페이지에 연락처가 있다. 종단간 암호라 서버가 내용을 걸러 낼 수 없다는 점은 심사 메모에 밝힌다.

**(3) 심사관이 1:1 대화를 혼자 시험하는 법 (뒷문 계정 없이)**
계정·로그인이 없으므로 "데모 계정"이 필요 없다. 서버에 심사용 예외·숨은 계정은 **두지 않는다**.
- ① 두 기기: 심사관이 iPhone 두 대(또는 iPhone 과, iPhone 앱을 호환 모드로 돌리는 iPad)에 설치 → 둘 다 "Add a friend" → 한쪽이 보이는 QR 을 다른 쪽이 "Scan friend's QR" 로 찍음 → 바로 대화.
- ② 한 기기만 있을 때: 심사관이 앱에서 "초대 링크 보내기"로 링크를 만들어 App Store Connect 의 심사 메시지로 보내 주면, 사용자가 자기 시험 기기에서 그 링크로 연결해 답장한다(심사 기간 동안 시험 기기를 켜 두고 앱을 열어 둠). 초대 링크는 24시간·한 번용이라 미리 심사 메모에 넣어 두지 않는다.
- ③ 짧은 화면 녹화(두 기기 연결 → 글·사진 → 시간 바꾸기 → 사라짐)를 심사 메모에 링크로 붙인다.
- 심사 메모 초안(영어):

  ```
  CONNECT has no accounts or logins. People connect in person by scanning a QR code, or with a one-time invite link.
  To test 1:1 chat: install on two devices (e.g. two iPhones). On both, tap "Add a friend". Device A shows its QR code; on device B tap "Scan friend's QR".
  If you only have one device: on the "Add a friend" screen tap "Send invite link" and send us the link in App Review messages. Our test device will join and reply.
  Messages are end-to-end encrypted, so the server cannot read or filter content. To block or report, tap the friend's name at the top of a chat.
  Screen recording of the flow: <화면 녹화 링크>
  ```

**(4) App Store Connect 에서 고를 것** (USER_TODO 1.1절 18~24번)
- 분류·연령 등급·심사 시험 방법: 위 (2)·(3) 대로 — 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음.
- 가격 **무료**, 출시 나라 **프랑스를 뺀 모든 나라** — 추천안으로 정함(2026-12-22, 사용자가 맡김) — 나중에 바꿀 수 있음.
- 수출 규정: 4.1절(`Info.plist` false). 제출할 때 확인.
- EU 디지털 서비스법(DSA) 거래자 여부: (제안) **거래자 아님**(무료, 앱 안 결제·광고 없음) — 사용자가 App Store Connect 에서 직접 고른다. 거래자라고 답하면 주소·전화·메일이 EU 스토어에 공개된다. 답하지 않으면 EU 에 배포되지 않는다.

## 5. 알림 설정 (Firebase·APNs) — 자리표시자만

iPhone 먼저이므로 지금은 **iOS (APNs)** 만 하면 된다. Android (FCM) 는 Android 때.

**Android (FCM)**
1. Firebase 콘솔에서 프로젝트 만들기(Google Analytics **끔**) → Android 앱 `app.mie.connect` 추가.
2. 내려받은 `google-services.json` 은 저장소에 넣지 않는다. 그 안의 네 값을 `~/.gradle/gradle.properties` 에 옮긴다:

   ```properties
   contactFirebaseAppId=<client[0].client_info.mobilesdk_app_id>
   contactFirebaseApiKey=<client[0].api_key[0].current_key>
   contactFirebaseProjectId=<project_info.project_id>
   contactFirebaseSenderId=<project_info.project_number>
   ```

3. 프로젝트 설정 → 서비스 계정 → 새 비공개 키(JSON) → 라즈베리파이 `/etc/contact/secrets/fcm.json`(0600) → `server/deploy/README.md` "알림 켜기".

**iOS (APNs)**
1. Certificates, Identifiers & Profiles → Keys → 새 키, Apple Push Notifications service 체크(환경을 고르게 되어 있으면 Sandbox & Production).
2. `.p8` 파일·Key ID(10자)·Team ID(10자) → 라즈베리파이 `/etc/contact/secrets/apns.p8` + `config.json` 의 `apns_key_id`·`apns_team_id`·`apns_topic: "app.mie.connect"`.
3. `.p8` 은 한 번만 내려받을 수 있다. 비밀번호 관리자에 보관.

서버 로그 `알림: APNs 켬, FCM 켬` 을 확인하고 점검표 9절로 실제 알림을 본다.

## 6. 스토어 글 (영어 기본 + 한국어) — 초안

**스토어 이름(30자 이하)**: `CONNECT: Make it easy`(21자, 영어·한국어 같음) · **홈 화면 이름**: `CONNECT` · **부제(iOS, 30자)**: `Messages that disappear` / `사라지는 1:1 메시지`

**짧은 설명(Play, 80자)**
- en: `1:1 messages and photos that disappear on time. No account, no phone number.`
- ko: `정한 시간이 지나면 사라지는 1:1 메시지와 사진. 가입도 전화번호도 없이.`

**긴 설명 (en)**
```
CONNECT is a calm 1:1 messenger where every message has an end.

• Messages and photos disappear after the chat's time — 1 hour, 24 hours or 7 days — even if unread.
• No sign-up, no phone number, no email. Just a name. Your identity is a key made on your phone.
• Connect in person with a QR code, or with a one-time invite link that expires in 24 hours.
• End-to-end encrypted. The server can't read your messages and doesn't keep who sent them.
• Changing a chat's time needs both people to agree.
• Screenshots are blocked on Android. On iPhone, the other person is told when you take one.
• Notifications say only "New message".
• Optional app lock with Face ID, fingerprint or your phone passcode.

If you lose your phone, your friends list goes with it — that's by design.
Another camera can always photograph a screen; please only share what you're comfortable with.
```

**긴 설명 (ko)**
```
CONNECT는 모든 메시지에 끝이 있는 조용한 1:1 메신저예요.

• 메시지와 사진은 대화방의 시간(1시간·24시간·7일)이 지나면 사라져요. 읽지 않았어도요.
• 가입·전화번호·이메일이 없어요. 이름 하나면 돼요. 휴대폰 안에서 만든 열쇠가 나예요.
• 만나서 QR 코드로, 또는 24시간 뒤 사라지는 한 번용 초대 링크로 연결해요.
• 종단간 암호화. 서버는 메시지를 읽을 수 없고, 누가 보냈는지 남기지 않아요.
• 대화방 시간을 바꾸려면 두 사람이 모두 수락해야 해요.
• Android에서는 캡처가 막히고, iPhone에서는 캡처하면 상대에게 알려요.
• 알림에는 "새 메시지"만 보여요.
• 원하면 Face ID·지문·휴대폰 암호로 앱을 잠글 수 있어요.

휴대폰을 잃으면 친구 목록도 함께 사라져요 — 일부러 그렇게 만들었어요.
다른 카메라로 화면을 찍는 것은 막을 수 없으니, 편한 것만 나눠 주세요.
```

**키워드(iOS, 제안)**: `private,disappearing,ephemeral,encrypted,messenger,chat,secure,no account`
**분류**: 소셜 네트워킹(iOS) / 통신(Play). **연령**: 사용자 생성 콘텐츠·익명 대화 → 설문에 "사용자 간 소통 있음, 신고·차단 있음".
**지원 주소**: `https://<서버 주소>/contact/support.html`, **개인정보 처리방침**: `https://<서버 주소>/contact/privacy.html`(호스팅 B 일 때. 심사 중에는 Pi 를 켜 둔다).
**스크린샷**: 시작·대화 목록·대화방·친구 연결·시간 바꾸기 화면. 앱이 캡처를 막으므로(Android FLAG_SECURE, iPhone 보안 칸) 기기에서 찍으면 빈 화면이 나올 수 있다 → (제안) Figma v2 시안 이미지를 스토어 규격 크기로 내보내 쓴다(사용자 결정, Figma AI 기능은 쓰지 않음).

## 7. 개인정보 라벨 (제안 — 사용자가 최종 판단)

우리 서버가 갖는 것: 기기 ID(공개 열쇠에서 만든 무작위 같은 값)·서명 공개 열쇠, 배달 토큰 해시, 알림 토큰(Apple·Google 이 준 값), 마지막 사용 날짜, 받은 봉투 누적 번호, 만료 전 암호문(받는 기기 ID·서버가 받은 시각·만료 시각, 사진은 바이트 수와 함께), 초대(만든 기기 ID·만료 시각). 이름·전화번호·메일·연락처·위치·IP 기록 없음. 다만 서버를 고친 운영자나 Cloudflare 는 요청이 오가는 순간 IP·시각·기기 ID 를 맞춰 누가 누구에게 보냈는지 짐작할 수 있다(`docs/THREAT_MODEL.md` 3절) — 스토어 글·라벨 설명이 이보다 큰 약속("누가 보냈는지 알 수 없다")을 하지 않게 한다.

- **App Store "앱 개인정보"**: (제안) "Identifiers → User ID / Device ID — App Functionality, 사용자와 연결 안 됨, 추적 안 함"을 적는다. 메시지·사진은 종단간 암호화라 개발자가 읽을 수 없고 만료 때 지워지므로 "수집"으로 보지 않는다(Apple 정의: 요청 처리에 필요한 기간보다 오래 보관하는 것). 판단이 애매하면 "Other User Content — App Functionality"를 더하는 쪽이 안전하다.
- **Google Play "데이터 보안"**: (제안) "기기 또는 기타 ID — 앱 기능, 수집(공유 안 함), 전송 중 암호화, 사용자가 삭제 요청 가능(앱의 모두 지우기)". 종단간 암호화된 메시지·사진은 Play 기준상 공개 대상이 아니다. **Google ML Kit(QR 찍기)** 의 사용 통계가 실제로 나가는지 확인한 결과에 따라 "앱 상호작용·진단"을 더한다(USER_TODO 3.3절).
- 공통으로 설명에 적을 것: 접속할 때 IP 주소는 Cloudflare(터널)와 서버가 순간적으로 보지만 서버는 저장하지 않는다(`docs/THREAT_MODEL.md` 3절). 처리방침(`web/contact/privacy.html`)과 같은 말이어야 한다.

## 8. 아이콘 바꾸기

지금은 Flutter 기본 아이콘이다(디자인에 아이콘이 없어 만들지 않음). 1024×1024 PNG(투명 없음, 흰 바탕)를 준비하면:

```sh
cd app
flutter pub add --dev flutter_launcher_icons
# pubspec.yaml 에 추가:
# flutter_launcher_icons:
#   android: true
#   ios: true
#   image_path: "assets/icon/icon.png"
#   remove_alpha_ios: true
#   adaptive_icon_background: "#FFFFFF"
#   adaptive_icon_foreground: "assets/icon/icon_foreground.png"
dart run flutter_launcher_icons
```

알림 작은 아이콘(`res/drawable/ic_stat_message.xml`)은 따로이며 그대로 둔다. 시작 화면(스플래시)은 이미 흰 바탕이다.

## 9. 앱 이름 (정해짐: CONNECT)

사용자 결정(2026-12-22): 앱 이름 **CONNECT**, 스토어 이름 **"CONNECT: Make it easy"**(같은 이름 "Connect …" 앱이 이미 있어 뒤 글을 붙임), 홈 화면 이름 **CONNECT**, 번들 ID **`app.mie.connect`**(MIE 규칙 app.mie.<앱>, 아직 어디에도 등록 전이라 바꿈).

이름이 보이는 곳(모두 CONNECT 로 바꿈): `app/ios/Runner/Info.plist`(`CFBundleDisplayName`·`CFBundleName`), `app/android/app/src/main/AndroidManifest.xml`(`android:label`), `app/lib/src/l10n/app_en.arb`·`app_ko.arb`(시작 화면 로고·설정 맨 아래·잠금·신고 문구 등), iOS `InfoPlist.strings`(Face ID 문구), `web/contact/*.html`(제목·로고·본문), 6절 스토어 글.

번들 ID 가 든 곳(모두 `app.mie.connect`): Android `applicationId`·`namespace`·Kotlin 폴더(`kotlin/app/mie/connect`), iOS `PRODUCT_BUNDLE_IDENTIFIER`, 메서드 채널 이름(`app.mie.connect/push` 등 — Dart·Kotlin·Swift 양쪽 같게), 웹 `.well-known` 두 파일, 서버 `apns_topic` 권장값, CI 검사. **출시한 뒤에는 번들 ID 를 바꾸지 않는다**(바꾸면 다른 앱이 됨).

**내부 식별자는 CONTACT 유지**(화면에 보이지 않고, 바꾸면 위험만 늘어서): 암호 라벨(`CONTACT-v1 …`)·HTTP 헤더(`X-Contact-…`)·웹 주소 경로(`/contact/…`)·앱 전용 주소(`miecontact://`)·빌드 설정 이름(`CONTACT_SERVER` 등)·Dart 패키지 이름(`contact`)·DB·비밀 보관 키 이름·서버 프로그램·서비스 이름(`contact-server`)·저장소·Drive 이름. 까닭은 `docs/PLAN.md` "이름과 내부 식별자".
