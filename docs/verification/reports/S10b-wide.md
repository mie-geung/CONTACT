# S10b 넓은 검정 보고 (PR #12, 브랜치 `s10b-push-app`)

- 대상: `git diff origin/main...origin/s10b-push-app` (커밋 7f951e2, 32개 파일), 명세 `docs/stages/S10.md` S10b(+ "네이티브 코드 검토 체크리스트" 14항목), `docs/PROTOCOL.md` 3.2·3.5·DB 절, 기준 `docs/verification/PERSPECTIVES.md`.
- 검정자는 코드를 고치지 않았다. Kotlin 3개(`PushService.kt`·`PushChannel.kt`·`MainActivity.kt`), Swift 2개(`Push.swift`·`AppDelegate.swift`), `build.gradle.kts`, `AndroidManifest.xml`, 자원 XML 5개, `Runner.entitlements`, `project.pbxproj`, `Localizable.strings` 2개, Dart(`push.dart`·`push_registrar.dart`·`app_state.dart`·`api_client.dart`·`fake_api_client.dart`·`wiring.dart`·`settings_repo.dart`), CI, 문서 차이를 한 줄씩 읽었다.
- **CI**: GitHub Actions 가 결제 문제로 작업을 시작하지 못한다(코드 문제 아님). 규칙대로 CI 검사를 로컬에서 모두 돌렸다.
  - app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 통과, `flutter analyze` "No issues found", `flutter test` **450개 통과**(19개 건너뜀 — e2e 등 조건부).
  - server: `gofmt -l .` 없음, `go vet ./...` 통과, `go test -race -count=1 ./...` 모든 패키지 통과.
  - e2e: 서버를 직접 빌드해 **빈 포트**(127.0.0.1 의 임의 포트)에 `-web-dir web`·`-config app/test/e2e/server-config.json` 으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **19개 통과**(이번 PR 의 `push_e2e_test.dart` 4개 포함). 서버 로그는 시작·종료 줄과 `알림: APNs 꺼짐, FCM 꺼짐` 뿐(토큰·ID 없음).
  - web: `node --test web/test/*.test.mjs` 7개 통과(이번 PR 은 web 을 건드리지 않음).
  - **Android/iOS 빌드는 이 환경에서 할 수 없다**(Android SDK·Xcode 없음, Google Maven `dl.google.com` 접속 막힘). 아래 체크리스트대로 눈으로 줄마다 확인했다. `docs/USER_TODO.md` 8절 "CI 복구 후 확인"에 "PR #12 Android/iOS 빌드 미확인" 줄이 이미 있음을 확인했다(개발자가 적음).
- **직접 짠 확인 시험**(`/tmp/s10b-wide/probe`, 앱 사본, 커밋하지 않음): ① 권한은 허락된 채 토큰만 일시적으로 null → 서버 토큰 DELETE 됨(1번 확인), ② 권한 묻기 판단이 도는 중 들어온 두 번째 신호가 버려짐(2번 확인).
- 그 밖 확인 자료: FlutterFire `firebase_core 5.3.0` 의 `FirebaseSDKVersion=35.3.0`(pub 캐시) → BoM 35.3.0 이 실제 판임. FlutterFire `firebase_messaging 17.2.0` 소스로 `RemoteMessage.getTtl()`·`getSentTime()`·`getData()`, `getMyMemoryState`/`IMPORTANCE_FOREGROUND` 앞 판별 방식, `FirebaseMessaging.getInstance().getToken()` 이름 확인. Flutter 엔진 소스(`FlutterAppDelegate.mm`)로 `didRegisterForRemoteNotificationsWithDeviceToken`·`didFail…` 구현이 있고(Swift `override`+`super` 가능 — `UIApplicationDelegate` 채택으로 비춰 보임), 엔진이 `UNUserNotificationCenter.delegate` 를 스스로 설정하지 않음(우리 대리자가 덮이지 않음)을 확인.

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 7개 × 120 = **840개 관점**.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A27 앱 알림 | 이번 PR 의 본체(네이티브·Dart·권한·지우기) | 90 | 30 |
| A19 앱 서버 클라이언트·실시간·재시도 | `setPush`·`clearPush`·`registrationCount`, 재등록 흐름 위에 얹음 | 30 | 90 |
| A30 CI·빌드·의존성·문서 | firebase-bom·core-ktx, resValue·AGP 9, keep.xml, CI 새 단계 2개, PROTOCOL·USER_TODO·S12 | 42 | 78 |
| A17 앱 기기 DB·필드 암호화 | settings 열쇠 3개(해시·시각·물음) | 14 | 106 |
| A21 앱 친구 연결 | 첫 연결 뒤 권한 묻기(`backend.changes` 듣기) | 12 | 108 |
| A26 앱 캡처 막기 | `MainActivity` 에 코드 더함 — FLAG_SECURE 순서 유지 확인 | 8 | 112 |
| A01 서버 기기 등록·삭제 API | 앱이 부르는 `PUT/DELETE /v1/devices/me/push` 와 서버 처리 일치 | 12 | 108 |
| **합계** | | **208** | **632** |

해당 없음의 대부분은 화면·디자인(이번 PR 은 화면이 없음), 암호 원시 연산, 봉투·blob·초대 경로다.

## 요청받은 항목별 확인 결과(요약)

| 항목 | 결과 |
|---|---|
| 컴파일 오류 가능성(Kotlin) | import 모두 있음(`ActivityCompat`·`NotificationManagerCompat`·`ContextCompat`·`FirebaseApp`·`FirebaseMessaging`·`RemoteMessage`·`FlutterEngine`). `message.ttl * 1000L`(Int×Long→Long), `sentTime`(Long), `messaging.token`(null 확인 뒤 스마트 캐스트), `task.result`(성공일 때만), `isNullOrEmpty` 뒤 `String` 스마트 캐스트, `onRequestPermissionsResult(Int, Array<out String>, IntArray)`·`configureFlutterEngine`·`cleanUpFlutterEngine` 서명이 FlutterActivity 와 같음, `lockscreenVisibility`(getter·setter 둘 다 있음), `getSystemService(Class)`(API 23+). `@Suppress("DEPRECATION")` 은 판에 따라 경고가 없어도 무해. 눈으로는 오류 없음. |
| 컴파일 오류 가능성(Swift) | `SWIFT_VERSION = 5.0` — UIKit 의 MainActor 표시는 Swift 5 에서 오류가 아님. `Data.range(of:options:in:)`·`subdata(in:)`·`PropertyListSerialization.propertyList(from:options:format:)`·`setBadgeCount(_:withCompletionHandler:)`(16+ 분기)·`.ephemeral`(14+, 배포 대상 15) 서명 맞음. `try? … as? [String: Any]` 평탄화 맞음. `#if targetEnvironment(simulator)` 양쪽 모두 반환. 대리자 메서드 이름(`willPresent`·`didReceive`) 정확. 옵셔널 처리(`guard let self`, `apnsKind` nil → null) 맞음. |
| 채널 결과 두 번 호출 | Android: `token` 은 `OnceReply`(시간 초과와 Task 완료가 둘 다 와도 한 번), 권한은 `pendingPermission` 을 먼저 비우고 부름(결과 도착·`unregister` 어느 쪽이든 한 번), 나머지는 즉시 한 번. iOS: 기다리는 쪽 목록을 비운 뒤 한 번씩, 권한·상태·지우기는 갈래마다 한 번, `self` 없으면 `result(nil)`. 문제 없음. |
| 메인 스레드 | Android 채널 처리·Task 완료 듣개·시간 초과 모두 메인 Looper. `onMessageReceived` 는 FCM 일꾼 스레드지만 UI 없음(알림 만들기는 어느 스레드든 됨). iOS: `getNotificationSettings`·`requestAuthorization` 콜백 → `DispatchQueue.main.async` 에서 `result`·`registerForRemoteNotifications`·`askingPermission` 만짐, `didRegister…` 는 UIKit 이 메인에서 부름. 문제 없음. |
| 알림에 내용·이름이 들어갈 여지 | Android: `{"k":"n"}` 정확히 하나일 때만, 제목 없음(`setContentTitle` 없음), 글은 `R.string.new_message` 고정, `setTicker` 없음, 공개 표시도 고정 문구. iOS: 서버 상수 본문의 `loc-key` `NEW_MESSAGE` 가 `Localizable.strings` 키와 정확히 같음(서버 `apns.go:17` 확인). 문제 없음. |
| 앞에 있을 때 안 띄우기 | Android `getMyMemoryState` 의 `importance <= IMPORTANCE_FOREGROUND`(화면 꺼진 TOP 은 325 라 띄움 — Flutter 도 paused 로 실시간을 닫으므로 맞음). iOS `willPresent` → `completionHandler([])`. 문제 없음. |
| 만료 시 지우기 | Android API 26+ `setTimeoutAfter(left)`, `left ≤ 0` 안 띄움, 7일로 자름, 같은 tag·id 로 덮음(주석에 한계). 기기 시계가 늦으면 알림이 만료 뒤에도 그만큼 남음(5번, 낮음). iOS 는 앱이 돌 때만 지움(명세의 한계, PR·S12 에 적힘). 앞으로 올 때마다·켤 때·"처음부터 다시" 뒤 `clearAll`(iOS 배지 0 포함). |
| Firebase 통계·자동 초기화 끔 | 매니페스트 meta-data 3개(`firebase_messaging_auto_init_enabled=false`, `firebase_analytics_collection_deactivated=true`, `delivery_metrics_exported_to_big_query_enabled=false`). 의존성은 BoM + `firebase-messaging` + `core-ktx` 만, analytics 없음, google-services 플러그인·JSON 없음. |
| cct 제거 유지 | S5 의 `tools:node="remove"` 줄은 그대로(차이는 그 뒤에만 더함). 기존 CI "합쳐진 매니페스트 검사"(빈 목록이면 실패) 그대로, 새 "가짜 속성 빌드" 단계에도 cct 검사가 있으나 빈 목록 확인이 없음(4번, 낮음). |
| 권한 묻기 시점 | 방이 처음 생긴 뒤(내가 연결·상대가 연결 모두 `backend.changes` 로), 앱이 앞(`_foreground`)·`Ready` 일 때만. 창을 실제로 띄웠을 때만 `push_asked`(unavailable 은 다시), 거절은 다시 안 물음, 이미 방이 있는 채 올린 사용자는 켤 때 물음. 시험 4개 확인. 드문 경쟁(2번, 낮음). Android 12 이하는 권한이 기본 허락이라 첫 친구 연결 전(첫 실행)부터 토큰을 받음(3번, 낮음). |
| 토큰 해시 저장·로그 노출 | settings 에 SHA-256(kind‖0x00‖token) b64u·시각·"1" 만, 원문 없음(`push_registrar_stores_hash_not_token`·`…real_settings_have_hash_only`). `PushToken.toString` 이 토큰을 숨김, 예외 문구에 값 없음, Kotlin·Swift 에 `Log`/`NSLog`/`print` 없음(diff 검색), Gradle 오류에 속성 이름만. 저장소에 실제 Firebase 값 없음(`AIza`·`1:…:android:` 검색 빈 결과). |
| 등록기 경쟁·폭주 | 한 번에 하나(`_running` + `_again` 으로 한 번 더), 묻기도 하나. 네트워크는 "할 때"(바뀜·24시간·프로세스 첫 번·재등록·시계 뒤로)만. 실패 뒤 다시 시도는 앞으로 올 때뿐이라 폭주 없음. **권한은 있는데 토큰을 일시적으로 못 받으면 서버 토큰을 지움**(1번, 중간). 재등록이 같은 프로세스 안에서 앞에 있는 동안 일어나면 다음 앞으로 옴까지 모름(6번, 낮음). |
| 서버 API 와 일치 | PUT 본문 `{"kind","token"}`(서버 `strict.DecodeJSON` 과 같은 두 필드), kind 3개·토큰 1~4,096 출력 가능 ASCII 를 앱도 같은 규칙으로 미리 거름, DELETE 본문 없음(서버 최대 0바이트). 가짜 서버도 APNs 소문자·같은 토큰 다른 기기 지우기를 흉내. e2e 로 204/400 확인. |
| e2e(빈 포트) | 임의 빈 포트에서 19개 통과. `push_e2e_test.dart` 는 `test()`(실제 HTTP), 끝에 기기 삭제로 정리. |
| S6b 와 겹침 | S6b 브랜치·`/home/user/wt-s1` 진행 중 변경 모두 `app_state.dart`·`api_client.dart`·`fake_api_client.dart`·arb 를 같이 고치지 않음, 새 `ApiClient` 구현도 없음 → 겹치는 것은 `docs/USER_TODO.md` 뿐(rebase 때 양쪽 줄 살리기). |

## 네이티브 코드 검토 체크리스트(명세 14항목)

| # | 결과 |
|---|---|
| 1 | 통과. BoM `35.3.0` 하나로 고정(FlutterFire 5.3.0 이 같은 판을 씀 — 실재 확인), `firebase-messaging`·`androidx.core:core-ktx:1.16.0` 만, 플러그인·JSON 없음, `buildFeatures { resValues = true }` 있음. BoM 안의 messaging 판(26.0.3)은 Maven 접속이 막혀 확인 못 함. |
| 2 | 통과. 네 이름 정확, `resValue("string", …)`, 넷 다 있을 때만, 일부면 `GradleException`(이름만), 값 모양 검사(`[A-Za-z0-9:_.-]{1,200}` — XML·`@`/`?` 참조 해석 막음), 값 출력 없음, 저장소에 실제 값 없음. |
| 3 | 통과. `res/raw/keep.xml` 의 `tools:keep` 네 개. |
| 4 | 통과. `POST_NOTIFICATIONS`, `.PushService` `exported="false"` + `MESSAGING_EVENT`, meta-data 3개, S5 cct 제거 줄 그대로. |
| 5 | 통과(낮음 5번 제외). data 정확히 `{"k":"n"}`, 앞 판별, API 26 확인 뒤 채널·`setTimeoutAfter`, 0 이하 안 띄움·7일 자름, `FLAG_IMMUTABLE`, `VISIBILITY_PUBLIC`(채널 잠금 화면도 PUBLIC), 제목 없음, `areNotificationsEnabled` + 13+ 권한 확인 + `SecurityException` 잡음, `onNewToken` 빈 몸, `Log` 없음. |
| 6 | 통과. 채널 이름·메서드 이름 4개가 Dart·Swift 와 같음(시험 `channel_and_method_names_match_dart`), Task 실패·10초 → null, `getApps` 비면 null, 결과 한 번. |
| 7 | 통과. FLAG_SECURE 를 `super.onCreate` 앞에 두는 S9a 코드 그대로, 채널 붙이기·떼기·권한 결과 넘김만 더함. 요청 번호 4610 만 받음. |
| 8 | 통과. `values/`(영어 기본)·`values-ko/` 의 `new_message`·`channel_messages`, 머리 주석에 arb 예외 까닭. 작은 아이콘은 `#FFFFFFFF` 한 색 말풍선. |
| 9 | 통과. 기존 associated-domains 그대로 + `aps-environment`=`development`, 괄호·키 짝 맞음. |
| 10 | 통과. 새 ID `C0A7B5EA2F00000A0000000{1..6}` 24자리 16진, 다른 ID 와 겹치지 않음, 쓰인 횟수(선언·Sources/Resources·그룹·변형 묶음)가 기존 `InfoPlist.strings` 모양과 같음, 기존 항목 지움 없음. `knownRegions`·`CFBundleLocalizations` 에 en·ko 있음. |
| 11 | 통과. 대리자를 `super` 전에, 토큰 콜백 2개 `override`+`super`, 채널은 `didInitializeImplicitFlutterEngine` 의 `registrar(forPlugin: "ContactPush")`, BackupExclusion·ScreenGuard 그대로. |
| 12 | 통과. `willPresent` → `[]`, `didReceive` → `completionHandler()` 만, 소문자 16진(`%02x`), 환경 판별(provision → aps-environment, 파일 없으면 `apns`, 시뮬레이터 sandbox, 읽기 실패·모르는 값 nil), 10초, 결과 한 번, 메인 스레드. |
| 13 | 통과. 키 `NEW_MESSAGE` 가 서버 상수와 같음, `;` 끝, UTF-8. |
| 14 | 통과. 로그·예외·시험에 토큰 원문이 남는 곳 없음(시험의 가짜 토큰 글자만), `pubspec.yaml`·`pubspec.lock` 변경 없음. |

## 문제 목록

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A27-Q073, A27-Q066, A27-Q085 | **중간** | `app/lib/src/net/push_registrar.dart:140` (`if (token == null)` 갈래), 시험 `app/test/net/push_registrar_test.dart:123`·`app/test/e2e/push_e2e_test.dart:162` | 알림 권한은 허락된 채 `token()` 이 **일시적으로** null 이어도(iOS 10초 안에 `didRegister…` 가 안 옴·`didFail…`, Android Task 실패 — Play 서비스 갱신 중·네트워크) 마지막 성공 값이 있으면 `DELETE /v1/devices/me/push` 를 보낸다. 우리 서버로는 연결되는데 APNs/FCM 등록만 늦은 순간이면 멀쩡한 서버 토큰이 지워지고, 사용자가 곧 앱을 뒤로 보내면 **다음에 앱을 열 때까지 알림이 하나도 오지 않는다**(조용한 기능 고장). 확인 시험(`/tmp/s10b-wide/probe`)에서 `[put, delete]` 를 봤다. 지금 시험은 이 동작을 "옳다"고 굳히고 있다. 명세 뜻("Firebase 값 없음·권한 거절"이면 DELETE)과도 다르다 — Firebase 값 없음은 빌드마다 고정이라 마지막 성공 값이 생길 수 없다. | `granted == false`(권한을 끔)일 때만 DELETE 하고, 허락된 채 토큰이 null 이면 아무것도 하지 않는다(성공 값 유지 → 다음 앞으로 옴에 다시). 굳이 구분하려면 네이티브가 "영구 없음"(Firebase 값 없음·환경 읽기 실패)과 "지금 못 받음"을 다른 값으로 돌려준다. 시험: `push_registrar_keeps_server_token_on_transient_null`(허락 + null → 호출 없음, 저장 값 그대로), 기존 `…deletes_when_token_gone` 은 "권한 끔 → DELETE" 로, e2e 마지막 단계는 `push.granted = false` 로 바꾼다. PROTOCOL 3.5 앱 쪽 첫 줄 문구도 맞춘다. |
| 2 | A27-Q072, A21-Q065 | 낮음 | `app/lib/src/net/push_registrar.dart:180-186` (`askIfNeeded`) | 묻기 판단(`shouldAsk` — `rooms()` 읽기)이 도는 중에 들어온 두 번째 신호(새 방 생김)는 돌고 있는 Future 를 돌려받고 끝난다. 앞 판단이 방이 생기기 직전 값(빈 목록)을 읽었다면 이번에는 묻지 않고 다음 방 바뀜·앞으로 옴까지 미뤄진다(확인 시험으로 재현: `requestCalls=0`). 첫 친구 연결 "직후" 한 번이라는 약속이 드물게 늦어진다. | `sync()` 처럼 `_askAgain` 표시를 두어, 도는 중에 다시 불리면 끝난 뒤 한 번 더 판단한다(이미 물었으면 바로 끝). 시험: 판단 중 방이 생기면 끝난 뒤 묻는지. |
| 3 | A27-Q053, A27-Q094 | 낮음 (제안) | `app/lib/src/app_state.dart:375`·`404` (`_ensurePush` → `_pushOnForeground` → `reg.sync()`) | Android 12 이하(권한 창이 없고 기본 허락)와 이미 허락해 둔 iOS(다시 깐 경우 등)는 **첫 실행 `Ready` 때 바로** 토큰을 받아 Firebase Installations·APNs 에 기기를 등록하고 서버에 PUT 한다 — 친구를 한 명도 연결하지 않은 사용자도. 명세 글자("이미 허락된 경우에만")에는 맞지만, 매니페스트 주석·PROTOCOL 이 말하는 "Dart 가 처음 토큰을 달라고 할 때(권한 허락 뒤)까지 Google 에 등록하지 않는다"는 뜻과 Android 판마다 다르게 동작한다(메타데이터 노출을 줄이는 MIE 원칙). | `sync()` 의 토큰 받기를 "`push_asked` 가 참(= 첫 친구 연결 뒤 묻기를 거침)"일 때로 묶는다(이미 방이 있는 사용자는 켤 때 묻기를 거치므로 그대로 동작). 바꾸지 않으려면 PROTOCOL 3.5 앱 쪽에 "Android 12 이하는 첫 실행부터 등록"을 한 줄 적는다. |
| 4 | A30-Q120 | 낮음 | `.github/workflows/ci.yaml:285-288` ("가짜 Firebase 속성으로 빌드"의 `files=` 반복) | 합쳐진 매니페스트를 하나도 못 찾으면(AGP 가 중간 폴더 이름을 바꾸는 등) `for` 가 아무것도 안 하고 cct 검사가 **조용히 통과**한다. 바로 앞 S5 단계는 `[ -z "$files" ] && exit 1` 로 막는데 새 단계 둘에는 없다(첫 새 단계는 앞 단계 덕에 사실상 안전). | 두 새 단계에도 `if [ -z "$files" ]; then echo "합쳐진 매니페스트를 찾지 못함"; exit 1; fi` 를 넣는다. |
| 5 | A27-Q058, A27-Q050 | 낮음 | `app/android/app/src/main/kotlin/app/mie/contact/PushService.kt:50` | 남은 시간을 `Google 이 적은 보낸 시각 + ttl − 기기 시계` 로 셈한다. 기기 시계가 X 만큼 **늦으면** 알림이 봉투 만료 뒤에도 X 만큼(최대 7일 자름까지) 남는다(글은 고정 문구뿐이라 내용 노출은 없음). 시계가 빠르면 일찍 사라지거나 안 뜸(안전한 쪽). | `leftMs = min(ttl × 1000, sentTime + ttl × 1000 − now)` 로 받은 때부터 ttl 을 넘지 않게 한다(배달 지연만큼만 늦을 수 있음). 주석에 까닭. |
| 6 | A27-Q075, A19-Q066 | 낮음 | `app/lib/src/net/push_registrar.dart:150-160` (재등록 알아채기), `app/lib/src/app_state.dart:674` | 재등록 알아채기는 `sync()` 때만 본다. 같은 프로세스에서 앱이 **앞에 있는 동안** 가져오기 등이 재등록(서버가 기기를 잊음 — 서버 DB 되돌림 등)하면, 사용자가 곧 앱을 뒤로 보낼 때 서버에는 토큰이 없어 다음에 앱을 열 때까지 알림이 오지 않는다. 90일 미사용 삭제는 켤 때 PUT 이 스스로 재등록하므로 해당 없음 — 드묾. | 앱이 뒤로 갈 때(`paused`/`hidden`)도 `sync()` 를 한 번 부르거나(재등록 수가 늘었을 때만 네트워크), `HttpApiClient` 가 재등록 성공을 알리는 콜백을 받아 등록기를 깨운다. |
| 7 | A27-Q072 | 낮음 | `app/lib/src/net/push_registrar.dart:120` (`_loop().whenComplete(() => _running = null)`) | `_loop` 의 마지막 `while (_again)` 확인 뒤 `whenComplete` 가 `_running` 을 비우기 전의 마이크로태스크 틈에 `sync()` 가 불리면 `_again = true` 만 남고 다시 돌지 않는다(그 요청이 사라짐). 지금 부르는 곳(앞으로 옴·묻기 뒤)에서 실제로 걸리기는 매우 어렵다 — 이론상. | `_loop` 안에서 끝나기 직전에 `_running = null` 을 같은 동기 구간에서 비우거나, `sync()` 가 완료 중인 Future 를 받으면 끝난 뒤 새로 한 번 부르도록(`running.then((_) => sync())`) 한다. |

심각도별: 높음 0, **중간 1**(1번), 낮음 6(2~7번).

## 처리 결과 (②' 고침, 커밋 65ef116)

모두 고침(보류 0).

| 번호 | 결과 | 무엇을 | 시험 |
|---|---|---|---|
| 1 | 고침 65ef116 | `_once`: 권한이 꺼져 있을 때만(전에 넣은 것이 있으면) DELETE. 허락된 채 토큰이 null 이면 아무것도 하지 않음(서버 토큰·저장 값 유지, 다음 앞으로 옴에 다시). PROTOCOL 3.5 앱 쪽·S10.md 문구 바꿈. | `push_registrar_keeps_server_token_on_transient_null`(새), `push_registrar_deletes_when_permission_off`(옛 `…deletes_when_token_gone` 대신), `push_registrar_failure_keeps_last`(DELETE 실패는 권한 끔으로), e2e `push_registrar_real_server`(잠깐 null → 요청 없음·값 유지, 권한 끔 → DELETE 204) |
| 2 | 고침 65ef116 | `askIfNeeded`: 도는 중에 다시 불리면 `_askAgain` + 가장 새 판단 함수를 기억, 끝난 뒤(아직 안 물었으면) 한 번 더 판단. | `ask_rechecks_when_room_appears_during_check`(새) |
| 3 | 고침 65ef116 (제안) | 토큰 받기를 `push_asked`(첫 친구 연결 뒤 묻기를 거침) 뒤로 묶음. 이미 허락된 기기는 첫 방이 생길 때 창 없이 "물음"으로 치고 바로 등록. 이미 방이 있는 사용자는 켤 때 묻기를 거치므로 그대로. 권한 끔 → DELETE 는 묻기와 무관하게 그대로. PROTOCOL 3.5·S10.md·매니페스트·`PushChannel.kt` 주석. | `push_registrar_waits_for_first_friend`(새), `no_token_before_first_friend_even_if_granted`(새, 앱 상태 기계), 기존 시험은 `push_asked` 를 미리 둔 상태로 |
| 4 | 고침 65ef116 | `ci.yaml` 새 두 단계에도 `[ -z "$files" ]` → 실패. | `ci_manifest_checks_fail_when_no_manifest`(새, 세 곳 모두 확인) |
| 5 | 고침 65ef116 | `PushService.kt`: `leftMs = minOf(ttlMs, sentTime + ttlMs − now)`(Long, Long), 주석·PROTOCOL 3.5. 네이티브는 컴파일 못 함 — 눈으로 형 확인(`ttl` Int × `1000L` → Long). | `android_push_service_rules` 글자 확인 고침 |
| 6 | 고침 65ef116 | `syncIfReregistered()`: 마지막 PUT 뒤 등록 수가 늘었을 때만 `sync()`(아니면 네이티브·네트워크 호출 없음). `AppController` 가 앱이 뒤로 갈 때(`paused`/`hidden`) 부름. 가짜 API 에 `lastPushDevice`. | `push_registrar_resyncs_on_background_after_reregister`(새), `reregister_in_foreground_resyncs_on_background`(새) |
| 7 | 고침 65ef116 | `_running` 을 `_loop` 의 `finally`(마지막 확인과 같은 동기 구간)에서 비움. `_asking` 도 같은 방식. 참고: Dart 는 async 함수 완료 시 `whenComplete` 듣개를 같은 흐름에서 부르므로 옛 코드에서도 시험으로 재현되지 않았다(이론상 틈) — 구조로 막고 시험은 회귀 방지용. | `push_registrar_sync_during_finish_is_not_lost`(새, 마이크로태스크 0~20단계 늦춘 호출 모두) |

고친 뒤 로컬 검사(CI 결제 문제로 로컬에서): app gen-l10n 변경 없음·`dart format` 통과·`flutter analyze` 이상 없음·`flutter test` 458개 통과(19개 건너뜀), server `gofmt`·`go vet`·`go test -race` 통과, e2e(빈 포트 60115, `-web-dir web`) 19개 통과·서버 로그에 토큰 없음, web 7개 통과. Android/iOS 빌드는 여전히 미확인(USER_TODO 8절 "PR #12 Android/iOS 빌드 미확인").

## 참고(문제 아님)

- `getToken` "권장 안 함" 설명(PROTOCOL·USER_TODO): FlutterFire 17.x 변경 기록에 "FID registration APIs" 가 있어 방향은 맞아 보이나, 판 번호(25.1)는 Maven 접속이 막혀 확인하지 못했다. `@Suppress` 는 경고가 없어도 무해.
- firebase-messaging 이 끌어오는 datatransport(cct) 통로는 S5 의 meta-data 제거로 빠진다. 우리 서버는 데이터 메시지에 분석 표시(`google.c.a.e`)를 넣지 않으므로 FCM 이 전송 통계를 보낼 일도 없다. 실기기 확인은 USER_TODO 6절에 이미 있음.
- `didChangeAppLifecycleState(resumed)` 는 `inactive → resumed`(알림 센터 내리기·권한 창 닫힘)에도 불려 iOS 는 그때마다 `registerForRemoteNotifications()` 를 부른다 — Apple 권장 동작이고 네트워크 PUT 은 "할 때"만이라 부담 없음.
- "처음부터 다시"는 `BootFailed` 에서만 가능해 등록기가 아직 없다 → 옛 세션 등록기가 남는 문제 없음.
