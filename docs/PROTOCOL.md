# CONTACT 프로토콜 v1

이 문서가 서버·앱 구현의 기준이다. 코드와 이 문서가 다르면 둘 중 하나를 고치는 PR을 낸다(몰래 다르게 두지 않음).
모든 새 결정은 (제안)이다(계획 확인 2026-12-21).

목차
1. 공통 규칙
2. 신분·ID·배달 토큰
3. 서버 API
4. 요청 서명
5. 연결 카드(QR·초대 링크)
6. 암호 프로토콜(X3DH식 시작, Double Ratchet, 봉인)
7. 봉투와 내부 형식
8. 앱 사이 메시지(payload)
9. 시간·만료 규칙
10. 시간 변경 상태 기계
11. 보내기·받기 처리 순서
12. 안전 번호
13. 기기 안 저장 형식
14. 제한 값 한눈에

---

## 1. 공통 규칙

- **b64u**: RFC 4648 §5 base64url, 패딩(`=`) 없음. 받을 때 패딩·공백·다른 알파벳·정규형이 아닌 값(마지막 글자의 남는 비트가 0이 아님)은 거부한다.
- 정수의 바이트 표기: 빅엔디언(u32 = 4바이트, u64 = 8바이트).
- 시각: 유닉스 밀리초(정수). JSON에서는 숫자.
- 문자열 상수는 ASCII 바이트 그대로이고 끝에 0바이트를 붙이지 않는다. `||` 는 바이트 이어 붙이기.
- 서버 JSON: UTF-8, `Content-Type: application/json`(매개변수는 `charset=utf-8`만 허용 — Dart `http`가 붙이는 값), **모르는 필드가 있으면 400**, 같은 키 두 번이면 400, 깊이 3 넘으면 400, 키는 대소문자까지 정확히 같아야 함(`"TO"`는 모르는 필드). (S1 계획 확인에서 보탬)
- 앱 사이 JSON(8장): 모르는 필드는 무시(앞으로 판 올림 대비), 필수 필드가 없거나 형식이 틀리면 메시지를 버린다.
- 난수는 모두 OS 보안 난수(Dart `Random.secure()` 를 쓰는 `cryptography` 함수, Go `crypto/rand`).
- 비밀 값 비교는 일정 시간 비교(Go `subtle.ConstantTimeCompare`, Dart는 `cryptography`의 비교 또는 길이 고정 XOR 누적).

## 2. 신분·ID·배달 토큰

| 이름 | 크기 | 설명 |
|---|---|---|
| `sign_pub` / `sign_priv` | 32 / 32(seed) | Ed25519 신분 서명 열쇠 |
| `dh_pub` / `dh_priv` | 32 / 32 | X25519 신분 교환 열쇠 |
| `device_id` | 16바이트, 문자열로는 b64u 22글자 | `SHA-256(sign_pub)[0:16]` |
| `delivery_token` | 32 | 무작위. 친구에게만 줌. 보낼 때 냄 |
| `delivery_hash` | 32 | `SHA-256(delivery_token)`. 서버는 이것만 저장 |
| `opk_id` / `opk_pub` | 16 / 32 | 1회용 X25519 열쇠(카드마다 새로) |

`device_id`를 JSON에 쓸 때는 b64u 22글자. 바이너리 형식 안에서는 16바이트 원본.

## 3. 서버 API

기본 주소: 설정값 `CONTACT_SERVER`(예: `https://contact.example.com`). 모든 API는 `/v1/` 아래.

### 3.1 공통 응답

- 모든 응답에 헤더 `X-Contact-Now: <서버 현재 밀리초>`. 앱은 이것으로 시계 차이를 잰다(9장).
- 오류: 상태 코드 + 본문 `{"error":"<코드>"}`. 추가 필드는 표에 적은 것만.
- 응답 헤더: `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`. 서버는 HTML을 내보내지 않는다.
- 경로는 정리된 모양만 받는다: `//`, `/./`, `/../` 가 섞이거나 정리하면 달라지는 경로는 리디렉트하지 않고 404 `not_found`(S0 검정 2번).
- 요청 줄의 대상은 `/`로 시작하는 경로 형식만(절대 주소 형식은 400).
- 쿼리: 경로마다 정한 이름만, 각 한 번만. 값은 10진수(앞자리 0 없음, 부호 없음) 또는 b64u 글자만. 모르는 이름·중복·빈 값 → 400. 앱은 퍼센트 인코딩이 필요 없는 값만 보내므로 중간(Cloudflare)의 주소 정규화가 서명한 문자열을 바꾸지 않는다.
- 예외: Go(net/http)가 처리 함수까지 오기 전에 직접 거절·응답하는 경우(Host 없음 400, 머리글이 너무 큼 431, `OPTIONS *` 200)에는 위 공통 헤더·JSON 본문이 없다. 머리글 한도는 `MaxHeaderBytes` 16KiB에 Go가 4KiB 여유를 더해 실제로는 약 20KiB다.

| 상태 | 코드 | 언제 |
|---|---|---|
| 400 | `bad_request` | 형식 오류, 모르는 필드·쿼리, 잘못된 b64u, 허용되지 않은 ttl, 배달 토큰 헤더 형식 오류, 빈 body·blob, blob 길이가 Content-Length와 다름, 실시간 요청에 `Origin` 헤더 |
| 401 | `bad_signature` | 서명 헤더 없음·형식 오류·검증 실패 |
| 401 | `clock_skew` | 시각 차이 5분 초과. 본문에 `"now": <ms>` 추가 |
| 401 | `replay` | 같은 기기·nonce를 11분 안에 다시 씀 (S1a 넓은 검정 4번에서 10분→11분, 제안) |
| 401 | `unknown_device` | 등록되지 않은 기기(서명 검증 전에 기기를 찾으므로 서명이 틀려도 이 코드) |
| 404 | `not_found` | 경로 없음, 내 것이 아니거나 만료된 blob |
| 404 | `unknown_recipient` | 받는 사람이 없거나 배달 토큰이 틀림(둘을 구분하지 않음 — 봉투 보내기 경로 안에서만. 아래 "기기 존재 노출" 참고) |
| 404 | `invite_unavailable` | 초대가 없음·만료·이미 쓰임(구분하지 않음) |
| 405 | `method_not_allowed` | |
| 409 | `conflict` | 초대 ID 충돌 |
| 411 | `length_required` | blob 올리기에 Content-Length 없음 |
| 413 | `too_large` | 요청 본문 한도 초과, 봉투 body가 65,536바이트 초과, blob이 10MiB 초과 |
| 415 | `unsupported_media_type` | Content-Type 틀림 |
| 429 | `rate_limited` | 요청 제한(서버 전체 실시간 연결 한도 포함). 헤더 `Retry-After: <초>`(정수 1 이상) |
| 429 | `too_many_invites` | 살아 있는 초대 20개 초과 |
| 507 | `mailbox_full` | 받는 사람의 대기 봉투 2,000개 또는 대기 봉투 body 합계 64MiB(제안) 또는 사진 200MiB 초과 |
| 507 | `server_full` | 서버 전체 디스크 한도 또는 등록 기기 수 한도 초과 |
| 500 | `internal` | 그 밖(내용은 로그에도 남기지 않음, 오류 종류만) |

- 기기 존재 노출(S1a 넓은 검정 6번, 받아들인 노출, 제안): 서명 요청은 기기를 먼저 찾으므로, 등록된 ID에 아무 서명을 붙이면 401 `bad_signature`, 없는 ID면 401 `unknown_device`가 온다. 기기 ID는 연결 카드의 `sign_pub`으로 계산되므로, 카드를 가진 사람은 서명 없이 "그 기기가 아직 서버에 등록돼 있는지"(예: 상대가 앱을 지웠는지·90일 미사용)를 알 수 있다. 앱의 재등록 흐름(아래 `unknown_device` → 재등록)에 이 구분이 필요해 받아들인다. `unknown_recipient`의 "구분하지 않음"은 봉투 보내기 경로에서 토큰 틀림과 기기 없음을 숨긴다는 뜻이지, 기기 존재 자체를 숨긴다는 뜻이 아니다.

### 3.2 경로 목록

표의 "인증"이 `서명`이면 4장의 헤더가 필요, `토큰`이면 `X-Contact-Delivery: <b64u(delivery_token)>`가 필요, `없음`은 아무것도 필요 없음.

| 메서드·경로 | 인증 | 요청 | 성공 응답 |
|---|---|---|---|
| `POST /v1/devices` | 서명(등록용, 4.3) | `{"sign_pub":b64u32,"delivery_hash":b64u32}` | 새로: 201 `{"device_id":id}` / 이미 있음(같은 열쇠): 200 같은 본문, `delivery_hash`를 새 값으로 바꿈 |
| `DELETE /v1/devices/me` | 서명 | 본문 없음 | 204. 기기·받을 봉투·받을 blob(파일 포함)·만든 초대·알림 토큰을 지우고 실시간 연결을 닫음 |
| `PUT /v1/devices/me/push` | 서명 | `{"kind":"apns"\|"apns_sandbox"\|"fcm","token":문자열}` | 204 |
| `DELETE /v1/devices/me/push` | 서명 | 없음 | 204 |
| `POST /v1/envelopes` | 토큰 | `{"to":id,"ttl":3600\|86400\|604800,"body":b64u}` | 201 `{"id":b64u16,"server_ts":ms,"expires_at":ms}` |
| `GET /v1/envelopes?after=<seq>&limit=<n>` | 서명 | `after` 기본 0, `limit` 1~100 기본 100 (body 합계 1MiB 상한 때문에 더 적게 올 수 있음 — 아래) | 200 `{"now":ms,"envelopes":[{"seq":int,"id":b64u16,"server_ts":ms,"expires_at":ms,"body":b64u}],"more":bool}` |
| `POST /v1/envelopes/ack` | 서명 | `{"ids":[b64u16, …]}` (1~100개) | 200 `{"deleted":n}`. 내 것이 아닌 ID는 조용히 무시 |
| `POST /v1/blobs?to=<id>&ttl=<ttl>` | 토큰 | 본문 = blob 바이트, `Content-Type: application/octet-stream`, `Content-Length` 필수 | 201 `{"id":b64u16,"expires_at":ms}` |
| `GET /v1/blobs/{id}` | 서명 | 없음 | 200 바이트(`application/octet-stream`). 받는 사람만 |
| `DELETE /v1/blobs/{id}` | 서명 | 없음 | 204(없어도 204). 받는 사람만 |
| `POST /v1/invites` | 서명 | `{"id":b64u16}` (= 카드의 `opk_id`) | 201 `{"expires_at":ms}` (= 지금 + 24시간). 같은 기기가 같은 ID로 다시 보내면 200 + 처음 `expires_at`(늘리지 않음, 멱등). 다른 기기의 ID면 409 |
| `POST /v1/invites/claim` | 없음 | `{"id":b64u16}` | 200 `{}` (그 행을 지움). 두 번째부터 404 `invite_unavailable` |
| `GET /v1/ws` | 서명(업그레이드 요청) | WebSocket | 3.4 |
| `GET /healthz` | 없음 | | 200 `ok` (text/plain) |

세부 규칙
- 봉투 보내기: `body`를 풀었을 때 1~65,536바이트. 요청 본문 전체 최대 90KiB. 서버는 `to` 기기의 `delivery_hash`와 `SHA-256(토큰)`을 일정 시간 비교한다. 기기가 없을 때도 비슷한 시간이 걸리도록 가짜 해시와 비교한다. `server_ts` = 서버가 받은 시각, `expires_at = server_ts + ttl*1000`.
- 가져오기: `expires_at > 지금`이고 `to_id = 나`이고 `seq > after`인 것을 `seq` 오름차순으로. `seq`는 서버 전체에서 늘어나는 정수(내부 번호, 지워진 번호를 다시 쓰지 않음 — SQLite `AUTOINCREMENT`).
- 가져오기 한 번의 body 합계 상한(S1a 넓은 검정 1번, 제안): 담을 봉투의 풀린 body 합계가 1MiB(1,048,576바이트)를 넘으면 거기서 멈추고 `more: true`. 첫 봉투 하나는 크기와 상관없이 담는다. 그래서 `limit`보다 적게 와도 `more`가 true일 수 있다 — 앱은 개수가 아니라 `more`로 다음 페이지를 판단한다. 서버는 응답을 봉투 하나씩 써 나가며(전체를 한꺼번에 만들지 않음), 서버 전체에서 동시에 처리하는 가져오기는 32개까지(자리가 없으면 5초 기다린 뒤 429 `rate_limited`, `Retry-After: 1`).
- `seq` 메타데이터(S1a 넓은 검정 11번, 받아들인 메타데이터, 제안): `seq`가 서버 전체에서 늘어나는 번호라, 받는 사람은 두 가져오기 사이의 `seq` 차이로 그동안 서버 전체에 들어온 봉투 수(다른 사람들의 통신량)를 대략 알 수 있다. 누가 누구에게 보냈는지는 알 수 없다. 받는 사람별 커서로 바꿀지는 S1b 계획 확인에서 판단한다.
- 앱은 `after`를 한 번의 가져오기 안에서 `more`가 false가 될 때까지 페이지를 넘기는 데만 쓰고, 저장해 두지 않는다(다음 가져오기는 `after=0`부터; ack로 지운 봉투는 다시 오지 않음). (S1 계획 확인에서 보탬)
- 봉투 보내기 오류 순서: 429(IP 횟수 제한) → 415/413 → 400 → 429(IP body 바이트 제한, 3.6) → 404 `unknown_recipient` → 429(받는 사람 제한) → 507(`mailbox_full` → `server_full`). (S1a 넓은 검정 2번에서 IP 바이트 제한을 보탬, 제안) 배달 토큰 헤더가 b64u 32바이트 모양이 아니면 400(기기 존재 여부와 무관하므로 숨길 필요 없음).
- 서명 요청에 401 `unknown_device`가 오면(90일 미사용 삭제 등) 앱은 같은 열쇠·같은 `delivery_hash`로 `POST /v1/devices`를 다시 하고 원래 요청을 한 번 다시 보낸다. 친구가 가진 토큰은 그대로 쓸 수 있다. 서버에서 지워진 동안의 봉투는 없어진다. (S1 계획 확인에서 보탬, S4가 구현)
- 확인(ack): 받은 즉시 행을 지운다(`secure_delete`).
- blob: 1~10,485,760바이트(10MiB). 받는 사람별 합계 200MiB. ttl 규칙은 봉투와 같음. 파일 이름은 blob ID(무작위)이고 저장 폴더 밖으로 나갈 수 없음(ID는 b64u 22글자만 허용).
- 초대: 기기당 살아 있는 초대 최대 20개. 만료·claim 즉시 행 삭제. `claim`은 `DELETE … WHERE id=? AND expires_at>?` 한 문장으로(동시에 두 명이 와도 한 명만 성공).
- 알림 토큰: 1~4,096바이트, 출력 가능한 ASCII(0x20~0x7E)만.
- 모든 서명 요청은 `devices.last_seen_day`(UTC 날짜 하나)를 덮어쓴다. 90일 지난 기기는 하루 한 번 청소에서 삭제.
  - 값은 1970-01-01(UTC)부터 지난 날 수(정수). "오늘 − last_seen_day > 90"이면 삭제. 서버는 "오늘 이미 씀"을 메모리에 기억해 DB 쓰기를 하루 한 번으로 줄인다. (S1a 개발에서 보탬, 제안)
- 본문이 없는 요청(`GET`, `DELETE`)에 본문이 1바이트라도 있으면 413 `too_large`. 경로에 정한 쿼리가 없으면 쿼리가 붙은 요청은 400. (S1a 개발에서 보탬, 제안)
- 봉투 보내기의 디스크 한도: DB가 실제로 쓰는 바이트(빈 페이지 제외) + WAL 파일 + 이번 body가 `disk_limit_bytes`(기본 8GiB)를 넘으면 507 `server_full`. S1b에서 blob 바이트도 더한다. (S1a 개발에서 보탬, 제안)

### 3.3 서버가 저장하는 것 (이것 말고는 없음)

| 표 | 열 |
|---|---|
| devices | id, sign_pub, delivery_hash, push_kind, push_token, last_seen_day |
| envelopes | seq, id, to_id, body, server_ts, expires_at |
| blobs | id, to_id, size, expires_at (+ 디스크 파일) |
| invites | id, owner_id, expires_at |

메모리에만: 요청 제한 카운터(키 = HMAC(프로세스 시작 때 만든 무작위 비밀, IP)), 재전송 nonce 캐시, 실시간 연결 목록. 로그: 시작·종료·오류 종류·청소 건수만. 요청 경로·ID·IP·본문·토큰은 로그에 쓰지 않는다.

### 3.4 실시간 연결 (`GET /v1/ws`)

- 업그레이드 요청 자체를 4장 방식으로 서명(본문 없음). 실패하면 업그레이드하지 않고 401.
- 서버 → 앱 텍스트 프레임(JSON): 연결 직후 `{"t":"ready","now":ms}`, 새 봉투가 오면 `{"t":"new"}`(1초에 최대 1번으로 묶음). 내용·보낸 사람 정보 없음.
- 앱은 데이터를 보내지 않는다(보내면 서버가 닫음). 서버가 30초마다 ping, 60초 응답 없으면 닫음. 기기당 연결 최대 2개(새 연결이 오면 가장 오래된 것을 닫음). 프레임 최대 1KiB. 압축(permessage-deflate) 없음.
- 업그레이드 요청에 `Origin` 헤더가 있으면 400(브라우저에서의 연결을 받지 않음, 앱은 `Origin`을 보내지 않는다). 서버 전체 연결 수 한도(기본 2,000)를 넘으면 429. 업그레이드 전 오류는 모두 3.1 JSON 형식.
- 앱은 `ready`·`new`를 받으면 가져오기(GET /v1/envelopes)를 한다. 끊기면 1, 2, 4 … 최대 60초 간격으로 다시 연결.

### 3.5 알림 발송 (S10)

봉투가 들어왔을 때 받는 기기에 실시간 연결이 없고 알림 토큰이 있으면, 기기당 30초에 한 번까지:
- APNs: `alert` 에 `loc-key: "NEW_MESSAGE"`, `sound: default`, `apns-collapse-id: new`, `apns-expiration: <봉투 expires_at 초>`, `apns-push-type: alert`, `apns-priority: 10`. 다른 데이터 없음.
- FCM HTTP v1: 데이터 메시지 `{"k":"n"}` 만, `android.ttl` = 봉투 남은 시간, `android.priority: high`, `collapse_key: new`. 앱의 네이티브 서비스가 고정 문구 알림을 띄움.
- 토큰이 무효라는 응답(APNs 410 / FCM UNREGISTERED)이면 토큰을 지운다.

### 3.6 요청 제한 (IP 기준, 메모리)

| 대상 | 한도 |
|---|---|
| `POST /v1/devices` | IP당 10회/시간 |
| `POST /v1/envelopes` | IP당 120회/분, 받는 사람당 600회/시간 |
| `POST /v1/blobs` | IP당 30회/10분 |
| `POST /v1/invites` | 기기당 30회/일 |
| `POST /v1/invites/claim` | IP당 20회/시간 |
| 그 밖의 서명 요청 | 기기당 300회/분 |
| 동시 연결 | IP당 20 |
| `POST /v1/devices` (제안) | IPv6 /48 묶음당 30회/시간, 서버 전체 1,000회/시간 |
| `POST /v1/envelopes` body 바이트 (제안) | IP(IPv6 /64)당 32MiB/시간, IPv6 /48 묶음당 128MiB/시간 |
| 받는 사람별 대기 body 합계 (제안) | 64MiB (넘으면 507 `mailbox_full`) |
| 가져오기 동시 처리 (제안) | 서버 전체 32 (5초 기다린 뒤 429) |

IP는 설정 `trust_cf_header=true`일 때만 `CF-Connecting-IP`(값이 올바른 IP가 아니거나 없으면 TCP 주소), 아니면 TCP 주소. IPv6는 앞 64비트(/64)를 한 IP로 센다(주소를 바꿔 가며 피하지 못하게). 값은 설정 파일로 바꿀 수 있게 하되 위 값이 기본. (S1 계획 확인에서 보탬)
- (S1a 넓은 검정 2·3번에서 보탬, 제안) IPv6는 한 회선이 /48을 통째로 받는 일이 흔해 /64만 세면 주소를 바꿔 가며 등록 한도·디스크를 무력화할 수 있다. 그래서 등록과 봉투 바이트에 /48 묶음 한도를 더하고, 등록에는 서버 전체 한도도 둔다(봇이 `max_devices`를 채워 90일 동안 새 사용자를 막는 것보다, 한 시간 단위로 등록이 막히는 편이 덜 나쁨). 한도는 넓은 묶음부터(/48 → IP → 서버 전체) 보고, 뒤 단계가 거절하면 앞 단계에서 쓴 몫을 돌려준다(IP 한도에 걸린 요청이 서버 전체 몫을 쓰지 못하게). 봉투 바이트 한도는 body를 해석한 뒤 세며, 토큰이 틀린 요청도 센다(보내는 IP의 몫). IPv4는 /48 묶음이 없다. 여러 IP를 가진 공격자는 여전히 디스크를 채울 수 있고 그때는 507 `server_full`(받아들인 한계).
- 설정 키(제안): `rate_devices_per_hour_48`, `rate_devices_total_per_hour`, `rate_envelope_bytes_per_hour`, `rate_envelope_bytes_per_hour_48`, `max_pending_bytes`.
- `trust_cf_header=true`는 `addr`가 루프백(127.0.0.0/8, `::1`, `localhost`)일 때만 켤 수 있다. 아니면 시작하지 않는다(종료 코드 2): Cloudflare를 거치지 않고 포트에 바로 붙는 누구나 `CF-Connecting-IP`를 바꿔 IP 한도를 피할 수 있기 때문. (S1a 넓은 검정 9번, 제안)
- 받는 사람당 한도는 배달 토큰이 맞은 요청만 센다(토큰 없는 사람이 남의 받는 한도를 써 버리지 못하게).
- "동시 연결"은 IP별로 지금 처리 중인 요청 + 열린 실시간 연결 수다(Cloudflare Tunnel 뒤에서는 TCP 연결 하나에 여러 IP가 섞이므로).
- 구현(S1a 개발에서 보탬, 제안): 토큰 버킷(한도만큼 한꺼번에 쓸 수 있고 고르게 다시 참). 기기당 한도의 열쇠도 HMAC(시작 비밀, 기기 ID). 제한 표 하나는 최대 10만 열쇠이고 5분마다 다시 가득 찬(=쓰지 않은 것과 같은) 칸을 비운다. 표가 찼는데 비울 칸이 없으면 새 열쇠는 429(메모리를 지키려고). 동시 처리 수 초과는 `Retry-After: 1`.

## 4. 요청 서명

### 4.1 헤더

| 헤더 | 값 |
|---|---|
| `X-Contact-Device` | device_id (b64u 22글자) |
| `X-Contact-Ts` | 유닉스 밀리초, 10진수, 앞자리 0 없음 |
| `X-Contact-Nonce` | 무작위 16바이트 b64u(22글자) |
| `X-Contact-Sig` | Ed25519 서명 64바이트 b64u(86글자) |

### 4.2 서명할 바이트 (정확히 이 순서, 줄바꿈은 0x0A 한 바이트)

```
"CONTACT-v1-auth" 0x0A
METHOD            0x0A     대문자, 예: GET
REQUEST_URI       0x0A     요청 줄에 쓴 그대로의 경로+쿼리, 예: /v1/envelopes?after=12&limit=100
TS                0x0A     X-Contact-Ts 값 그대로
NONCE             0x0A     X-Contact-Nonce 값 그대로
hex(SHA-256(BODY))         소문자 16진수 64글자. 본문이 없으면 빈 바이트의 해시
```
- 서버는 `r.RequestURI`(Go)를 그대로 쓴다(`/`로 시작하지 않으면 400 — 3.1). 앱은 서명한 문자열과 똑같은 경로·쿼리로 요청한다(쿼리 순서·인코딩을 바꾸지 않음). Cloudflare Tunnel은 경로를 바꾸지 않는다.
- 검사 순서: 헤더 형식 → |서버 시각 − TS| ≤ 300,000ms → 기기 찾기(등록 요청 제외) → 서명 검증 → (기기, nonce)가 11분 안에 쓰인 적 없으면 기록.
  - nonce를 11분 기억하는 까닭(S1a 넓은 검정 4번, 제안): 한 서명 요청이 시각 검사를 통과할 수 있는 기간은 TS−5분 ~ TS+5분의 최대 10분이다. 10분만 기억하면 TS = 지금+5분으로 서명한 요청을 정확히 10분 뒤 다시 보낼 때 nonce가 막 지워져 통과했다. 그래서 2×5분 + 1분.
  - 서버 전체 순서(S1a 개발에서 보탬, 제안): Content-Type(415)·본문 크기(413) → 위 서명 검사(401, nonce는 "이미 쓰였는지"만 봄) → 기기당 제한(429) → nonce 기록(401 `replay`: 같은 요청이 동시에 온 경우) → 쿼리·JSON 해석(400) → 처리. 429로 거절한 요청은 nonce를 기록하지 않아 캐시를 부풀리지 못하고, 재전송은 제한보다 먼저 401이라 남의 기기당 한도를 쓰지 못한다(S1a 넓은 검정 5번에서 고침). 서명은 받은 본문 바이트 그대로에 대해 확인하고, 해석은 서명이 맞은 뒤에 한다. 헤더는 각각 정확히 한 번만 있어야 한다(두 번이면 `bad_signature`). 서명 검증 전에는 nonce를 기록하지 않는다(쓰레기로 캐시를 채우지 못하게). 캐시 최대 100만 개, 넘치면 가장 오래된 것부터 버림.
- 서버를 다시 켜면 캐시가 비므로, 켠 뒤 5분 동안은 같은 요청을 다시 보낼 수 있는 틈이 있다. 서명 요청은 모두 같은 일을 두 번 해도 안전하게(멱등) 만들어 피해를 없앤다.

### 4.3 등록 요청

`POST /v1/devices`는 기기가 아직 없으므로 본문의 `sign_pub`으로 검증한다. `X-Contact-Device`가 `b64u(SHA-256(sign_pub)[0:16])`와 다르면 401 `bad_signature`.
- `sign_pub`이 약한 Ed25519 공개 열쇠(작은 위수 점 8개 또는 정규형 아닌 인코딩, 6.1)면 서명 검증 전에 400 `bad_request` (S2 넓은 검정 1번, (제안)). Go `crypto/ed25519.Verify`는 이런 열쇠도 받아들이므로(예: 항등원 열쇠 + 서명 `01 00…00 ‖ 0…0`은 아무 요청에나 맞음) 서버가 직접 막는다. 검사 목록은 앱 `isWeakEd25519PublicKey`와 같다.
순서(S1a 개발에서 보탬, 제안): IP 제한(429) → 415/413 → 헤더 형식·시각(401) → 본문·쿼리 해석(400) → ID 일치(401) → 서명·nonce(401) → 저장(507 `server_full` / 201 / 200). 같은 ID에 다른 `sign_pub`이 이미 있으면(SHA-256 앞 16바이트 충돌, 사실상 없음) 401 `bad_signature`.

## 5. 연결 카드 (QR·초대 링크)

카드를 **보여 주는 쪽 = R(응답자)**, 카드를 **읽는 쪽 = I(시작자)**.

### 5.1 바이너리 형식

```
ver        1   0x01
kind       1   0x01 = QR, 0x02 = 초대 링크
sign_pub  32   R
dh_pub    32   R
opk_id    16   무작위 (초대 링크면 서버 초대 ID로도 씀)
opk_pub   32   R의 1회용 X25519 공개 열쇠
token     32   R의 delivery_token
ttl        4   u32, 방 시간(초): 3600 | 86400 | 604800  (R의 "새 대화 기본 시간")
issued    8   u64, 만든 시각(ms, R의 시계, 표시·참고용)
name_len   1   1..120
name       n   R의 이름 UTF-8 (8장의 이름 규칙)
sig       64   Ed25519(R.sign_priv, "CONTACT-v1-card" || 위의 모든 바이트)
```
최대 343바이트. 받는 쪽은 길이·ver·kind·ttl·이름·서명을 모두 검사하고 하나라도 틀리면 "쓸 수 없는 코드예요"를 보여 준다.
- 이름은 만드는 쪽이 8장 이름 규칙으로 정리한 **정규형**으로 넣고 서명한다. 받는 쪽은 `정리(name) == name`이 아니면 거부한다(서명된 바이트를 고쳐 쓰지 않음, S2 계획 확인 (제안)).
- 카드 안의 `dh_pub`·`opk_pub`은 I가 X3DH를 계산할 때 0 결과 검사로 걸러진다(6.1).

### 5.2 주소 형식

- 초대 링크·QR 모두: `https://mie-geung.github.io/contact/i/#` + b64u(card)
  - `#` 뒤는 브라우저가 어떤 서버에도 보내지 않는다. 웹 페이지 주소는 설정값 `CONTACT_WEB_BASE`(기본 `https://mie-geung.github.io/contact`). 대안 B(서버가 `web/`을 직접 제공, PLAN 2.4)면 `https://<서버 도메인>/contact`. 앱은 이 값의 호스트·경로로 만든 주소만 초대 링크로 받아들인다.
- 앱 직접 열기(웹 페이지의 "앱 열기" 버튼): `miecontact://i?c=` + b64u(card)
  - Android 웹 버튼은 `intent://i?c=<card>#Intent;scheme=miecontact;package=app.mie.contact;end` 로 우리 앱에만 전달(다른 앱이 같은 scheme을 가로채지 못하게).
- 앱은 세 형식(https 링크, miecontact 링크, QR 글자)을 모두 같은 해석기로 읽는다. 그 밖의 주소는 무시.
  - 해석 규칙(S2, (제안)): 글자 전체가 600글자 이하, `<CONTACT_WEB_BASE(끝 / 없앰)>/i/#<b64u>` 또는 `miecontact://i?c=<b64u>` 와 **글자 그대로** 앞부분이 같고 뒤는 정규형 b64u 뿐이어야 한다(대소문자·퍼센트 인코딩·쿼리·포트 변형은 받지 않음). QR 글자는 https 링크와 같은 글자다.
- 웹 페이지는 카드에서 이름만 꺼내 `textContent`로 보여 준다(HTML로 넣지 않음). 서명 검사는 하지 않는다(표시용).

### 5.3 유효 기간과 1회용

- QR 카드: 화면을 열 때 새로 만들고, 30분 지나거나 한 번 쓰이면 새 카드로 바꿔 그린다. `opk` 유효 = 만든 때 + 30분.
- 초대 링크: 만들 때 `POST /v1/invites {"id": opk_id}`를 먼저 성공시키고 나서 링크를 내준다. `opk` 유효 = 서버가 준 `expires_at`.
- R은 opk의 `valid_until`을 내 시계 기준으로 저장한다(QR = 만든 때 + 30분, 초대 = 서버 `expires_at − offset`). `hello` 봉투의 `server_ts − offset`(9장)이 `valid_until` 이하일 때만 받아들인다. 늦게 처리하더라도 서버가 받은 시각으로 판단하므로, 24시간 안에 claim·전송했으면 R이 며칠 뒤 앱을 열어도 연결된다(봉투 ttl 안이라면). 기간이 지난 opk 비밀 열쇠는 만료 엔진이 지운다(유효 + 7일 뒤, 늦게 도착한 봉투 처리용).
- I는 초대 링크면 연결하기 전에 `POST /v1/invites/claim`을 성공해야 한다. 404면 "이 링크는 이미 쓰였거나 만료됐어요". QR은 claim이 없다.

## 6. 암호 프로토콜

### 6.1 KDF·서명 맥락 문자열 (모두 ASCII)

| 쓰임 | 문자열 |
|---|---|
| X3DH 공유 비밀 | `CONTACT-v1 X3DH` |
| 루트 체인 | `CONTACT-v1 root` |
| 메시지 열쇠 펼치기 | `CONTACT-v1 msgkeys` |
| 봉인 | `CONTACT-v1 seal` |
| 사진 blob AAD | `CONTACT-v1 blob` |
| 안전 번호 | `CONTACT-v1 safety` |
| 세션 AD 앞머리 | `CONTACT-v1` |
| 카드 서명 | `CONTACT-v1-card` |
| hello 서명 | `CONTACT-v1-hello` |
| 요청 서명 | `CONTACT-v1-auth` + 0x0A |

HKDF는 모두 HKDF-SHA256. X25519 결과가 32바이트 모두 0이면 즉시 중단(작은 부분군 공격 방어).

Ed25519 서명을 확인할 때(카드·hello·요청 서명·기기 등록) 공개 열쇠가 **작은 위수 점**(8개 점, x 부호 비트 두 가지 모두: y ∈ {0, 1, −1, 위수 8의 두 y값})이거나 **정규형이 아닌 인코딩**(y ≥ 2^255−19)이면 서명을 보지 않고 실패로 본다 (S2 넓은 검정 1번, (제안)). 이런 "열쇠"는 비밀 열쇠 없이도 아무 메시지에나 맞는 서명을 만들 수 있어, 그 신분의 서명을 누구나 위조할 수 있기 때문이다. 앱은 `isWeakEd25519PublicKey`(primitives.dart), 서버는 S1 등록에서 같은 목록으로 막는다.

### 6.2 X3DH식 시작

I가 카드를 읽고 새 임시 열쇠 `EK`를 만든다.
```
DH1 = X25519(I.dh_priv,  R.opk_pub)
DH2 = X25519(EK.priv,    R.dh_pub)
DH3 = X25519(EK.priv,    R.opk_pub)
SK  = HKDF(ikm = 0xFF×32 || DH1 || DH2 || DH3, salt = 0x00×32, info = "CONTACT-v1 X3DH", L = 32)
AD  = "CONTACT-v1" || I.sign_pub || I.dh_pub || R.sign_pub || R.dh_pub        (138바이트)
```
R은 같은 값을 자기 쪽 열쇠로 계산(DH1 = X25519(opk_priv, I.dh_pub), DH2 = X25519(R.dh_priv, EK), DH3 = X25519(opk_priv, EK)).
- Signal X3DH와의 차이(제안, S2 계획 확인): 카드의 서명된 opk가 Signal의 "서명된 prekey(SPK)" 자리를 맡고, 따로 1회용 prekey(Signal의 DH4)는 없다. opk가 카드마다 새로 만들어지고 한 번만 쓰이므로(5.3) DH4가 주는 이득을 이미 얻는다.
- `hello`(8장)는 I의 첫 체인의 첫 메시지(`n = 0`)로 보낸다. R은 type 0x02 봉투를 풀어 **payload가 `hello`일 때만** 세션·opk "사용됨"을 저장한다(그 밖이면 상태를 바꾸지 않고 버림).
DH 계산이 끝나면 `EK.priv`, DH1~3을 지운다. R은 `hello` 복호화에 성공한 순간 opk를 "사용됨"으로 표시하고 opk 비밀 열쇠는 ratchet 첫 열쇠로만 남긴다(아래).

### 6.3 Double Ratchet (Signal 명세, 아래 정의로 고정)

```
KDF_RK(rk, dh_out) = HKDF(ikm = dh_out, salt = rk, info = "CONTACT-v1 root", L = 64)
                     → 새 rk = [0:32], 체인 열쇠 ck = [32:64]
KDF_CK(ck)         = mk  = HMAC-SHA256(ck, 0x01)
                     ck' = HMAC-SHA256(ck, 0x02)
ENCRYPT(mk, pt, ad): okm = HKDF(ikm = mk, salt = 0x00×32, info = "CONTACT-v1 msgkeys", L = 56)
                     key = okm[0:32], nonce = okm[32:56]
                     ct  = XChaCha20-Poly1305(key, nonce, pt, aad = ad)  → 암호문 || 태그16
HEADER             = dh_pub(32) || pn(u32) || n(u32)                        (40바이트)
메시지 AD           = AD(6.2) || HEADER
```
- mk는 메시지마다 한 번만 쓰이므로 mk에서 nonce를 유도해도 nonce가 겹치지 않는다.
- 초기화: I는 `DHs = 새 열쇠`, `DHr = R.opk_pub`, `(RK, CKs) = KDF_RK(SK, X25519(DHs, DHr))`. R은 `DHs = opk 열쇠쌍`, `RK = SK`, 체인 없음.
- 나머지 규칙(DH 단계, 건너뛴 열쇠, pn)은 Signal 명세 그대로.
- 건너뛴 열쇠는 `(헤더 dh_pub, n)`을 이름으로 저장하고, 저장 시각(주입한 Clock의 ms)을 함께 둔다.
- `MAX_SKIP = 1000` (S2 계획 확인에서 다듬음, (제안)):
  - **지금 체인**(헤더 dh_pub = DHr): `header.n − Nr > 1000`이면 그 메시지를 버린다(가짜 큰 n으로 계산을 오래 시키지 못하게).
  - **새 DH 단계**(헤더 dh_pub ≠ DHr): 옛 체인의 남은 열쇠(`Nr .. pn−1`)는 `pn − Nr ≤ 1000`일 때만 만들어 저장한다. 넘으면 옛 체인 열쇠를 **만들지 않고 버린 채** DH 단계를 계속한다(그 메시지들은 대개 서버에서 이미 만료돼 영영 오지 않는다. 이렇게 하지 않으면 상대가 오프라인인 동안 1,000통 넘게 사라진 뒤 세션이 영구히 깨진다). 새 체인에서 `header.n > 1000`이면 버린다.
  - 세션당 저장된 건너뛴 열쇠 합계는 1,000개까지. 넘으면 **가장 먼저 저장한 것부터** 지운다(새 메시지를 버리지 않음).
  - 이 판단은 모두 복사본 위에서 하므로, 복호화(태그 확인)에 실패한 메시지는 옛 체인을 버리게 하거나 열쇠를 밀어내지 못한다.
- 건너뛴 열쇠는 저장한 때부터 7일 뒤 삭제(복호화할 때와 S3 만료 엔진의 `pruneSkipped(now)` 양쪽에서).
- `Ns`·`Nr`·`pn`은 u32. `Ns`가 2^32−1에 닿으면 그 세션으로 더는 보내지 않는다(실제로는 닿지 않음, 넘침 방지).
- 헤더 dh_pub도 X25519 0 결과 검사를 거친다.
- **mk(그리고 거기서 나온 key·nonce)는 절대 두 번 쓰지 않는다.** nonce를 mk에서 유도하므로, 같은 체인 상태로 두 번 암호화하면(예: 보낸 뒤 상태 저장 전에 앱이 꺼져 다시 암호화) 같은 key·nonce로 다른 평문을 암호화하게 되어 내용과 인증이 깨진다. 그래서 암호화 함수는 상태를 제자리에서 바꾸지 않고 (새 상태, 암호문)을 돌려주며, 부르는 쪽은 11장대로 새 상태와 outbox 봉투를 한 트랜잭션으로 저장한 **뒤에만** 서버로 보낸다. 다시 보낼 때는 저장된 바이트를 그대로 보낸다.
- 복호화 실패 시 상태를 바꾸지 않는다(복사본으로 시도하고 성공했을 때만 저장).
- 쓴 mk, 지난 ck, 지난 DH 비밀 열쇠는 즉시 메모리·DB에서 지운다.

### 6.4 봉인(seal)

받는 사람 R의 `dh_pub`으로:
```
e       = 새 X25519 열쇠쌍
shared  = X25519(e.priv, R.dh_pub)
key     = HKDF(ikm = shared, salt = e.pub || R.dh_pub, info = "CONTACT-v1 seal", L = 32)
nonce   = 무작위 24바이트
body    = 0x01 || e.pub(32) || nonce(24) || XChaCha20-Poly1305(key, nonce, inner, aad = 0x01 || e.pub || R.dh_pub)
```
풀 때: 첫 바이트 0x01, 길이 ≥ 1+32+24+16+256(가장 짧은 inner), `e.pub`과의 X25519 결과가 0이면 거부(6.1). 실패는 모두 같은 하나의 실패로 다룬다.

nonce 규칙 한눈에 (S2 계획 확인): ratchet 메시지 = mk에서 유도(mk는 한 번만 씀, 6.3) / 봉인·DB 필드(13장)·사진 = 매번 무작위 24바이트(XChaCha20이라 무작위 nonce가 겹칠 걱정이 없음). 같은 열쇠에 고정 nonce를 쓰는 곳은 없다.

봉인은 서버에게서 보낸 사람·ratchet 헤더를 숨기는 용도다. 보낸 사람 확인은 안쪽 ratchet(또는 hello 서명)이 한다. 봉인 열쇠는 오래 쓰는 열쇠라 앞으로의 비밀은 없다(보낸 사람 ID만 해당, 내용은 ratchet이 지킴).

### 6.5 구현 메모 (S2에서 보탬, (제안))

- 코드: `app/lib/src/crypto/`. `package:cryptography` 는 `primitives.dart` 만 import 한다(테스트로 확인). 원시 연산은 직접 만들지 않는다.
- 실패는 모두 예외 하나 `CryptoFailure(code)` 로 알린다. `code` 는 고정 낱말(`bad_tag`, `zero_dh`, `bad_seal`, `limit`, `replay` …)이고 열쇠·내용을 담지 않는다. 부르는 쪽은 종류와 상관없이 "버리고 ack"(7장 4).
- ratchet·세션 함수는 순수 함수다: `ratchetEncrypt(state, pt, ad, now) → (새 상태, 헤더, 암호문)`, `ratchetDecrypt(state, header, ct, ad, now) → (새 상태, 평문)`. 입력 상태 객체는 바뀌지 않고, 상태 객체는 만들 때 비밀 값을 새로 복사해 둔다(옛 상태를 지워도 새 상태에 영향 없음).
- 받는 쪽은 `header.n = 2^32−1` 인 메시지를 버린다(Nr 넘침 방지). R 은 첫 메시지를 받기 전에는 보낼 체인이 없어 보내지 못한다.
- 건너뛴 열쇠는 "저장 시각 + 7일 ≤ 지금"이면 지운다(복호화·암호화·`pruneSkipped(now)` 때).
- 비밀 값 지우기는 최선 노력(`Uint8List.fillRange(0)`, `SecretKeyData.destroy()`)이다. Dart GC 가 만든 복사본까지는 지우지 못한다.
- 앱에서는 `cryptography_flutter` 플러그인이 스스로 등록돼 네이티브 가속을 켠다(2.3부터 `FlutterCryptography.enable()` 은 deprecated라 부르지 않음). 가속되는 것은 iOS(CryptoKit)의 X25519·Ed25519 정도이고 Android 는 대부분 순수 Dart 구현이다. 테스트는 순수 Dart 구현으로 RFC 벡터를 확인한다.
- 임시 열쇠(X3DH EK, 봉인 e, ratchet 첫 DHs)는 공개 함수에서 바깥 값을 받지 않고 늘 새로 만든다. 결과를 고정해야 하는 테스트만 `@visibleForTesting` 함수(`x3dhInitiateWithEphemeralForTesting`)를 쓰고, 테스트 `test_only_crypto_apis_not_used_in_lib` 가 앱 코드(lib/)에서 쓰지 않음을 지킨다 (S2 넓은 검정 4번).
- 실패 코드 중 `too_early` 하나만 "버리고 ack"가 아니다(`CryptoFailure.retryLater`, 7장 2).
- 저장 상태를 DB 에서 읽을 때는 `restoreSession`(비동기)을 쓴다: 구조 검사(13장)에 더해 시작자 device_id 와 ratchet DHs 공개 열쇠까지 다시 계산해 맞춰 본다 (S2 넓은 검정 10번).

## 7. 봉투와 내부 형식

서버의 `body` = 6.4의 봉인 바이트. 봉인을 푼 `inner`:

```
ver         1   0x01
type        1   0x01 = 보통, 0x02 = 시작(prekey)
sender_id  16   보낸 기기 ID 원본
-- type 0x02 일 때만 --
sender_sign_pub 32
sender_dh_pub   32
ek_pub          32
opk_id          16
hello_sig       64  Ed25519(sender_sign_priv, "CONTACT-v1-hello" || R.sign_pub || sender_dh_pub || ek_pub || opk_id)
-- 공통 --
header     40   6.3의 HEADER
ct          ≥16 6.3의 암호문
```
받는 쪽 검사
1. 봉인 풀기 실패 → 버리고 ack.
2. type 0x02: 보낸 이 열쇠가 내 것이면 버림(자기 자신과 연결하지 않음, (제안)). `sender_id == SHA-256(sender_sign_pub)[0:16]`, hello_sig 검증, opk_id가 내 것이고 유효 기간 안. 처음 쓰이는 opk면 X3DH로 세션 생성 후 복호화. 이미 같은 (sender_sign_pub, ek_pub)로 쓰인 opk면 그 세션으로 복호화(I가 답을 받기 전에 여러 개 보낸 경우). 다른 사람이 쓴 opk면 버림. type 0x02는 **반드시 이 경로**(`receivePrekey`)로만 연다 — 시작 정보는 ratchet AD에 들어가지 않으므로 `sender_id`로 찾은 세션에 바로 넘기면 확인이 빠진다(`sessionReceive`는 type 0x02를 거부, S2 넓은 검정 2번).
   - 순서 바뀜 (S2 넓은 검정 8번, (제안)): 처음 쓰이는 opk인데 복호화에 성공한 첫 payload가 `hello`가 아니고 헤더 `n ≥ 1`이면, hello(n = 0)보다 **같은 시작의 뒷 메시지가 먼저 온 것**이다. 이때는 `too_early`로 알리고 **버리지도 ack하지도 않는다**(세션·opk 상태도 바꾸지 않음). 봉투는 서버에 남아 다음 가져오기 때 다시 오고, 받는 쪽은 같은 가져오기 안에서 hello로 새 세션이 생기면 `too_early`로 남긴 봉투를 그 자리에서 다시 처리한다. hello가 끝내 오지 않으면 봉투는 서버 만료(ttl)로 사라진다. `n = 0`인데 hello가 아니거나 ttl이 카드와 다르면 다시 해도 같은 결과이므로 버리고 ack(`not_hello`). 복호화에 성공한 것만 `too_early`가 되므로, 위조·손상 봉투는 서버에 남지 않는다.
3. type 0x01: `sender_id`로 세션을 찾아 복호화. 세션이 없으면 버림.
4. 복호화 실패·패딩 오류·JSON 오류 → 버리고 ack(다시 와도 같은 결과이므로). 오류 내용은 로그에 남기지 않고 개수만 셈. (예외: 2의 `too_early`)
5. 차단한 상대면 복호화 뒤 내용 저장 없이 버리고 ack.

I는 R에게서 무엇이든 한 통 받기 전까지 모든 봉투를 type 0x02로 보낸다(같은 ek·opk). 받은 뒤부터 0x01.

평문 패딩: `pt = JSON바이트 || 0x80 || 0x00…`. 0x00의 개수는 **inner 전체 길이(type 0x01·0x02 모두)가 256의 배수**가 되도록 정한다(S2 계획 확인 (제안): pt만 256 배수로 맞추면 type 0x02가 176바이트 더 길어 서버가 봉투 크기로 "새 연결"을 알아챈다). 패딩(0x80과 뒤의 0x00들)은 1~256바이트. 받는 쪽은 inner 길이가 256의 배수가 아니면 거부하고, 풀 때 끝의 0x00을 지우되 최대 255개까지만 보고, 그다음이 0x80이 아니면 거부. JSON은 최대 20KiB.
- 남는 누출 (S2 넓은 검정 5번, 받아들임 (제안)): type 0x02 머리(250바이트)와 가장 짧은 hello JSON(약 157바이트)을 더하면 inner가 256을 넘으므로, type 0x02 봉투는 가장 작은 칸(inner 256 = body 329바이트)에 들어가지 않는다. 서버는 "body 329바이트 = 새 연결이 아님"만 알 수 있고, 512 이상 칸에서는 보통 메시지와 섞인다. 이를 없애려면 inner 최소 길이를 512로 올려야 하는데, 그러면 패딩이 256바이트를 넘게 되어 위 패딩 규칙(1~256바이트, 0x00 최대 255개)을 함께 바꿔야 한다. 얻는 것(한 칸의 구분)이 작아 v1에서는 그대로 둔다.

동시 연결(서로 동시에 QR을 찍은 경우): 같은 상대와 세션이 둘 생기면, **시작자의 device_id 바이트가 더 작은 세션**으로 보낸다. 다른 세션은 받기 전용으로 7일 유지 뒤 삭제.
- 보내기 후보에는 시작자마다 세션이 하나뿐이어야 한다(S2 넓은 검정 12번, (제안)). 같은 시작자의 세션 둘은 양쪽이 같이 아는 구분값이 없어 두 기기가 다른 것을 고를 수 있기 때문이다. 재연결(아래)로 새 세션이 생기면 **옛 세션은 그 자리에서 받기 전용**으로 돌려 후보에서 뺀다(시작한 쪽·받은 쪽 모두). `chooseSendSession`은 같은 시작자 세션이 둘 들어오면 오류로 막는다. 이미 친구인 같은 신분에게서 새 hello가 오면 새 세션으로 바꾸고 방은 유지(재설치가 아닌 재연결). 신분이 다르면 새 친구.
- 판정(S2 `classifyHello`, (제안)): 같은 신분 = `sign_pub` 과 `dh_pub` 이 모두 같음. 내가 시작한 세션이 아직 답을 기다리는 중에 그 상대의 hello 가 오면 "동시 연결"(두 세션 유지 + 위 규칙으로 고름), 아니면 "재연결". `sign_pub`(= device_id)은 같은데 `dh_pub` 이 다르면 받아들이지 않는다.
- hello 의 `ttl` 은 카드의 `ttl` 과 같아야 한다: I 는 다르면 보내지 않고, R 은 opk 기록에 둔 카드 ttl 과 다르면 세션을 만들지 않는다.
- 자기 자신과는 연결하지 않는다(S2 넓은 검정 7번, (제안)): I 는 카드의 `sign_pub` 또는 `dh_pub` 이 내 것이면 시작하지 않고(`self`), R 은 type 0x02 시작 정보의 보낸 이 열쇠가 내 것이면 버린다.
- opk 가 "사용됨"이 된 뒤에는 opk 비밀 열쇠를 지워도 된다. 같은 (sender_sign_pub, ek_pub) 의 다음 type 0x02 봉투는 이미 만든 세션으로 연다.

## 8. 앱 사이 메시지 (payload JSON)

공통 필드

| 필드 | 형식 | 설명 |
|---|---|---|
| `v` | 1 | 판 |
| `t` | 문자열 | 종류 |
| `id` | b64u16 | 메시지 ID(무작위). 같은 ID가 다시 오면 무시 |
| `at` | ms | 보낸 기기 시계. 표시용(만료 계산에 쓰지 않음) |
| `ttl` | 3600\|86400\|604800 | 이 메시지의 사라지는 시간(봉투 ttl과 같아야 함, 다르면 버림) |
| `ep` | 정수 ≥0 | 보낼 때의 방 시간 판(epoch) |

종류

| `t` | 추가 필드 | 받는 쪽 처리 |
|---|---|---|
| `hello` | `name`, `token`(I의 delivery_token b64u32), `ttl`은 카드의 ttl과 같아야 함, `ep`=0 | 친구·방 생성(이름, I의 열쇠, 토큰, 방 시간=ttl). 방에 "○○님과 연결됐어요" 줄. 첫 메시지는 반드시 hello여야 함(아니면 세션 버림) |
| `text` | `body`: 1~4,000글자(유니코드 코드 포인트), 앞뒤 공백 제거 뒤 비면 안 됨 | 말풍선 |
| `photo` | `blob`(b64u16), `key`(b64u32), `sha256`(b64u32, 올린 blob 바이트 전체의 해시), `size`(1~10MiB), `w`,`h`(1~4000) | blob 받기→해시 확인→복호화→저장→서버에서 삭제 |
| `delete` | `targets`: 보낸 사람 자신의 메시지 ID 1~50개 | 해당 메시지(사진 파일 포함) 즉시 삭제. 남의 메시지 ID는 무시. 화면에 흔적 없음 (제안) |
| `timer_request` | `req`(b64u16), `to`(ttl 값, 지금과 달라야 함) | 10장 |
| `timer_accept` | `req`, `to`, `ep`=새 판 | 10장 |
| `timer_decline` | `req` | 10장 |
| `timer_cancel` | `req` | 10장 |
| `screenshot` | 없음 | "○○님이 화면을 캡처했어요" 작은 줄(이 줄도 ttl 뒤 사라짐) |
| `profile` | `name` | 상대 이름 바꿈. 방에 표시 줄 없음 |

- 읽음 표시(`read`)는 v1에 없다(PLAN 0장).
- 이름 규칙: NFC 정규화, 앞뒤 공백 제거, 제어 문자·줄바꿈·방향 바꿈 문자(U+061C, U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) 제거, 1~30 코드 포인트, UTF-8 120바이트 이하.
  - 보이는 글자가 하나 이상이어야 한다 (S2 넓은 검정 6번, (제안)): 유니코드 Default_Ignorable_Code_Point·White_Space 글자와 U+3164·U+115F·U+1160·U+FFA0(한글 채움)·U+2800(점자 빈칸)**만으로** 된 이름은 빈 이름처럼 보여 사칭에 쓰이므로 받지 않는다. 이런 글자가 보이는 글자와 섞인 것(이모지의 ZWJ·변형 선택자, 페르시아어 ZWNJ 등)은 그대로 받는다.
  - 보내는 쪽(카드·`hello`·`profile`)은 정리한 값을 넣는다. 받는 쪽은 `정리(name) == name`이고 길이 규칙에 맞을 때만 받는다(아니면 그 메시지/카드를 버림) (제안). 정리 순서는 NFC → 금지 문자 제거 → 앞뒤 공백 제거 → 다시 NFC.
- 모든 종류의 봉투 ttl = 보낼 때의 방 시간. 받는 쪽은 `ttl`이 세 값 중 하나가 아니면 버린다. `ep`가 지금 방 판보다 크면(내가 아직 accept를 못 받음) 그 값으로 따라가지 않고 메시지만 받는다.

## 9. 시간·만료 규칙

- 앱 `Clock.now()` = max(기기 시계, 최고 시각). 최고 시각은 돌려준 값으로 메모리에서 매번 올리고, 1분마다·앱이 뒤로 갈 때 저장. (시계 되감기 막기) 서버 시각으로 확인됐을 때만 낮춘다(S4, (제안)).
- 서버 시계 차이 `offset = X-Contact-Now − 응답 받은 순간의 Clock.now()`(마지막 값, 왕복 시간이 2초 넘는 응답은 쓰지 않음).
- 받은 메시지 만료(내 시계 기준) = min(`server_ts − offset + ttl`, 처리한 때 + ttl).
- 보낸 메시지 만료 = 보낸 때 + ttl, 서버 응답을 받으면 min(그 값, `server_ts − offset + ttl`).
- 서버는 `expires_at`에 봉투를 지운다 → 오래 꺼져 있던 기기는 지난 메시지를 아예 받지 않는다.
- 화면은 그리기 직전에 `expires_at <= Clock.now()`인 것을 거른다. 만료 엔진은 가장 가까운 만료 시각에 타이머를 건다.
- 방 목록 링 = 그 방에서 가장 먼저 사라질 메시지의 남은 비율. 방 머리 링도 같음.

## 10. 시간 변경 상태 기계

방 상태: `ttl`(지금 시간), `ep`(판, 처음 0), `pending`(없음 | 내가 보낸 요청 | 받은 요청).

- 요청 보내기: pending이 없을 때만. `timer_request{req, to}` 보내고 pending=내 요청. 화면: "7일로 바꾸자고 요청했어요 [취소]".
- 요청 받기: pending이 없으면 pending=받은 요청("민지가 1시간으로 바꾸자고 해요 [거절][수락]").
  - **동시 요청**: 내 요청이 pending인데 상대 요청이 오면, device_id 바이트가 더 작은 쪽의 요청만 남긴다. 두 기기가 같은 규칙으로 같은 결론을 내므로 추가 메시지가 필요 없다. 진 쪽 기기는 자기 요청 줄을 지운다.
- 수락: `ep += 1`, `ttl = to`를 **수락 메시지를 보내는 순간** 적용하고 `timer_accept{req, to, ep}`를 보냄(이 봉투는 바뀐 ttl). 이후 내가 보내는 메시지부터 새 ttl.
- 수락 받기: `req`가 내 pending과 같을 때만 `ep`, `ttl` 적용. 다르면 무시.
- 거절·취소: `req`가 맞으면 pending 지움. 화면 줄도 지움(알림 줄 남기지 않음, 제안).
- 요청 줄도 메시지처럼 ttl 뒤 사라진다. 사라지면 pending도 없어진다(양쪽 모두 자기 시계로).
- 시간을 바꾸면 방 머리의 "24시간 뒤 사라져요" 글이 바뀐다. 이미 받은 메시지의 만료는 바뀌지 않는다.

## 11. 보내기·받기 처리 순서

보내기
1. payload 만들기 → ratchet 암호화 → 봉인 → **보낼 함(outbox)에 봉투 바이트 저장**(ratchet 상태와 한 트랜잭션).
2. `POST /v1/envelopes`. 성공하면 outbox에서 지우고 서버 시각으로 만료 보정.
3. 네트워크 오류·5xx·429: 같은 바이트를 다시 보냄(1, 2, 4 … 최대 60초, 메시지 만료 전까지). 다시 암호화하지 않는다.
4. 404 `unknown_recipient`: 실패로 표시("보낼 수 없어요"), 다시 보내지 않음. 507: 실패 표시.
5. 사진은 먼저 blob을 올린 뒤 photo 메시지를 1~4 순서로.

받기
1. `GET /v1/envelopes` (실시간 신호, 앱이 앞으로 올 때, 실시간 연결이 없으면 앞에 있는 동안 60초마다).
2. 봉투 ID가 "처리한 봉투" 목록에 있으면 ack만.
3. 7장 검사·복호화 → 메시지·세션 상태·처리한 봉투 ID를 **한 트랜잭션으로 저장**. `too_early`(7장 2)는 저장도 ack도 하지 않고 따로 모아 두었다가, 같은 가져오기 안에서 hello로 새 세션이 생기면 그 자리에서 다시 처리한다.
4. 모아서 `POST /v1/envelopes/ack`.
5. 사진은 저장 후 blob 받기→삭제(실패하면 다음 가져오기 때 다시).

## 12. 안전 번호

각 사람마다 `fp = SHA-256("CONTACT-v1 safety" || sign_pub || dh_pub)`. 앞 30바이트를 5바이트씩 6조각으로 나눠 각 조각을 u40으로 읽고 `mod 100000` → 5자리(앞 0 채움) 6개 = 30자리. 두 사람의 30자리를 device_id 바이트가 작은 사람 먼저 이어 붙여 60자리, 5자리씩 12묶음으로 보여 준다. 두 기기에서 같으면 중간에 끼어든 사람이 없다.

## 13. 기기 안 저장 형식

- `SecretStore` 항목(Keychain/Keystore): `id_sign`, `id_dh`, `db_key`(32), `exp_<만료 칸 번호>`(32, 칸 번호 = floor(expires_at / 3,600,000)), `first_run_marker` 짝 확인용 값.
  - 첫 실행 (S3 계획 확인, (제안)): 앱 저장소 파일 `first_run`(무작위 16바이트)과 `first_run_marker`가 같아야 한다. 파일이 없거나 다르면 SecretStore 전부와 DB·사진 폴더를 지우고 새로 시작(iOS Keychain은 앱을 지워도 남음). `db_key`가 없는데 DB가 있으면 DB를 지움. SecretStore가 "없음"이 아니라 "읽기 오류"면 아무것도 지우지 않는다.
- DB 필드 암호화: `0x01 || nonce(24, 무작위) || XChaCha20-Poly1305(key, nonce, 평문, aad = "<표>.<열>:<행 ID>")`.
  - 메시지 내용·outbox 봉투·사진 열쇠: 해당 만료 칸 열쇠 `exp_*`.
  - 이름·세션 상태·opk·토큰 등 오래 가는 값: `db_key`.
- 사진 파일(받은 것·보낸 것 모두): `0x01 || nonce(24) || XChaCha20-Poly1305(photo_key, nonce, jpeg, aad = "CONTACT-v1 blob")` — 서버 blob과 같은 형식. `photo_key`는 메시지 행에 만료 칸 열쇠로 암호화해 둔다.
- 만료 칸 열쇠는 그 칸의 마지막 시각이 지나고 그 칸의 메시지를 모두 지운 뒤 삭제. 칸 열쇠가 없는 행은 읽지 못하므로 바로 지운다(열쇠 "읽기 오류"는 없음과 구분해 지우지 않음).
  - 행에 칸 번호(`exp_bucket`)를 함께 둔다. 보낸 메시지의 만료가 서버 응답으로 줄어도(9장) 다시 암호화하지 않고 칸 번호를 그대로 둔다(만료는 줄기만 하므로 열쇠가 행보다 먼저 지워지지 않음) (S3 계획 확인, (제안)).
  - aad의 행 ID는 앱이 INSERT 전에 만든 무작위 ID다(자동 증가 번호 아님).
- 세션 상태 쓰기 (S3 계획 확인, (제안)): 한 세션의 읽기-바꾸기-쓰기(보내기·받기·건너뛴 열쇠 정리·받기 전용 돌리기)는 한 줄로 줄 세우고, 행의 판 번호 `ver`가 읽을 때와 같을 때만 쓴다. 뒤늦은 쓰기가 새 상태를 옛 상태로 덮으면 같은 mk를 다시 쓰게 되기 때문이다(6.3). 받기 전용 세션은 `receive_only_since` + 7일에 지운다(7장). 사용된 opk의 비밀 열쇠는 "사용됨" 표시와 같은 트랜잭션에서 지운다.
- 세션 상태 바이트(S2, (제안), `db_key`로 암호화해 저장):
  - ratchet: `ver(0x01) | flags(bit0 DHr, bit1 CKs, bit2 CKr) | DHs 비밀 32 | DHs 공개 32 | [DHr 32] | RK 32 | [CKs 32] | [CKr 32] | Ns u32 | Nr u32 | PN u32 | 개수 u16(≤1000) | 개수 × (dh_pub 32 | n u32 | mk 32 | 저장 시각 u64)`. 해석할 때 판·flags·길이·개수(≤1000)·중복 (dh_pub, n)·시각 부호를 검사하고 틀리면 거부. flags는 0(R의 처음: 번호 0·건너뛴 열쇠 없음), 3(I가 답을 받기 전), 7(양쪽 체인)만 받는다(S2 넓은 검정 10번).
  - 세션: `ver(0x01) | flags(bit0 시작자, bit1 prekey 대기) | AD 138 | 시작자 device_id 16 | [type 0x02 시작 정보 176] | ratchet 길이 u32 | ratchet 바이트`. AD 앞머리는 `CONTACT-v1`, 시작 정보의 보낸 이 열쇠는 AD 안의 시작자 열쇠와 같아야 한다. DB에서 읽을 때는 `restoreSession`으로 시작자 device_id = SHA-256(AD 안 시작자 sign_pub)[0:16]과 DHs 공개 열쇠 = X25519(DHs 비밀)까지 확인한다.
- DB: `journal_mode=TRUNCATE`, `secure_delete=ON`, 하루 한 번(앱이 앞에 있을 때) `VACUUM`. DB·사진 폴더는 iOS "백업 제외", Android 백업 끔.
- 저장 위치·구현 메모 (S3 개발, (제안)):
  - `<Application Support>/first_run`, `db/contact.db`, `media/`. 사진 파일 이름은 무작위 b64u 22글자이고 DB(`messages.photo_path`, `file_trash.path`)에는 **이름만** 둔다(iOS는 앱을 고칠 때마다 앱 폴더 절대 경로가 바뀜). 이 모양이 아닌 이름은 지우지도 열지도 않는다(폴더 밖 파일 보호).
  - 이미 만료된 행(`expires_at <= now`)은 저장하지 않는다. 그래서 이미 지운 지난 칸에 새 열쇠가 생기지 않는다.
  - 세션 줄 세우기 단위는 상대 기기(device_id)다. DB는 `sessions(contact_id, initiator_device_id) WHERE send_candidate = 1` 고유 색인으로 "같은 시작자의 보내기 후보 둘"을 직접 막는다. 새 세션을 넣을 때 같은 시작자의 옛 후보는 같은 트랜잭션에서 받기 전용이 된다.
  - 차단한 상대의 봉투는 세션 상태와 처리한 봉투 ID만 저장한다(메시지·추가 처리 없음, ratchet은 계속 맞춰 둠).
  - Android `flutter_secure_storage`는 `resetOnError` 를 끈다(켜면 읽기 오류 때 플러그인이 모든 값을 스스로 지움 — 위 "읽기 오류면 아무것도 지우지 않음"과 어긋남). iOS는 `first_unlock_this_device`, `synchronizable` 끔.
  - 열쇠가 없는 칸의 행 지우기는 앱 시작 때 맞추기에서 한다. 만료 타이머는 시계 변화를 놓치지 않도록 최대 1시간마다 깬다.

## 14. 제한 값 한눈에

| 항목 | 값 |
|---|---|
| ttl | 3600, 86400, 604800 |
| 봉투 body | 1~65,536바이트(봉인 후) |
| payload JSON | ≤ 20KiB (패딩 전) |
| 글 | 1~4,000 코드 포인트 |
| 이름 | 1~30 코드 포인트, ≤120바이트 |
| 사진 blob | ≤ 10MiB, 긴 변 ≤ 2,000px로 보냄(받을 때 w,h ≤ 4,000) |
| 받는 사람별 대기 | 봉투 2,000개, 봉투 body 합계 64MiB(제안), blob 200MiB |
| 가져오기 한 번 | 100개, body 합계 1MiB(제안, 첫 봉투는 예외) |
| ack 한 번 | 100개 |
| 살아 있는 초대 | 기기당 20개, 24시간 |
| QR 카드 | 30분, 1회 |
| 건너뛴 열쇠 | 1,000개, 7일 |
| 서명 시각 차이 | ±5분, nonce 11분 기억(제안) |
| 기기 미사용 삭제 | 90일 |
| delete 대상 | 1~50개 |
