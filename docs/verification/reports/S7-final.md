# S7 최종 검정 (④ 머지 판정) — PR #14 `s7-photos`

판정: **통과** (CI 는 결제 문제로 작업이 시작되지 않음 — 코드 문제가 아니며, CI 가 하는 검사를 로컬에서 모두 돌려 통과. 역할 안내 "CI가 결제 문제로 멈춘 동안의 규칙"에 따라 결제 실패만으로 불통과시키지 않는다.)

## 1. main(S8) 합치기

S8(PR #13, 방 시간 바꾸기, 1ab41fc)과 S11 계획 확인 문서(d577d72)를 `s7-photos` 에 합쳤다(합치기 커밋 b9a5554·d26a00c).

- 충돌: `app_en.arb`·`app_ko.arb`(두 쪽 키를 모두 둠 → `flutter gen-l10n` 으로 생성 파일 3개 다시 만듦, 다시 돌려도 변경 없음), `envelope_receiver.dart`(사진 행 저장 + 시간 신호 상태 기계를 한 트랜잭션에서 둘 다), `chat_service.dart`(import 둘 다), `room_screen.dart`(입력 줄 위 한 줄 종류 `photoUnsupported`·`timerFailed` 둘 다, `ttlKey` 는 S8 의 것), `USER_TODO.md`(S7 목록 + S8 목록, 겹치는 옛 줄 둘은 뺌).
- `FakeChatService`(`chat_fakes.dart`)는 자동으로 합쳐졌고 두 쪽 메서드를 모두 구현함(`flutter analyze` 문제 없음).
- 사진 "모두에게서 지우기"는 글과 같은 `deleteForEveryone` 을 쓰므로 S8 규칙(`deleteTtlFor(m.ttl)` = 대상 메시지의 ttl)을 그대로 따른다. 사진 행의 `ttl` = blob 을 올린 ttl 이라 지우기 신호가 사진 봉투보다 먼저 서버에서 사라지지 않는다.

## 2. 보류였던 넓은 검정 8·9번 — S8 머지 뒤 고침(b9a5554)

| 번호 | 처리 | 내용·시험 |
|---|---|---|
| 8 | 고침 | 보내지 못한 사진을 다시 보낼 때 ttl = **처음 보낸 때의 ttl**(메시지 행 `ttl` = 서버 blob 을 올린 ttl). 방 시간이 바뀐 뒤 지금 방 ttl 로 보내면 늘렸을 때는 받는 쪽 메시지가 blob 보다 오래 남아 회색 상자가 되고, 줄였을 때는 메시지가 다 사라진 뒤 서버에 blob 만 남았다. 글의 다시 보내기는 S8 대로 지금 방 ttl. PROTOCOL 11장 보내기 5. 시험 `photo_retry_keeps_blob_ttl_after_room_ttl_change (줄임/늘림)` — 고치기 전 코드에서 둘 다 실패함을 확인. |
| 9 | 고침 | 받는 쪽이 `delete` 로 **아직 내려받지 않은**(상태 received·파일 없음) 받은 사진을 지우면, 트랜잭션 밖에서 미리 읽어 둔 blob ID 중 실제로 지운 행의 것만 커밋 뒤 `StoragePhotoService.dropBlobs` 로 넘겨 같은 내려받기 차례에 `DELETE /v1/blobs/{id}`(실패는 다음 차례). 이미 받은 사진은 다시 지우기를 보내지 않음. 시험 `photo_delete_before_download_deletes_blob`(고치기 전 실패 확인)·`이미 받은 사진의 지우기 신호는 서버에 다시 지우기를 보내지 않음`. 남는 한계(앱이 `delete` 를 받기 전·지우기 전에 꺼짐 → 서버 만료까지)는 PROTOCOL·USER_TODO 에 적음. |

## 3. 앞 고침(5fbd791) 확인 — 코드로 다시 봄

| 번호 | 확인 |
|---|---|
| 1 높음 (Android `cache/<UUID>/` 원본 복사본) | `photo_picker.dart`: 고르기 전 목록 → 끝나면(성공·실패·취소) 돌려받은 파일 + 새로 생긴 UUID·`scaled_`·`image_picker` 항목 재귀 삭제, `main.dart` 시작 때 `cleanTemp`. `photo_picker_test` 통과. |
| 2 중간 (iOS `tmp/`) | iOS 면 `Directory.systemTemp` 도 정리 대상. 시험 통과. |
| 3 중간 (받은 평문 검증·디코드 크기) | `isJpegOfSize` 를 받을 때와 `open()` 에서 둘 다, 보기 화면 `ResizeImage`(최대 4,000). |
| 4 중간 (일시 실패 구분) | `getBlob` 은 200 + octet-stream 만, `tooLarge`·`notFound` 만 영구. `api_blob_test` 통과. |
| 5 중간 (내려받기가 가져오기를 막음) | `requestDownloads()` 는 기다리지 않음, 차례마다 열쇠를 불러 쓰고 지움. |
| 6·7·10·12·13·14 낮음 | 코드·시험 그대로 있음. |

## 4. 새로 본 것(적대적 검토)

- **고친 것(낮음~중간 경계, baa20f9)**: 사진 준비가 `image` 가 아는 모든 형식을 받아, TIFF(실수 그림은 한 점에 16바이트)·PSD(층마다 그림)·EXR 은 "푼 메모리 160MB" 예산(한 점 4바이트, 16비트 PNG 만 8바이트로 셈)을 넘어 앱이 메모리 부족으로 꺼질 수 있었다(내 보관함의 파일을 고를 때만 — 받는 쪽은 4,000 이하 JPEG 만 받으므로 상대를 공격할 수는 없음). → JPEG·PNG·GIF·WebP·BMP 만 받고 나머지는 "이 사진은 보낼 수 없어요". 시험 `흔한 형식만 받음…`.
- 평문 사본: 보낸 쪽 파일 = 봉한 blob, 받은 쪽 파일 = 받은 blob 바이트(첫 바이트 0x01), 열기는 메모리에서만. 고른 원본은 위 1·2번. 디스크 평문 JPEG 없음(`no_plaintext_jpeg_on_disk`).
- EXIF: 새 `img.Image` 에 픽셀만 → JFIF 뿐(`prepare_strips_exif_gps`).
- 보기 화면: 저장·공유·길게 누르기 메뉴 없음, 캡처 막기는 S9a 앱 전체. 닫을 때 `evict` + `imageCache.clear()` + `clearLiveImages()` + 바이트 0.
- 만료 뒤: sweep·방 지우기·친구 지우기·칸 열쇠 없는 행 지우기 모두 `moveMessagePhotosToTrash` 를 같은 트랜잭션에서 → 커밋 뒤 파일 삭제. 시작 때 어느 행도 가리키지 않는 사진 파일 정리. e2e 뒤 서버 blob 폴더에 파일 0.
- S8 과 함께: 사진 봉투 저장은 글과 같은 만료 규칙(`min(server_ts − offset + ttl, 처리한 때 + ttl)`). 올리는 2분 사이 상대의 수락이 와도 사진은 올린 ttl·그때의 `ep` 로 나가 blob 과 맞음(`ep` 는 받는 쪽이 따라가지 않으므로 문제 없음). 보내기 화면 안내 한 줄의 시간은 화면을 연 때의 방 시간(넓은 검정에서 이미 지적, 낮음 — 바뀐 경우는 드물고 실제 ttl 은 보낼 때의 방 시간).
- PROTOCOL 과 코드: 11장 보내기 5·받기 5, 13장 blob 형식, 14장 크기 — 코드와 같음(이번 고침 포함).
- (제안) 표시: 새 결정은 모두 PROTOCOL·USER_TODO 에 (제안)/확인 목록으로 있음. 사용자 확정 사항을 바꾼 것 없음.
- 비밀·개인정보·디버그 코드: 추가된 `lib` 코드에 `print`·로그·주소·열쇠 없음. `toString` 은 ID·내용을 숨김.

## 5. 로컬 검사 (CI 대신, 합치기·고침 뒤 마지막 코드 baa20f9)

- `flutter gen-l10n`: 변경 없음
- `dart format --set-exit-if-changed lib test integration_test`: 179 파일 0 변경
- `flutter analyze`: 문제 없음
- `flutter test`: 651 통과, 22 건너뜀(e2e — 아래에서 따로)
- 서버 `gofmt -l .` 빈 출력, `go vet ./...` 통과, `go test -race -count=1 ./...` 모두 통과
- e2e: 실제 Go 서버(`-web-dir web`, 빈 포트, 임시 DB·blob 폴더) + `flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=…` 22 통과, 끝난 뒤 blob 파일 0
- web: `node --test web/test/*.test.mjs` 7 통과
- Android/iOS 빌드: 이 환경에서 불가. 네이티브 파일(`ios/Runner/Info.plist`·`InfoPlist.strings`)과 새 플러그인(`image_picker`)이 바뀌어 `docs/USER_TODO.md` 8장 "CI 복구 후 확인"에 "PR #14 Android/iOS 빌드 미확인"이 있음.

## 6. 사용자 할 일

- CI 결제 복구 뒤 PR #14 의 `android-build`·`ios-build` 확인(USER_TODO 8장).
- 실기기: 사진 고른 뒤 임시 파일이 남지 않는지(`docs/device_checklist.md`).
- (제안) 화면 요소·문구 확인(USER_TODO 대화방 목록의 S7 항목 — 이번에 "다시 보낸 사진은 처음 시간으로 사라짐", "드문 형식은 보낼 수 없음" 추가).
