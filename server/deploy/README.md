# CONTACT 서버 설치 (라즈베리파이)

이 폴더의 파일로 라즈베리파이(64비트 리눅스)에 우체통 서버를 올린다. 바깥에서는 Cloudflare Tunnel(cloudflared)로만 들어온다.

> **처음 설치는 `PI_GUIDE.md`(같은 폴더)부터.** 라즈베리파이 3B+ 와 Cloudflare(이 Pi 전용 새 터널 + 서브도메인 하나)에 맞춰, 코드를 몰라도 복사·붙여넣기로 따라 하게 쓴 안내다. 이 README 는 각 설정의 까닭과 운영 참고다.

| 파일 | 놓을 곳 |
|---|---|
| `contact-server.service` | `/etc/systemd/system/contact-server.service` |
| `config.example.json` | `/etc/contact/config.json` (root 소유, 0644) |
| `cloudflared-config.example.yml` | `/etc/cloudflared/config.yml` |
| `journald-contact.conf` | `/etc/systemd/journald.conf.d/contact.conf` (7절) |

## 0. 라즈베리파이 준비

- **Raspberry Pi OS Lite (64-bit)** 를 Raspberry Pi Imager 로 굽는다(라즈베리파이 3B 이상·메모리 1GB 이상). Imager 설정에서 SSH(공개 열쇠 방식)를 켜고 비밀번호 로그인은 쓰지 않는다. 사용자 이름은 아무것이나.
- 첫 부팅 뒤:

  ```sh
  sudo apt update && sudo apt full-upgrade -y
  sudo apt install -y unattended-upgrades      # 보안 업데이트 자동 설치
  sudo dpkg-reconfigure -plow unattended-upgrades
  uname -m                                      # aarch64 여야 함(64비트)
  ```

- 공유기에서 라즈베리파이로 들어오는 포트를 열지 않는다(포트 포워딩 없음). 바깥 접속은 Cloudflare Tunnel 이 안에서 밖으로 연결해 받는다.
- 이 기계에는 CONTACT 서버·cloudflared 말고 다른 사람이 만든 프로그램을 두지 않는다(같은 기계의 프로그램은 127.0.0.1 로 `CF-Connecting-IP` 를 꾸밀 수 있음 — 5절).

## 1. 빌드 (개발 컴퓨터에서)

```sh
cd server
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 \
  go build -ldflags "-X main.buildTime=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -o contact-server ./cmd/contact-server
```

`-X main.buildTime=…`을 넣으면 서버가 "시계가 이 시각보다 이르면 시작하지 않음"의 기준으로 쓴다(넣지 않으면 2026-12-01).

## 2. 복사

```sh
scp contact-server pi:/tmp/
ssh pi 'sudo install -m 0755 -o root -g root /tmp/contact-server /usr/local/bin/contact-server'
ssh pi 'sudo install -d -m 0755 -o root -g root /etc/contact'
scp deploy/config.example.json pi:/tmp/config.json
ssh pi 'sudo install -m 0644 -o root -g root /tmp/config.json /etc/contact/config.json'
```

- `/etc/contact/config.json`에는 비밀이 없다. root 소유 0644 이고, 서비스는 `ProtectSystem=strict`라 읽기만 한다.
- 알림(APNs/FCM) 비밀 파일은 이 파일에 두지 않는다. 경로만 적고 파일은 systemd `LoadCredential=`로 넣는다(아래 "알림 켜기" 절).

## 3. 시계 동기화 확인

라즈베리파이는 시계 칩(RTC)이 없어 부팅 직후 시계가 틀릴 수 있다. 시계가 틀리면 봉투 만료 시각이 틀리고 청소가 엉뚱하게 돈다. 서버는 시계가 빌드 시각보다 이르면 시작하지 않는다(종료 코드 1).

```sh
timedatectl                       # "System clock synchronized: yes" 인지 확인
sudo systemctl enable --now systemd-timesyncd
sudo systemctl enable systemd-time-wait-sync.service   # time-sync.target 이 실제 동기화를 기다리게
```

`systemd-time-wait-sync.service`를 켜지 않으면 서비스 파일의 `After=time-sync.target`이 동기화를 기다리지 않는다.

## 4. 서비스

```sh
sudo cp deploy/contact-server.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now contact-server
systemctl status contact-server
curl -s http://127.0.0.1:8080/healthz      # ok
```

- `DynamicUser=yes`: 고정 계정 없이 매번 임시 사용자로 돈다. 데이터는 `/var/lib/contact`(`StateDirectory=contact`, `StateDirectoryMode=0700`)에만 쓴다.
  - **실제 위치는 `/var/lib/private/contact`** 다. `DynamicUser=yes` 이면 systemd 가 진짜 폴더를 `/var/lib/private/contact` 에 만들고, `/var/lib/contact` 는 그쪽을 가리키는 바로가기(심볼릭 링크)일 뿐이다. 크기를 재거나 백업에서 뺄 때는 진짜 위치를 쓴다(9·10절).
- 로그: `journalctl -u contact-server`. 시작·종료, 오류 종류만 남는다(IP·경로·ID·내용·청소 건수 없음). 로그 보관 기간은 아래 7절.
- 보호 설정: 서비스 파일은 시스템 호출을 허용 목록(`@system-service`에서 특권·자원 조정 호출을 뺌)으로 묶고, 인터넷 주소(IPv4·IPv6)만 쓰게 한다. 나가는 IP 는 막지 않는다(알림이 Apple·Google 로 나가야 함 — 아래 "알림 켜기"). 막힌 호출은 서버를 죽이지 않고 "권한 없음"으로 돌려준다(`SystemCallErrorNumber=EPERM`). 설치 뒤 한 번 확인한다:

  ```sh
  systemd-analyze security contact-server            # 맨 아래 "Overall exposure level" 이 OK(낮은 숫자)인지
  journalctl -u contact-server -b | grep -iE 'SIGSYS|seccomp|denied|permission'   # 아무것도 없어야 함
  sudo ls -ld /var/lib/private/contact               # drwx------ (0700) — 진짜 폴더
  sudo ls -ld /var/lib/contact                       # lrwxrwxrwx ... -> private/contact (바로가기라 정상)
  ```

  무엇이 나오면 서비스를 멈추고 그 줄을 이슈로 남긴다.

### 메모리 한도

`MemoryMax=512M`, `Environment=GOMEMLIMIT=384MiB`(Go 런타임이 이 환경 변수를 직접 읽는다 — 손으로 띄울 때는 한도 없음). 정상 부하의 끝에서 쓰는 양 어림:

| 쓰는 곳 | 최악 어림 |
|---|---|
| nonce 캐시 100만 개 | ≈ 80MB |
| 동시 가져오기 32개 × ≈2.3MB | ≈ 75MB |
| 실시간 연결 2,000 × 64KiB | ≈ 128MB |
| 요청 제한 표(표마다 최대 10만 열쇠) + SQLite 캐시 + 그 밖 | 수십 MB |
| 합계 | ≈ 300MB 남짓 |

256M로는 끝에서 메모리 부족으로 죽을 수 있어 512M로 잡았다. 라즈베리파이 1GB 이상이면 충분하다.

### 웹 페이지도 함께 내보내기 (`-web-dir`, S5 — 기본 방식 B)

초대 링크 안내 페이지(`/contact/i/`)와 앱 링크 확인 파일(`/.well-known/…`)을 이 서버가 직접 내보낸다. GitHub Pages(A)를 쓰면 이 절은 건너뛴다(`web/README.md`).

```sh
# 개발 컴퓨터에서: 저장소의 web/ 폴더를 통째로 복사(폴더 배치를 바꾸지 않는다).
scp -r web pi:/tmp/contact-web
ssh pi 'sudo rm -rf /usr/local/share/contact-web && sudo cp -r /tmp/contact-web /usr/local/share/contact-web && sudo chown -R root:root /usr/local/share/contact-web && sudo chmod -R a+rX,go-w /usr/local/share/contact-web'
```

그다음 `/etc/contact/config.json`에 한 줄을 넣고 서비스를 다시 켠다.

```json
  "web_dir": "/usr/local/share/contact-web",
```

```sh
sudo systemctl restart contact-server
curl -sI http://127.0.0.1:8080/contact/i/ | head -3      # 200, content-type: text/html
curl -s  http://127.0.0.1:8080/.well-known/assetlinks.json
```

- 폴더가 없거나 폴더가 아니면 서버가 시작하지 않는다(종료 코드 2). 비워 두면(기본) 꺼짐 — 그 밖 경로는 모두 JSON 404.
- `/contact/…`와 `/.well-known/…`만 파일을 찾는다. `/v1`·`/healthz`는 같은 이름 파일이 있어도 API 그대로.
- GET·HEAD만, 폴더 목록·리디렉트 없음, 숨김 파일(`.well-known` 제외)·퍼센트 인코딩 경로·마지막 항목이 심볼릭 링크인 경로는 404, 폴더 밖으로는 나갈 수 없음(`os.Root`, 폴더 안을 가리키는 중간 폴더 링크는 따라가므로 웹 폴더에 링크를 두지 않는다), HTML에는 CSP 헤더. 접속 로그는 남기지 않는다.
- 서비스는 `ProtectSystem=strict`라 이 폴더를 읽기만 한다(쓰기 필요 없음).
- 앱 빌드는 `CONTACT_WEB_BASE`를 비워 둔다(= `<서버 주소>/contact`). iOS는 `app/ios/Flutter/ContactLinks.xcconfig`의 `CONTACT_LINK_HOST`를 서버 호스트로(`docs/USER_TODO.md` 2.2절). 진짜 지원 메일·Team ID 는 이 복사본에서만 바꾼다(`PI_GUIDE.md` 6절 — 공개 저장소에는 자리표시자).

### 알림 켜기 (APNs·FCM, S10a — 선택)

알림 설정이 하나도 없으면 알림은 꺼져 있다(앱은 열 때·실시간 연결로 메시지를 받는다). 켜려면 Apple Push 키(.p8)와 Firebase 서비스 계정 JSON 이 필요하다(`docs/USER_TODO.md` 2.1절 Apple·3.1절 Firebase — iPhone 먼저이므로 처음에는 APNs 만 켜도 된다). 두 파일은 **비밀번호와 같다**: 저장소·메신저에 올리지 않는다.

1. 비밀 파일을 root 만 읽을 수 있게 둔다.

   ```sh
   sudo install -d -m 0700 /etc/contact/secrets
   sudo install -m 0600 -o root -g root AuthKey_XXXXXXXXXX.p8 /etc/contact/secrets/apns.p8
   sudo install -m 0600 -o root -g root service-account.json /etc/contact/secrets/fcm.json
   ```

2. 서비스에 넣는다(drop-in). `sudo systemctl edit contact-server` 로 열리는 편집기에 아래를 적고 저장한다.

   ```ini
   [Service]
   LoadCredential=apns.p8:/etc/contact/secrets/apns.p8
   LoadCredential=fcm.json:/etc/contact/secrets/fcm.json
   ```

   서비스는 `DynamicUser=yes`(매번 임시 사용자)라 root 소유 0600 파일을 직접 읽지 못한다. `LoadCredential`은 systemd 가 파일을 그 서비스만 읽을 수 있는 폴더(`$CREDENTIALS_DIRECTORY`)에 복사해 준다. 쓰지 않는 쪽(예: Android 만)은 그 줄을 빼고 config 에서도 그 값을 비운다. 서비스 파일 본문에는 이 줄을 넣지 않는다(없는 파일을 적으면 서비스가 아예 시작하지 않음).

3. `/etc/contact/config.json` 에 값을 넣는다(경로는 꼭 `${CREDENTIALS_DIRECTORY}` 로 시작 — 서버가 이 글자만 그 폴더로 바꾼다).

   ```json
     "apns_key_path": "${CREDENTIALS_DIRECTORY}/apns.p8",
     "apns_key_id": "XXXXXXXXXX",
     "apns_team_id": "YYYYYYYYYY",
     "apns_topic": "app.mie.connect",
     "fcm_credentials_path": "${CREDENTIALS_DIRECTORY}/fcm.json",
   ```

   - APNs 네 값은 **모두 넣거나 모두 비운다**(일부만 있으면 시작하지 않음, 종료 코드 2 — 빠진 필드 이름을 알려 줌). Key ID·Team ID 는 영문 대문자·숫자 10자.
   - FCM 은 `fcm_credentials_path` 하나면 된다. `fcm_project_id` 를 넣으면 JSON 의 `project_id` 와 같아야 한다.
   - 비밀 파일은 일반 파일·64KiB 이하·다른 사용자 권한 없음이어야 한다(아니면 시작하지 않음). 서버는 시작할 때 한 번 읽는다: 파일을 바꾸면 `sudo systemctl restart contact-server`.
   - 서비스 계정 JSON 의 `token_uri` 는 `https://oauth2.googleapis.com/token` 이어야 한다(서버는 그 값을 따라가지 않고 고정 주소를 쓴다).

4. 다시 시작하고 확인한다.

   ```sh
   sudo systemctl daemon-reload
   sudo systemctl restart contact-server
   journalctl -u contact-server -b | grep '알림:'     # "알림: APNs 켬, FCM 켬"
   ```

- 서버가 나가는 곳은 코드에 박힌 `api.push.apple.com`(개발 빌드 앱은 `api.sandbox.push.apple.com`)·`fcm.googleapis.com`·`oauth2.googleapis.com` 뿐이다. 알림에는 내용·보낸 사람·ID 가 없다(PROTOCOL 3.5).
- 서버는 프록시 환경 변수(`HTTPS_PROXY` 등)를 **쓰지 않는다**(나가는 곳을 코드 상수로 못 박아 환경 변수로도 바꾸지 못하게). 라즈베리파이가 인터넷에 직접 나갈 수 있어야 한다. 프록시로만 나갈 수 있는 망에서는 로그에 `apns_connect_failed`·`oauth_connect_failed` 만 남고 알림이 가지 않는다.
- 로그 "알림 보내기 실패 종류=…": 종류 낱말(`apns_unregistered`·`fcm_rejected`·`oauth_failed`·`apns_timeout` 등)과 상태 코드·이유 낱말만 남는다(토큰·ID 없음, 같은 종류는 1분에 한 번). `oauth_failed`·`apns_rejected 상태=403` 이 계속 나오면 키·ID 값을 다시 확인한다. 인증 오류가 나면 서버는 그쪽 알림을 잠시(1분부터, 이어지면 최대 20분) 쉰다 — 그동안 `apns_auth_paused`·`fcm_auth_paused` 가 남는다. `queue_full` 은 Apple·Google 이 느려 대기열이 넘쳐 알림을 버렸다는 뜻이다.
- **알림을 쓰지 않으면** 나가는 연결을 다시 막아도 된다: `sudo systemctl edit contact-server` 에

  ```ini
  [Service]
  IPAddressAllow=localhost
  IPAddressDeny=any
  ```

  (cloudflared 가 같은 기계에 있을 때. 알림을 켜면 이 두 줄을 지운다.)

## 5. Cloudflare Tunnel

```sh
cloudflared tunnel login
cloudflared tunnel create contact
# deploy/cloudflared-config.example.yml 을 /etc/cloudflared/config.yml 로 복사하고 <TUNNEL_ID>·호스트 이름을 바꾼다.
cloudflared tunnel route dns contact contact.example.com   # 이미 있는 기록이면 실패한다 — --overwrite-dns 는 쓰지 않는다(다른 기기의 서브도메인 보호, PI_GUIDE 8절)
# tunnel create 가 홈 폴더에 만든 터널 열쇠 파일을 설정이 가리키는 곳으로 옮긴다(root 만 읽게).
sudo mkdir -p /etc/cloudflared
sudo install -m 0600 -o root -g root ~/.cloudflared/<TUNNEL_ID>.json /etc/cloudflared/<TUNNEL_ID>.json
rm ~/.cloudflared/<TUNNEL_ID>.json
sudo cloudflared service install
```

- **열쇠 파일 두 개는 비밀번호와 같다.** `cloudflared tunnel login` 은 계정 인증서 `~/.cloudflared/cert.pem`(이 도메인의 터널·DNS 를 만들고 지울 수 있음)을, `tunnel create` 는 터널 열쇠 `~/.cloudflared/<TUNNEL_ID>.json` 을 만든다. 터널 열쇠는 위처럼 `/etc/cloudflared/`(0600 root)로 옮긴다. `cert.pem` 은 터널을 새로 만들거나 DNS 를 바꿀 때만 필요하므로, 설치가 끝나면 비밀번호 관리자 같은 안전한 곳으로 옮기고 Pi 에서 지운다(`rm ~/.cloudflared/cert.pem`). 홈 폴더를 통째로 복사·백업하지 않는다.

- cloudflared 는 `http://127.0.0.1:8080`(서버 설정 `addr`과 같은 주소)으로 넘긴다.
- Cloudflare 대시보드에서 이 호스트의 **브라우저 무결성 검사·"Under Attack" 모드를 끈다**(Configuration Rules 로 이 호스트만 — 앱 요청에 HTML 확인 페이지가 끼어들면 앱이 연결 실패로 봄). **Bot Fight Mode** 는 도메인 전체 설정이라 호스트 하나만 끌 수 없다 — 확인하는 법과 고를 길은 `PI_GUIDE.md` 8.3절(`docs/USER_TODO.md` 1.1절 23번). 캐시는 서버가 `Cache-Control: no-store` 를 보내므로 따로 설정하지 않아도 된다. Cloudflare 가 접속 IP·시각을 본다는 점은 `docs/THREAT_MODEL.md` 3절.
- cloudflared 로그 수준은 `info`(예시 파일). `debug` 로 바꾸면 요청마다 접속자 IP 가 남으므로 쓰지 않는다.
- **`trust_cf_header: true`를 꼭 켠다.** 꺼져 있으면 모든 요청이 cloudflared 의 주소 127.0.0.1 하나로 보여, IP별 요청 제한이 사실상 서버 전체 제한이 된다(한 사람이 모두를 막을 수 있음).
- `trust_cf_header`는 `addr`이 루프백(127.0.0.1·::1·localhost)일 때만 켜진다(아니면 시작하지 않음, 종료 코드 2).
- 주의: 루프백이라도 **같은 기계의 다른 프로그램**은 127.0.0.1:8080 에 바로 붙어 `CF-Connecting-IP`를 마음대로 적을 수 있다. 이 기계에 남이 만든 프로그램·다른 사용자를 두지 않는다.

## 6. 운영 안내

- **IPv6 이동통신망**: 통신사가 한 IPv6 /48 묶음을 많은 가입자에게 나눠 주는 일이 있다. 기기 등록에 429(`rate_limited`)가 잦으면 `rate_devices_per_hour_48`(기본 30)을 올린다. 사진이 자주 막히면 `rate_blob_bytes_per_hour_48`(기본 1GiB)도 본다.
- **실시간 연결 IP 한도**(`max_ws_per_ip`, IP(/64)당 기본 50): 앱이 열려 있는 동안 기기마다 실시간 연결을 1~2개 연다. 열린 연결은 요청 동시 처리 수(`max_concurrent_per_ip`)와 따로 세므로, 많은 사람이 공인 IP 하나를 나눠 쓰는 곳(이동통신 CGNAT·회사·학교)에서도 가져오기·보내기는 막히지 않는다. 그런 곳에서 실시간 연결 429가 잦으면 이 값을 올린다(연결이 없어도 앱은 앞에 있는 동안 60초마다 가져오고 알림도 받는다).
- **서명 실패 한도**(`rate_auth_failures_per_minute`, IP(/64)당 기본 60회/분): 틀린 서명·없는 기기·재전송(401)만 센다. 다 쓰면 그 IP 의 서명 요청은 DB 를 보기 전에 429 를 받는다. 정상 앱은 거의 실패하지 않으므로, 한 회선 뒤에 앱이 아주 많은 곳(회사 NAT 등)에서 429 가 잦을 때만 올린다. 시계가 틀린 앱(`clock_skew`)은 세지 않는다.
- **로그 "nonce 캐시 넘침 버린수=N"**: 재전송 방지용 기억(최대 100만 개)이 넘쳐 11분이 되기 전에 지운 기록이 있다는 뜻이다(10분에 한 번까지 찍힘). 정상 부하에서는 나오지 않는다. 계속 나오면 아주 많은 기기가 한도까지 요청하고 있다는 뜻이니 원인을 살핀다(받아들인 한계, PROTOCOL 4.2).
- **로그 "배달 대기열이 꽉 차 버린 알림"**: 새 봉투 즉시 알림 일부를 버렸다. 앱은 열 때·실시간 연결 때 가져오므로 메시지는 잃지 않는다.
- **로그 "blob 폴더에 서버가 만들지 않은 항목이 있음"**: `blobs` 폴더에 서버가 만들지 않은 이름이 있다. 서버는 건드리지 않는다. 손으로 넣은 것이면 지운다.
- 시계: `timedatectl`로 동기화를 가끔 확인한다.
- 백업: 10절.

## 7. 로그 보관 (S12 — "흔적 없음" 약속)

서버 로그에는 IP·경로·ID·내용이 없지만 줄마다 시각이 붙는다. 오류 줄(예: 알림 발송 실패)은 "그 무렵 무언가 오갔다"는 흔적이 될 수 있으므로, 로그를 **가장 긴 방 시간(7일)** 보다 오래 두지 않는다(하루 정도 넘는 것은 받아들인 한계).

```sh
sudo mkdir -p /etc/systemd/journald.conf.d
sudo install -m 0644 -o root -g root deploy/journald-contact.conf /etc/systemd/journald.conf.d/contact.conf
sudo systemctl restart systemd-journald
journalctl --disk-usage
```

- 설정 두 줄이 **모두** 필요하다. `MaxRetentionSec=7day` 는 "다 쓴(넘겨진) 로그 파일"만 지운다. 지금 쓰고 있는 파일은 `MaxFileSec`(기본 **1달**)이나 크기 한도에 닿아야 넘겨지는데, 요청마다 줄을 남기지 않는 조용한 서버에서는 크기로 넘겨질 일이 거의 없다. 그래서 `MaxFileSec=1day` 로 하루마다 새 파일로 넘겨야 오래된 줄이 실제로 지워진다. `journalctl --vacuum-time=7d` 도 같은 규칙(넘겨진 파일만)이다.
- 이 설정은 기계 전체 로그에 적용된다(라즈베리파이를 이 서버 전용으로 쓰는 것을 전제로 함).
- **다른 로그 저장소가 없는지 확인한다.** rsyslog 같은 프로그램이 깔려 있으면 같은 줄이 `/var/log/syslog`·`/var/log/daemon.log` 에 따로 복사돼 logrotate 설정(보통 몇 주) 동안 남는다:

  ```sh
  systemctl is-active rsyslog syslog-ng 2>/dev/null   # 모두 inactive(또는 없음)여야 함
  ls /var/log/syslog /var/log/daemon.log /var/log/messages 2>/dev/null   # 아무것도 없어야 함
  ```

  active 이면 `sudo apt purge rsyslog`(또는 syslog-ng)로 지우고 남은 파일(`/var/log/syslog*`·`daemon.log*`·`messages*`)도 지운다. 지울 수 없으면 그 logrotate 설정을 매일 넘기고 7개만 남기게 바꾼다(`daily`·`rotate 7`).
- 며칠 뒤 지켜지는지 확인한다(가장 오래된 줄이 8일 안이어야 함):

  ```sh
  journalctl --header | grep -iE 'head timestamp'    # 파일마다 첫 줄 시각 — 가장 오래된 것이 8일 이내
  journalctl -o short-iso | sed -n 2p                  # 가장 오래된 한 줄의 시각
  ```

## 8. 업데이트·되돌리기

새 판을 올릴 때(개발 컴퓨터에서 1절대로 빌드한 뒤):

```sh
scp contact-server pi:/tmp/contact-server.new
ssh pi 'sudo cp -p /usr/local/bin/contact-server /usr/local/bin/contact-server.prev'     # 바로 앞 판 한 개만 남김
ssh pi 'sudo install -m 0755 -o root -g root /tmp/contact-server.new /usr/local/bin/contact-server && rm /tmp/contact-server.new'
ssh pi 'sudo systemctl restart contact-server && sleep 2 && systemctl is-active contact-server && curl -s http://127.0.0.1:8080/healthz'
```

- 다시 켜는 몇 초 동안 앱은 연결 실패로 보고 스스로 다시 시도한다(메시지는 앱의 보낼 목록에 남음). 재시작 직후 5분 동안의 재전송 틈은 `docs/THREAT_MODEL.md` 3절.
- **되돌리기**: 새 판이 시작하지 않거나 이상하면

  ```sh
  ssh pi 'sudo install -m 0755 -o root -g root /usr/local/bin/contact-server.prev /usr/local/bin/contact-server && sudo systemctl restart contact-server'
  ```

  DB 구조를 바꾼 판(서버가 DB 를 새 판으로 올림)에서 옛 판으로 되돌리면 시작하지 않을 수 있다 — 그 판의 출시 노트를 먼저 본다. 그때 가장 안전한 길은 새 판을 고쳐 다시 올리는 것이다(DB 를 지우면 아직 안 받은 메시지가 사라지고, 모든 기기가 다음 요청에서 자동으로 다시 등록된다).
- 웹 페이지(`web/`)를 바꿨으면 4절 "웹 페이지도 함께 내보내기"의 복사 명령을 다시 한다. 설정(`config.json`)을 바꿨으면 `sudo systemctl restart contact-server`.
- 운영체제 업데이트는 0절의 unattended-upgrades 가 한다. 커널 업데이트 뒤에는 가끔 `sudo reboot`(서비스는 자동으로 다시 켜짐, 시계 동기화를 기다림 — 3절).

## 9. 디스크가 가득 찼을 때

- 서버는 DB + WAL + 사진 파일 합계가 `disk_limit_bytes`(기본 8GiB)를 넘으면 새 봉투·사진을 507 `server_full` 로 거절한다(기존 것은 만료 때 지워지며 공간이 돌아옴). 앱은 "보내지 못했어요"를 보인다.
- 확인:

  ```sh
  df -h /var/lib/private/contact
  sudo du -sh /var/lib/private/contact /var/lib/private/contact/blobs   # 진짜 위치(4절) — /var/lib/contact 는 바로가기라 0 으로 나옴
  journalctl --disk-usage
  ```

- SD 카드 자체가 가득 차면(다른 파일·로그 때문) SQLite 가 쓰지 못해 500 이 난다. 먼저 `sudo journalctl --vacuum-time=7d`, `sudo apt clean` 으로 공간을 만든다. **`/var/lib/private/contact`(= `/var/lib/contact`) 안의 파일을 손으로 지우지 않는다**(DB 와 사진 파일이 어긋나면 서버가 시작할 때 정리하지만, DB 파일을 지우면 아직 안 받은 메시지가 모두 사라진다).
- `disk_limit_bytes` 는 SD 카드 빈 공간의 절반쯤으로 둔다(SQLite 가 정리할 때 잠깐 더 쓴다).

## 10. 백업 원칙 ("흔적 없음" 약속)

- **DB 와 사진 폴더(진짜 위치 `/var/lib/private/contact`, 바로가기 `/var/lib/contact`)는 백업하지 않는다.** 서버는 시간이 지나면 지워지는 암호문만 갖고 있고, 백업본이 있으면 정한 시간이 지나도 남아 약속이 깨진다. 서버를 잃으면 아직 안 받은 메시지만 사라지고, 앱들은 새 서버에 자동으로 다시 등록된다.
- **SD 카드 통째 이미지 백업(dd, Imager 백업 등)을 하지 않는다** — 위 폴더가 함께 들어간다. 꼭 해야 하면 서버를 멈추고 **`/var/lib/private/contact`** 를 뺀다(바로가기 `/var/lib/contact` 만 빼면 많은 백업 도구가 바로가기만 빼고 진짜 DB·사진은 넣는다).
- 백업해도 되는 것: `/etc/contact/config.json`(비밀 없음), `/etc/cloudflared/config.yml`. **비밀**(`/etc/contact/secrets/*` 알림 키, `/etc/cloudflared/<TUNNEL_ID>.json` 터널 열쇠, 5절에서 옮겨 둔 Cloudflare 계정 인증서 `cert.pem`)은 비밀번호 관리자 같은 안전한 곳에만 두고 저장소·메신저에 올리지 않는다.
- 라즈베리파이를 버리거나 넘길 때는 SD 카드를 새로 굽는다(지운 블록에 암호문 조각이 남을 수 있지만 서버에는 애초에 열쇠가 없다).
