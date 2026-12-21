# S7 넓은 검정 보고 (PR #14, 브랜치 `s7-photos`)

- 대상: `git diff origin/main...origin/s7-photos` (커밋 91f525d, 48개 파일), 명세 `docs/stages/S7.md`, 기준 `docs/verification/PERSPECTIVES.md`, 디자인 `contact-v2-2-대화-사진.png`(화면 5·6·7).
- 검정자는 개발자 설명을 믿지 않고 직접 확인했다. 검정용 코드는 모두 /tmp 복사본(`/tmp/s7-wide/repo`, 시험 `app/test/attack/*.dart`)에서 만들고 돌렸으며 커밋하지 않았다. 플러그인 동작은 pub 캐시에 있는 실제 소스(`image_picker_android 0.8.13+25`, `image_picker_ios 0.8.13+16`, `path_provider_foundation 2.6.1`, `image 4.13.1`)를 읽어 확인했다.
- **CI 결제 문제**: 이 커밋의 GitHub Actions 는 `changes` 작업부터 "recent account payments have failed…"로 시작하지 못했다(코드 문제 아님, 다시 돌리지 않음). 대신 CI 와 같은 검사를 로컬 복사본에서 모두 돌렸다:
  - app: `flutter gen-l10n` 뒤 변경 없음, `dart format --set-exit-if-changed` 0 변경(167 파일), `flutter analyze` 문제 없음, `flutter test` **564 통과**·20 건너뜀(e2e).
  - server: `gofmt -l` 없음, `go vet` 통과, `go test -race ./...` 전부 통과, linux 빌드 됨(이 PR 은 서버를 바꾸지 않음).
  - e2e: 서버를 CI 와 같은 명령(`-config app/test/e2e/server-config.json -web-dir web`, 빈 포트 18797)으로 띄우고 `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` **20개 통과**(`photo_roundtrip_real_server` 포함). 끝난 뒤 서버 blob 폴더에 파일 0개.
  - web: `node --test web/test/*.test.mjs` 7개 통과.
  - **네이티브 변경 있음**(새 플러그인 `image_picker` → Android·iOS 네이티브 코드, `ios/Runner/Info.plist`·`{en,ko}.lproj/InfoPlist.strings`) → Android/iOS 빌드는 이 환경에서 확인 못 함. `docs/USER_TODO.md` 의 "CI 복구 후 확인"에 "PR #14 Android/iOS 빌드 미확인"이 이미 적혀 있음을 확인했다.
- 명세의 시험 이름 23개(e2e 포함)가 모두 있는지 이름으로 대조했다 — 빠진 것 없음.

## 직접 공격 시험

| # | 공격 | 결과 |
|---|---|---|
| T1 | JPEG 에 Exif(GPS·기기 이름·썸네일)·XMP(APP1)·ICC(APP2)·APP13(IPTC)·COM 을 넣고 준비 | 결과 조각 `FFE0(JFIF)·FFDB·FFC0·FFC4·FFDA` 뿐, "GPS"·"Exif"·"xmpmeta"·"IPTC"·기기 이름 글자 없음 — **좋음** |
| T2 | 투명 PNG + tEXt·eXIf | 메타 글자 없음, 투명 → 흰색(255,255,255) — 좋음 |
| T3 | TIFF(GPS·기기 이름)·GIF | 메타 없음 — 좋음 |
| T4 | ICO 안에 45MP PNG(크기 검사 우회 시도) | `format` 으로 거부 — 우회 안 됨 |
| T5 | 39MP 16비트 RGBA PNG(309KB) 준비 | 통과(2000×1571), **최대 RSS 855MiB(시작 203MiB)**, 2.7초(문제 6) |
| PF1 | 2000×1500 잡음 JPEG(7.3MB) 준비 | 1.1초(데스크톱 JIT, 휴대폰은 몇 배), 4.2MB JPEG(문제 11) |
| P1 | Android 실제 배치 흉내: 원본 `cache/<uuid>/IMG.jpg` + 줄인 `cache/scaled_IMG.jpg`(image_picker_android 가 하는 그대로) → `pick()` + `cleanTemp()` | **원본 복사본과 uuid 폴더가 남음**(문제 1) |
| D1 | 사진 받기 GET 이 한 번 302(종속 포털·프록시) | **사진 영구 `unavailable` + 서버 blob 지움**(문제 4) |
| D1b | GET 이 413 `too_large`(알 수 없는 코드) | `received` 유지, 다음에 다시 — 좋음 |
| D2 | 받은 blob 을 쓰는 동안 만료 시각이 지남 | 쓴 파일을 "다시 보기"로 지움, sweep 뒤 파일·행 없음 — **좋음** |
| D4 | 고친 보내는 앱이 prepare 를 건너뛰고 12000×12000 PNG(168KB)를 사진으로 보냄 | **받는 쪽이 검사 없이 받아 `ready`**, 열면 PNG 바이트(RGBA 로 풀면 약 576MB)(문제 3) |
| E2E | 실제 서버 왕복 | 받은 뒤 서버 blob 삭제(받는 쪽 GET 404), blob 폴더 비어 있음 — 좋음 |

## 확인한 부분과 관점 수

이번 PR 이 건드린 부분과 영향받는 부분 11개 × 120 = **1,320개 관점**을 확인했다.

| 부분 | 왜 | 해당 있음 | 해당 없음 |
|---|---|---|---|
| A06 서버 사진 blob | 서버는 안 바뀜, 앱 요청·만료·지우기와 서버 규칙(404·204·ttl·한도)이 맞는지 | 25 | 95 |
| A16 앱 봉투 직렬화·검증 | photo payload 만들기·받기, 메타 JSON | 20 | 100 |
| A17 앱 기기 DB·필드 암호화 | `body` 메타·`photo_key`(‡)·`photo_path`, file_trash, 시작 고아 파일 정리 | 30 | 90 |
| A18 앱 사라지기 엔진·Clock | 사진 파일 만료 삭제, 내려받는 중 만료, 보기 화면 만료 타이머 | 35 | 85 |
| A19 앱 서버 클라이언트·재시도 | `uploadBlob`·`getBlob`·`deleteBlob`, 응답 한도·시간 한도, 가져오기 안의 내려받기 | 45 | 75 |
| A23 앱 대화방 | + 버튼, 사진 말풍선, 다시 보내기·지우기 메뉴, 안내 한 줄 | 50 | 70 |
| A24 앱 사진 보내기·보기 | 이번 PR 의 중심 | 95 | 25 |
| A26 앱 캡처 막기 | 보기 화면이 S9a 앱 전체 막기 아래인지, 저장·공유 길 없음 | 10 | 110 |
| A27 앱 알림 | 사진 메시지가 알림에 내용을 싣지 않는지(S10b 그대로) | 8 | 112 |
| A29 앱 언어·디자인 값 | arb 5개 키(en·ko), 화면 6·7 디자인 | 40 | 80 |
| A30 CI·빌드·의존성·문서 | `image`·`image_picker` 고정, PROTOCOL·USER_TODO·device_checklist, 시험 이름 | 30 | 90 |
| **합계** | | **388** | **932** |

해당 없음의 대부분은 서버 인증·초대·WebSocket·푸시 발송, 플랫폼 딥 링크 등 이번 변경과 닿지 않는 질문이다. 다른 부분(A01~A05, A07~A15, A20~A22, A25, A28)은 이번 변경이 영향을 주지 않아 보지 않았다.

## 문제 목록

심각도: 높음 1 · 중간 4 · 낮음 9

| 번호 | 관점 ID | 심각도 | 파일:줄 | 무엇이 문제인지 | 고칠 방법 |
|---|---|---|---|---|---|
| 1 | A24-Q034, A24-Q050, A24-Q037, A24-Q053 | **높음** | app/lib/src/features/photo/photo_picker.dart:37-97(`pick`·`_remove`·`_isPickerName`·`cleanTemp`) | **Android 에서 사진을 고를 때마다 고른 원본(전체 해상도, GPS 등 EXIF 그대로)이 앱 캐시에 평문으로 영원히 남는다.** image_picker_android 0.8.13+25 는 갤러리 사진을 `cacheDir/<UUID>/<원래 이름>` 에 복사하고(FileUtils.getPathFromUri), `imageQuality: 80`(100 미만)이라 늘 줄인 사본 `cacheDir/scaled_<이름>` 을 새로 만들어 **그 경로만** 돌려준다(ImageResizer). 갤러리 경로(`handleMediaResult`)는 원본 복사본을 지우지 않는다(카메라 경로만 지움). 앱의 `_remove` 는 돌려받은 `scaled_` 파일만 지우고(부모가 캐시 폴더 자체라 폴더 삭제 조건에 안 맞음), `cleanTemp` 는 이름에 `image_picker` 가 있거나 `scaled_` 로 시작하는 맨 위 항목만 지우므로 UUID 폴더는 앱을 다시 켜도 지워지지 않는다. 직접 확인(P1). "정한 시간이 지나면 파일 어디에도 흔적이 없어야" 약속과 S7 명세(임시 파일 바로 지움)를 어긴다. | `pick()` 의 finally 와 `cleanTemp` 에서 앱 캐시 맨 위의 UUID 모양 폴더(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`, image_picker 의 FileUtils 가 만드는 것)도 통째로 지운다. 더 확실하게는 고르기 전 캐시 목록을 적어 두고 고른 뒤 새로 생긴 항목(파일·폴더)을 모두 지운다. 시험: 가짜 `ImagePickerPlatform`·`PathProviderPlatform` 으로 위 배치를 만들고 `pick()`·`cleanTemp()` 뒤 캐시가 비는지(P1 과 같은 시험). device_checklist 의 Android 항목은 그대로 둠. |
| 2 | A24-Q034, A24-Q050, A30-Q118 | 중간 | app/lib/src/features/photo/photo_picker.dart:85-97(`cleanTemp`), 64-78(`_remove`) | **iOS 에서는 시작 때 정리가 엉뚱한 폴더를 본다.** `getTemporaryDirectory()` 는 iOS 에서 `Library/Caches` 다(path_provider_foundation 2.6.1 `getTemporaryPath` = NSCachesDirectory). 그런데 image_picker_ios 는 `NSTemporaryDirectory()`(앱의 `tmp/`)에 `image_picker_<GUID>.jpg` 를 쓴다. 그래서 바이트를 읽은 직후 지우기가 실패하거나 그 사이 앱이 꺼진 경우의 최선 노력 정리(명세·PROTOCOL·device_checklist "iOS `tmp/`")가 iOS 에서는 한 번도 일어나지 않는다. 정상 경로(돌려받은 파일 지우기)는 동작한다. | iOS 에서는 `Directory.systemTemp`(= NSTemporaryDirectory)도 훑어 `image_picker_` 로 시작하는 항목을 지운다(또는 두 폴더 모두). 시험: 가짜 경로로 두 폴더를 주고 둘 다 정리되는지. |
| 3 | A24-Q079, A24-Q015, A24-Q019, A23-Q078 | 중간 | app/lib/src/features/photo/photo_service.dart:330-342(`_downloadOne` 검증), photo_view_screen.dart:81(`MemoryImage(b)`), photo_bubble.dart:114-118 | **받는 쪽이 푼 사진이 정말 작은 JPEG 인지 보지 않는다.** 크기·해시·복호화만 확인하고 내용 형식·가로세로는 보지 않으며, 보기 화면은 줄이지 않은 `MemoryImage` 로 전체 해상도를 디코드한다. 연결된 상대가 고친 앱으로 prepare 를 건너뛰면 168KB PNG 가 12000×12000(풀면 약 576MB, 더 크게도 가능)으로 받아져 `ready` 가 된다(D4). 말풍선의 `ResizeImage` 도 PNG 는 엔진이 전체를 푼 뒤 줄이므로, 그 방을 열 때마다 앱이 메모리 부족으로 꺼질 수 있다(만료까지 최대 7일, 받은 메시지는 받는 사람이 지울 수 없음). 메타의 w·h(4000 한도)와 실제 그림 크기도 맞춰 보지 않는다. | `_downloadOne` 에서 복호화한 평문이 JPEG(`FF D8`)이고 SOF 의 가로·세로가 `sendPhotoMaxSide`(2000, 또는 `maxPhotoSide` 4000) 이하이며 메타 w·h 와 같은지 본다(머리만 읽기, 순수 함수). 아니면 `unavailable` + 서버 blob 지움. 보기 화면도 `ResizeImage`(화면 너비 × dpr × 최대 확대 4 정도까지)로 디코드 크기를 묶는다. 시험: D4 처럼 PNG·큰 JPEG·w/h 불일치 → `unavailable`. |
| 4 | A19-Q076, A19-Q066, A24-Q085, A06-Q050 | 중간 | app/lib/src/features/photo/photo_service.dart:322-327, app/lib/src/net/api_client.dart:559-578(`getBlob`)·793-815(`_errorOf`) | **한 번의 일시 응답으로 사진을 영영 잃는다.** `_downloadOne` 은 `ApiErrorKind.badResponse` 를 "응답이 기대 크기보다 큼"으로 보고 `unavailable` + 서버 blob 삭제를 한다. 그런데 `_errorOf` 는 3xx(공용 와이파이 종속 포털·리디렉트), 오류 코드 없는 4xx(앞단 프록시의 HTML 오류)도 모두 `badResponse` 로 만든다. 직접 확인(D1): GET 이 한 번 302 → 메시지 `unavailable`, 서버 blob 0개. 다시 받을 길이 없다. | 크기 넘침은 따로 구분한다(예: `_send` 가 2xx 본문 넘침이면 새 종류 `tooLarge` 또는 `ApiException(badResponse, status: 200)`, `_downloadOne` 은 `e.status == 200` 일 때만 영구 실패). 그 밖 `badResponse`·`other` 는 다음 가져오기 때 다시(연결 실패와 같게). 시험: 302·HTML 403 한 번 → `received` 유지, 다음 가져오기에 받음. |
| 5 | A19-Q072, A19-Q080, A23-Q060, A24-Q078 | 중간 | app/lib/src/features/pairing/pairing_service.dart:617-631(`fetchOnce`) | **사진 내려받기가 글 받기를 막는다.** `fetchOnce` 가 `downloadPending` 을 끝까지 기다리고, 가져오기는 `ForegroundPoller` 로 한 번에 하나라서, 내려받는 동안 온 실시간 `new` 신호·폴링은 내려받기가 다 끝난 뒤에야 돈다. 사진 하나에 시간 한도 2분, 여러 장이면 차례로라서 느린 망에서는 새 글이 몇 분씩 늦게 보인다(그동안 상대 쪽은 보냄으로 보임). 코드 읽기로 확인. | 내려받기를 가져오기와 떼어 놓는다: `fetchOnce` 는 `unawaited` 로 내려받기를 부탁만 하고(자기 single-flight·자기 인증 — 열쇠를 내려받기 쪽에서 따로 불러 쓰고 지움), 또는 한 차례에 사진 하나·시간 예산을 둔다. 시험: 가짜 `getBlob` 을 막아 둔 채 두 번째 가져오기가 글을 받는지. |
| 6 | A24-Q079, A24-Q063 | 낮음 | app/lib/src/features/photo/photo_prepare.dart:25·86 | 40MP 한도는 채널·비트 깊이를 보지 않는다. 39MP 16비트 RGBA PNG 하나로 최대 RSS 가 약 650MiB 늘었다(T5) — 같은 프로세스의 isolate 라 저사양 휴대폰에서는 앱 전체가 꺼질 수 있다. picker 가 줄이지 못한 그림만 여기까지 오므로 드묾. `image` 4.13 의 안쪽 디코더 기본 한도(`Decoder.defaultMaxPixels` 2^28)는 그대로다. | 한도를 24MP 정도로 낮추거나 `info` 의 채널·비트로 바이트 예산(예: 200MB)을 계산. isolate 안에서 `img.Decoder.defaultMaxPixels = maxPhotoPixels` 도 걸어 안쪽 디코더까지 묶는다. |
| 7 | A24-Q076, A23-Q076 | 낮음 | app/lib/src/features/room/room_screen.dart:358-405(`_pickPhoto`) | `PhotoPrepareException` 만 잡는다. isolate 가 메모리 부족으로 죽으면 `RemoteError`, `bakeOrientation`·`copyResize`·`encodeJpg`(감싸지 않음)가 이상한 그림에서 던지는 오류는 처리되지 않은 비동기 오류가 되고 사용자에게는 아무 줄도 안 보인다. | `_pickPhoto` 에서 모든 오류를 `photoUnsupported` 한 줄로, `preparePhotoSync` 본체도 try 로 감싸 `PhotoPrepareException('format')` 으로. 시험 하나. |
| 8 | A24-Q050, A06-Q045, A25-Q065 | 낮음 | app/lib/src/features/room/chat_service.dart:491-520(`_reencrypt` 사진), photo_service.dart:107-121(`UploadedBlob.expiresAt` 버림) | 실패한 사진 다시 보내기는 **지금 방 시간**으로 payload 를 만들지만 서버 blob 은 올린 때의 ttl 이다. S8 로 방 시간이 줄면, 상대가 받기 전에 메시지가 먼저 사라졌을 때 암호문 blob 이 줄어든 약속 시간보다 오래 서버에 남는다. 늘면 상대가 늦게 받을 때 404 → 회색 상자. 서버가 준 `expires_at` 은 쓰이지 않는다. | 메타에 blob 의 서버 만료(또는 올린 ttl)를 담고, 다시 보내기의 ttl 은 `min(지금 방 시간, 올린 ttl)`, blob 이 이미 만료면 다시 보내지 않음(unavailable). PROTOCOL 11장 한 줄. S8 과 함께 정해도 됨. |
| 9 | A24-Q050, A06-Q050 | 낮음 | app/lib/src/net/envelope_receiver.dart(`delete` 처리), photo_service.dart:77-78 | 받기 전에 보낸 사람의 `delete` 가 오면 받는 쪽은 blob ID 를 알고 있는데도 서버 blob 을 지우지 않아 서버 만료까지 남는다(명세·PROTOCOL 의 "받아들인 한계"). 받는 쪽이 지울 수 있으므로 한계를 더 줄일 수 있다. | `delete` 로 지우는 행이 파일 없는 받은 사진이면 그 blob ID 를 `_undeleted` 에 넣어 다음 차례에 `DELETE`. 아니면 보류(이미 문서화). |
| 10 | A19-Q073, A24-Q085 | 낮음 | app/lib/src/features/photo/photo_service.dart:276-284 | 지난번에 못 지운 서버 blob 을 지우다 **하나라도** 실패하면(429·일시 오류) 그 차례의 새 사진 내려받기를 통째로 건너뛴다. 지우기 실패가 받기를 막을 이유가 없다. | 지우기 실패는 `_undeleted` 에 남기고 내려받기는 계속(연결 실패 종류일 때만 멈춤). |
| 11 | A24-Q092, A24-Q078, A24-Q093 | 낮음 | app/lib/src/features/photo/photo_send_screen.dart:46-67·80-99, room_screen.dart:358-390 | 고른 뒤 준비(휴대폰에서 몇 초, PF1 데스크톱 1.1초) 동안 화면에 아무 표시가 없고, 보내기 화면에서 올리기(최대 2분) 동안은 X·뒤로 가기가 막혀 취소할 길이 없다(버튼만 꺼짐). | 준비·올리기 중 작은 표시(디자인 허락 시) 또는 올리기 취소(요청 중단 + 아무것도 저장하지 않음). USER_TODO 확인 목록에 "올리는 동안 닫을 수 없음"이 있으므로 사용자 판단으로 보류 가능. |
| 12 | A24-Q087, A24-Q094, A29-Q087 | 낮음 | app/lib/src/features/photo/photo_view_screen.dart:157 | 보기 화면 위 이름은 늘 방 이름(상대)이라, **내가 보낸 사진**을 열어도 상대 이름이 보여 상대가 보낸 것처럼 읽힌다. 디자인은 받은 사진(민지)만 있다. USER_TODO (제안) 목록에 없다. | 내 사진이면 이름 대신 빈칸 또는 "You"/"나"(arb)로, USER_TODO 확인 목록에 추가. |
| 13 | A24-Q113, A30-Q113 | 낮음 | app/test/features/photo/photo_screens_test.dart:36(가짜만) | 실제 `ImagePickerPhotoPicker`(임시 파일 지우기·`cleanTemp`)를 시험하는 것이 없다. 문제 1·2 가 시험으로 잡히지 않은 까닭. | 가짜 `ImagePickerPlatform`·`PathProviderPlatform` 으로 Android·iOS 배치를 흉내 내는 시험(P1 처럼). |
| 14 | A24-Q087, A29-Q087 | 낮음 | app/lib/src/features/photo/photo_prepare.dart:113-118 | ICC 를 버리기만 하고 sRGB 로 바꾸지 않아 Display P3(아이폰 기본) 사진은 받는 쪽에서 색이 조금 바래 보인다. 메타 제거 목적상 맞는 선택이지만 사용자 확인 목록에 없다. | USER_TODO 에 "넓은 색 영역 사진은 색이 조금 다를 수 있음" 추가(또는 P3→sRGB 변환, 비용 큼). |

## 처리 결과 (②' 고침, 커밋 5fbd791)

고침 12 · 보류 2(→ ④ 최종 검정에서 S8 머지 뒤 둘 다 고침, 아래 표). 검정의 공격 시험(`picker_attack_test`·`download_attack_test`·`prepare_attack_test`)을 고친 코드에 다시 돌려 P1(남은 것 없음)·D1/D1b(`received` 유지)·D4(`unavailable`)·T5(16비트 39MP 거부, RSS +16MiB) 모두 확인했고, 중요한 것은 정식 시험으로 옮겼다.

| 번호 | 심각도 | 처리 | 내용·시험 |
|---|---|---|---|
| 1 | 높음 | 고침 5fbd791 | `pick()` 이 고르기 전 image_picker 모양 항목을 적어 두고, 끝나면(성공·실패·취소 모두) 돌려받은 파일 + **새로 생긴** UUID 로 시작하는 폴더·파일, `scaled_*`, `image_picker*` 를 모두 지운다. `cleanTemp` 도 같은 모양을 지운다. 시험 `test/features/photo/photo_picker_test.dart`(Android 배치·읽기 실패·다시 켜기·남의 항목은 그대로) |
| 2 | 중간 | 고침 5fbd791 | 정리 폴더 = path_provider 임시 폴더 + iOS 면 `Directory.systemTemp`(= `NSTemporaryDirectory()`, `tmp/`). 시험: iOS 배치·두 폴더 `cleanTemp` |
| 3 | 중간 | 고침 5fbd791 | `jpeg_header.dart`: 평문이 JPEG(`FF D8`, SOF0·1·2)이고 SOF 가로·세로 == 메타 w·h(≤ 4,000)인지 머리만 읽음. 아니면 `unavailable` + 서버 blob 지움, `open()` 도 다시 확인해 null. 보기 화면은 `ResizeImage`(긴 변 = 화면 긴 변 × dpr × 2, 최대 4,000, fit). 시험 `photo_receive_rejects_non_jpeg`·`JPEG 크기가 메타와 다르면…`·`jpeg_header_test.dart`·`보기 화면은 줄여서 푼다` |
| 4 | 중간 | 고침 5fbd791 | 새 `ApiErrorKind.tooLarge` = `application/octet-stream` 성공 응답이 기대 크기 초과일 때만. `getBlob` 은 200 + octet-stream 이 아니면 `badResponse`. `_downloadOne` 은 `notFound`·`tooLarge` 만 영구, 나머지는 다음에 다시. 시험 `photo_receive_redirect_is_transient`·`종속 포털의 200 HTML…`·`서버 바이트 응답이 기대 크기보다 크면…`·`api_blob_test` |
| 5 | 중간 | 고침 5fbd791 | `fetchOnce` 는 `requestDownloads()` 로 부탁만 하고 기다리지 않음. 내려받기는 차례마다 자기 서명 열쇠를 불러 쓰고 지움(`_downloadAuth`), 닫을 때 끝나기를 기다림. 시험 `photo_download_does_not_block_fetch`(blob GET 을 막아 둔 채 다음 가져오기가 글을 받음) |
| 6 | 낮음 | 고침 5fbd791 | 풀었을 때 메모리 예산 160MB(8비트 40MP, 16비트 PNG 20MP) + `img.Decoder.defaultMaxPixels = 40MP`. 시험 `16비트 PNG 는 메모리 예산으로…` |
| 7 | 낮음 | 고침 5fbd791 | `preparePhotoSync` 본체의 예상 못 한 오류 → `PhotoPrepareException('format')`, `_pickPhoto` 는 고르기·준비 단계의 모든 오류(isolate `RemoteError` 포함)를 "보낼 수 없어요" 한 줄로. 시험 `고르기에서 예상 못 한 오류가 나도 같은 한 줄` |
| 8 | 낮음 | 고침(④ 최종 검정, S8 머지 뒤) | 실패한 사진 다시 보내기의 ttl = 처음 보낸 때의 ttl(메시지 행 `ttl` = blob 을 올린 ttl). 글은 지금 방 ttl 그대로. PROTOCOL 11장 보내기 5. 시험 `photo_retry_keeps_blob_ttl_after_room_ttl_change (줄임/늘림)` |
| 9 | 낮음 | 고침(④ 최종 검정, S8 머지 뒤) | 받는 쪽이 `delete`로 아직 내려받지 않은 사진을 지우면 커밋 뒤 blob ID 를 `StoragePhotoService.dropBlobs` 로 넘겨 서버에서 지움(실패는 다음 차례). 시험 `photo_delete_before_download_deletes_blob`·`이미 받은 사진의 지우기 신호는…` |
| 10 | 낮음 | 고침 5fbd791 | 남은 blob 지우기는 연결 실패(`network`)일 때만 그 차례를 멈추고, 429·5xx 등은 남겨 두고 받기를 계속. 시험 `지난번 서버 지우기 실패가 다음 사진 받기를 막지 않음` |
| 11 | 낮음 | 일부(문서) 5fbd791 | 준비 중 표시·올리기 취소는 디자인에 없는 기능이라 넣지 않음. USER_TODO 에 "다듬는 몇 초 동안 표시 없음"을 더함("올리는 동안 닫을 수 없음"은 이미 있음) — 사용자 판단 |
| 12 | 낮음 | 고침 5fbd791 (제안) | 내 사진이면 보기 화면 이름 칸을 비움(새 문구 없이). USER_TODO 확인 목록에 "나/You 로 쓸지" 추가. 시험: `화면 7 한국어 글자…` 에서 이름 칸이 빈 것 확인 |
| 13 | 낮음 | 고침 5fbd791 | 위 1·2 의 `photo_picker_test.dart`(가짜 `ImagePicker` + 폴더 주입, 새 의존성 없음) |
| 14 | 낮음 | 고침(문서) 5fbd791 | USER_TODO 에 "넓은 색 영역 사진은 색이 조금 옅어 보일 수 있음" 추가 |

로컬 검사(CI 결제 문제로 대신): `flutter gen-l10n` 변경 없음, `dart format` 0 변경(170 파일), `flutter analyze` 문제 없음, `flutter test` 585 통과·20 건너뜀(e2e), 서버 `gofmt`·`go vet`·`go test -race` 통과, e2e(실제 서버 `-web-dir web`, 빈 포트) 20 통과·끝난 뒤 blob 파일 0, web `node --test` 7 통과. 네이티브 파일은 바뀌지 않았다(Android/iOS 빌드 미확인 항목은 USER_TODO 에 그대로).

## 공격 시험·읽기로 문제 없음을 확인한 것

- **메타 제거(개발자 걱정 항목)**: 새 `img.Image` 에 픽셀만 얹어 다시 인코드하므로 결과는 JFIF(APP0)·DQT·SOF·DHT·SOS 뿐. GPS·Exif 썸네일·XMP·ICC·IPTC·COM·PNG 글 조각·TIFF 태그 모두 없음(T1~T3). 방향은 굽고(`prepare_bakes_orientation`), 투명은 흰색. HEIC 는 picker 가 JPEG 로 바꾸고(품질 80 < 100 이라 늘 다시 인코드), 못 바꾸면 "이 사진은 보낼 수 없어요".
- **크기·폭탄**: 머리만 읽고 40MP 넘으면 거부, 50MB 넘는 파일 거부, 결과 JPEG 는 봉한 뒤 10MiB 이하(넘으면 품질 60, 그래도 넘으면 거부). ICO 속 PNG 로 크기 검사 우회 안 됨(T4). 메모리 예산은 문제 6.
- **저장·공유 없음**: 보기·보내기 화면에 길게 누르기 메뉴·공유·저장 없음, `Image` 만 그림(`excludeFromSemantics`), 캡처 막기는 S9a 앱 전체 그대로(보기 화면도 같은 창).
- **만료 뒤 흔적**: 보낸·받은 사진 파일은 행과 함께 file_trash 로 지워짐(`photo_file_deleted_at_expiry`), 파일은 봉한 blob 그대로(첫 바이트 0x01, FFD8 아님), 열쇠는 만료 칸 열쇠로 암호화된 `photo_key` 라 칸 열쇠가 사라지면 파일이 남아도 못 엶. 내려받는 중 만료·지우기는 "쓴 뒤 다시 보기"로 지움(D2), 임시 이름으로 쓰고 이름 바꾸기라 반쯤 쓴 파일을 열지 않음, 꺼져서 남은 파일은 시작 때 고아 정리(사진 이름 모양만, 폴더·다른 이름은 건드리지 않음, Bootstrap 한 번만 — 동시 쓰기 없음). 알림은 S10b 그대로 내용 없음.
- **메모리 이미지 캐시**: 말풍선은 사라질 때 `evict` + 바이트 0, 보기 화면은 닫을 때 `evict` + `imageCache.clear()` + `clearLiveImages()` + 바이트 0. `clear()` 가 캐시 전체를 비워 다른 말풍선 썸네일도 다시 디코드하지만(말풍선이 자기 바이트를 들고 있어 다시 풂) 보안상 문제는 없고 비용도 작다. 엔진의 디코드된 그림·isolate 로 복사된 원본 바이트는 0으로 덮을 수 없음 — 명세의 "최선 노력" 범위.
- **보기 화면 만료**: 만료 시각 타이머(`DeadlineTimer`, 방과 같은 시계) + 방 상태에서 빠지면 바로 닫힘(`photo_view_closes_at_expiry`), 열 때 이미 없으면 다음 그림에서 닫힘, 늦게 온 바이트는 0으로 덮고 버림.
- **보내기 순서**: 올리기 성공 전에는 아무것도 저장하지 않음(`photo_send_upload_failure_keeps_nothing`), 파일 쓰기·트랜잭션 실패 시 파일 지움, 열쇠·토큰은 finally 에서 0, 404 `unknown_recipient` 는 "더 보낼 수 없어요". 올리기 성공 뒤 응답을 못 받아 다시 누르면 서버에 고아 blob 이 하나 더 남지만 받는 사람만 읽을 수 있는 암호문이고 서버 만료로 사라짐(명세가 받아들인 동작).
- **다시 보내기**: 같은 blob·열쇠·메타로 새로 암호화, 다시 올리지 않음(`photo_retry_reencrypts_same_blob`), 내 쪽 만료는 늘지 않음. ttl 이 바뀌는 경우는 문제 8.
- **api_client**: 올리기 `application/octet-stream`·배달 토큰·`ttl` 검사는 서버가 함(1h·24h·7d 외 400), 받기 응답 한도 = payload `size`(2xx 만, 오류 JSON 은 기본 2MiB), Content-Length 가 한도를 넘으면 본문을 읽지 않음, 시간 한도 2분은 머리·본문 모두에 걸림(타이머로 요청 중단). 리디렉트 따라가지 않음. 로그 없음, `UploadedBlob`·`PhotoMeta`·`PreparedPhoto` 의 `toString` 에 ID·내용 없음. 분류 문제는 문제 4.
- **암호**: 사진마다 새 32바이트 열쇠(`randomBytes`), XChaCha20 24바이트 난수 nonce, aad `CONTACT-v1 blob`, sha256 일정 시간 비교, 직접 구현 없음(`cryptography` 의 기존 함수).
- **경쟁**: 내려받기는 한 번에 하나(도는 중 요청은 한 번 더), 함께 기다리는 가져오기가 인증 열쇠를 먼저 지우지 않음(첫 호출이 끝까지 기다림). 이미 파일이 있으면 건너뜀.
- **문구**: 화면 글자 5개 키 모두 en·ko arb, ttl select 3가지, iOS 권한 문구 en·ko(InfoPlist.strings). 말풍선 크기·회색 상자·확대·문구는 (제안)으로 USER_TODO 에 있음. + 버튼 48pt, 화면 읽기 "Photo"/"사진".

## S8(PR #13)과 겹침

두 PR 이 함께 고치는 파일 13개(`room_screen.dart`·`chat_service.dart`·`room_controller.dart`·`envelope_receiver.dart`·`pairing_service.dart`·arb 2개와 생성 파일 3개·`chat_fakes.dart`·PROTOCOL·USER_TODO). arb·생성 파일·PROTOCOL·USER_TODO 는 같은 자리 덧붙이기라 머지 충돌이 거의 확실하다 — 뒤에 머지하는 쪽이 `flutter gen-l10n` 을 다시 돌려 생성 파일을 새로 만들 것. 기능상으로는 S8 의 시간 바꾸기가 문제 8(다시 보내기 ttl)과 보내기 화면 안내 한 줄(화면을 연 때의 방 시간)에 닿는다.

## 검정에 쓴 것 (커밋 안 함)
- `/tmp/s7-wide/repo/app/test/attack/prepare_attack_test.dart`(T1~T5), `download_attack_test.dart`(D1·D1b·D2·D4), `picker_attack_test.dart`(P1), `perf_attack_test.dart`(PF1). 로컬 CI 기록 `/tmp/s7-wide/app-check.log`, e2e 서버 로그 `/tmp/s7-wide/e2e/server.log`.
