# 라즈베리파이 3B+ 에 CONNECT 서버 올리기 — 따라 하기 안내

코드를 몰라도 위에서부터 차례로 따라 하면 되도록 썼다. 명령은 **한 줄씩 복사해 붙여 넣고**, 바로 위의 설명 한 줄로 무엇을 하는지 확인한다.
더 자세한 까닭(보안 설정·로그·알림 등)은 같은 폴더의 `README.md` 에 있다. 이 안내는 그 README 를 라즈베리파이 3B+ 와 Cloudflare 에 맞춰 순서대로 풀어 쓴 것이다.

**저장소는 공개다.** 이 안내에 나오는 `<…>` 는 모두 자리표시자다. 진짜 값(도메인, 서브도메인, 메일 주소, Apple Team ID, 비밀번호)은 **명령을 붙여 넣을 때만** 내 값으로 바꾸고, 저장소·이슈·PR·메신저에는 적지 않는다.

| 자리표시자 | 뜻 | 예(가짜) |
|---|---|---|
| `<서버 주소>` | 이 앱 전용으로 새로 정한 서브도메인 전체 | `connect.example.com` |
| `<pi>` | 라즈베리파이 사용자 이름 | `mie` |
| `<지원 메일>` | 지원·신고 메일 주소(MIE/DAY 공개 연락 주소를 쓰기로 함) | `hello@example.com` |
| `<Apple Team ID>` | Apple 개발자 팀 ID(10자) | `ABCDE12345` |
| `<TUNNEL_ID>` | 8절에서 Cloudflare 가 알려 주는 터널 번호 | `1a2b3c4d-…` |

사용자 결정(2026-12-22): 서버는 **라즈베리파이 3B+**(Firebase·Supabase 와 비교한 뒤 정함). 이 3B+ 는 다른 서버들과 **다른 기기**다. 도메인은 Cloudflare 에 있고, 다른 서브도메인들은 다른 기기에서 각자의 터널로 돌고 있다. 그래서 이 앱은 **새 터널 하나 + 새 서브도메인 하나**만 만들고, 이미 있는 터널·DNS 기록은 **절대 건드리지 않는다**(8절).

---

## 1. 먼저 알아 둘 것 (확인한 사실)

### 1.1 64비트 OS 를 쓴다
- 라즈베리파이 3B+ 의 CPU(BCM2837B0, Cortex-A53)는 64비트(ARMv8)다. Raspberry Pi 공식 64비트 OS 는 3B·3B+·3A+·4·400·5·Zero 2 W 를 지원한다 → **Raspberry Pi OS Lite (64-bit)** 를 고른다.
- 서버 프로그램은 `GOOS=linux GOARCH=arm64`(64비트)로 만든다. CI 도 매번 같은 대상으로 빌드해 본다(`.github/workflows/ci.yaml` 의 "라즈베리파이용 빌드 (linux/arm64)") → 따로 더할 빌드는 없다.
- 32비트 OS 를 굽으면 이 프로그램이 돌지 않는다(`cannot execute binary file`). 4절의 `uname -m` 이 `aarch64` 인지 꼭 확인한다.

### 1.2 메모리 1GB 로 충분한가 — 충분하다
3B+ 의 메모리는 1GB 이고, 화면용으로 조금 떼어 가서 실제로는 약 0.9GB 를 쓴다.

| 쓰는 것 | 어림 |
|---|---|
| Raspberry Pi OS Lite(화면 없음)가 켜져만 있을 때 | 약 100MB 안팎 |
| cloudflared(Cloudflare 터널) | 약 30~60MB |
| CONNECT 서버 — 사람이 적을 때(지금 규모) | 수십 MB |
| CONNECT 서버 — **최악의 한도**(README "메모리 한도": 재전송 기억 100만 개 ≈80MB, 동시 가져오기 32개 ≈75MB, 실시간 연결 2,000개 ≈128MB, 그 밖 수십 MB) | ≈300MB 남짓, 서비스가 **512MB 를 넘지 못하게** 묶임(`MemoryMax=512M`, `GOMEMLIMIT=384MiB`) |
| 합계(최악) | 약 700MB → 0.9GB 안에 들어감 |

- 사진은 메모리에 통째로 올리지 않고 디스크 파일로 받는다. 한 사람에게 쌓이는 사진은 200MB, 글 봉투는 64MiB 까지다(서버 한도).
- DB 는 SQLite 파일 하나(따로 DB 프로그램 없음), Go 프로그램은 파일 하나라 무겁지 않다.
- **한계**: 동시에 실시간 연결 2,000개(`max_ws_total`)가 서버 한도다. 3B+ 의 CPU·유선 랜(USB 2.0 을 나눠 써 약 300Mbps)으로는 친구·가족 규모부터 수백 명 규모까지가 알맞다. 사람이 아주 많아지면 더 큰 기기(라즈베리파이 4·5)로 옮긴다(옮기는 법은 11절과 같고, 메시지 백업은 하지 않는다).
- 이 Pi 에는 CONNECT 서버와 cloudflared 말고 다른 프로그램을 두지 않는다(메모리 여유와 보안 — README 5절).

### 1.3 SD 카드 수명과 백업
- SD 카드는 자주 쓰면 닳는다. **USB SSD 가 있으면 SSD 에 OS 를 굽는 것을 권한다**(3B+ 는 처음부터 USB 부팅이 된다 — 2절). 없으면 좋은 SD 카드(32GB, "A1"/"A2" 표시)를 쓴다.
- 3B+ 는 USB 포트 전기가 넉넉하지 않다. SSD 가 인식이 안 되거나 자꾸 끊기면 전원 달린 USB 허브를 쓰거나 SD 카드로 간다. 전원 어댑터는 공식 5V 2.5A 를 쓴다.
- **메시지 백업은 하지 않는다**(약속: 정한 시간이 지나면 어디에도 흔적이 없어야 함). SSD·SD 카드 통째 백업(이미지 뜨기)도 하지 않는다(README 10절). 카드가 망가지면 새로 굽고 이 안내를 다시 따라 하면 된다 — 아직 안 받은 메시지만 사라지고, 앱들은 새 서버에 자동으로 다시 등록된다.

---

## 2. OS 굽기 (내 Mac 에서)

준비물: 라즈베리파이 3B+, 전원 어댑터(5V 2.5A), microSD 카드(32GB 권장) 또는 USB SSD, 카드 리더, 랜선(권장 — Wi-Fi 보다 끊김이 적음).

1. https://www.raspberrypi.com/software/ 에서 **Raspberry Pi Imager** 를 받아 설치한다.
2. Imager 에서 차례로 고른다.
   - 장치(Device): **Raspberry Pi 3**
   - OS: **Raspberry Pi OS (other) → Raspberry Pi OS Lite (64-bit)** — 이름에 "Lite" 와 "64-bit" 가 둘 다 있어야 한다.
   - 저장 장치: SD 카드(또는 USB SSD).
3. "설정 편집(OS customisation)" 이 나오면 넣는다.
   - 호스트 이름: `connect-pi` (같은 집 망의 다른 기기와 겹치지 않는 이름)
   - 사용자 이름 `<pi>` 와 비밀번호(비밀번호 관리자에 보관)
   - Wi-Fi: 랜선을 쓰면 비워 둔다.
   - 지역: 시간대 `Asia/Seoul`
   - 서비스: **SSH 켜기 → "공개 키 인증만 허용"(Allow public-key authentication only)**. 아래 3절 1번에서 만든 공개 키를 붙여 넣는다(먼저 3절 1번을 하고 돌아와도 된다).
4. 굽기(Write) → 끝나면 카드를 Pi 에 꽂고, 랜선·전원을 연결한다. 2~3분 기다린다.

USB SSD 로 부팅할 때: SD 카드를 빼고 SSD 만 꽂은 채 전원을 넣는다(3B+ 는 SD 카드가 없으면 USB 에서 찾는다). 처음 부팅이 몇십 초 더 걸릴 수 있다.

## 3. 내 Mac 에서 Pi 로 들어가기 (SSH)

Mac 의 "터미널" 앱에서 한다.

1. 내 Mac 의 열쇠(SSH 키)가 없으면 만든다. 이미 있으면(`ls ~/.ssh/id_ed25519.pub` 가 보이면) 건너뛴다.

   ```sh
   # 내 Mac 용 SSH 열쇠를 만든다(엔터 세 번이면 됨, 암호를 넣으면 더 안전).
   ssh-keygen -t ed25519
   # 2절 3번에 붙여 넣을 "공개 키" 를 보여 준다(이 줄은 남에게 보여도 되는 값).
   cat ~/.ssh/id_ed25519.pub
   ```

2. 짧은 이름 `pi` 로 들어갈 수 있게 적어 둔다(아래 명령들은 모두 `ssh pi` 를 쓴다).

   ```sh
   # ~/.ssh/config 끝에 "pi = connect-pi.local 의 <pi> 사용자" 를 적는다. <pi> 를 내 사용자 이름으로 바꾼다.
   printf '\nHost pi\n  HostName connect-pi.local\n  User <pi>\n' >> ~/.ssh/config
   # 들어가 본다. 처음에는 "yes" 를 물으면 yes 를 친다. 프롬프트가 <pi>@connect-pi 로 바뀌면 성공.
   ssh pi
   ```

   `connect-pi.local` 을 못 찾으면: 공유기 관리 화면에서 `connect-pi` 의 IP(예: 192.168.0.23)를 보고 `HostName` 을 그 IP 로 바꾼다. 공유기에서 이 Pi 에 **고정 IP(DHCP 예약)** 를 걸어 두면 편하다. 공유기에 **포트 포워딩은 하지 않는다**(바깥 접속은 Cloudflare 터널만).

이 뒤부터 `pi$` 로 시작하는 상자는 **Pi 안에서**(`ssh pi` 로 들어간 창), `mac$` 은 **내 Mac 에서** 친다(`pi$`·`mac$` 글자는 치지 않는다).

## 4. Pi 기본 설정

```sh
# pi$ 64비트인지 확인한다. "aarch64" 가 나와야 한다(아니면 2절에서 64-bit 를 다시 굽는다).
uname -m
# pi$ 모든 프로그램을 최신으로 올린다(몇 분 걸림).
sudo apt update && sudo apt full-upgrade -y
# pi$ 보안 업데이트를 자동으로 설치하게 한다.
sudo apt install -y unattended-upgrades
# pi$ 자동 보안 업데이트를 켠다(파란 창이 나오면 "Yes").
sudo dpkg-reconfigure -plow unattended-upgrades
# pi$ 인터넷 시계 맞추기를 켠다(Pi 에는 시계 전지가 없어 부팅 때 시계가 틀릴 수 있음).
sudo systemctl enable --now systemd-timesyncd
# pi$ 부팅할 때 시계가 맞을 때까지 서버가 기다리게 한다.
sudo systemctl enable systemd-time-wait-sync.service
# pi$ "System clock synchronized: yes" 가 보이는지 확인한다.
timedatectl
```

로그 보관 7일("흔적 없음" 약속 — README 7절):

```sh
# pi$ 로그 설정 폴더를 만든다.
sudo mkdir -p /etc/systemd/journald.conf.d
# pi$ 로그를 7일만 두고 하루마다 새 파일로 넘기는 설정을 넣는다(저장소의 deploy/journald-contact.conf 와 같은 내용).
printf '[Journal]\nMaxRetentionSec=7day\nMaxFileSec=1day\n' | sudo tee /etc/systemd/journald.conf.d/contact.conf
# pi$ 로그 프로그램을 다시 켜서 설정을 읽힌다.
sudo systemctl restart systemd-journald
# pi$ 로그를 따로 베껴 두는 프로그램(rsyslog)이 없는지 본다. "inactive" 또는 아무것도 안 나와야 한다.
systemctl is-active rsyslog syslog-ng 2>/dev/null
```

마지막 줄이 `active` 면 `sudo apt purge -y rsyslog` 로 지우고 `sudo rm -f /var/log/syslog* /var/log/daemon.log* /var/log/messages*` 로 남은 파일도 지운다.

## 5. 서버 프로그램 만들기 (내 Mac 에서) 와 올리기

Pi 3B+ 에서 직접 만들면 메모리가 모자라 매우 느리거나 실패할 수 있어 **Mac 에서 만들어 복사**한다.

1. https://go.dev/dl/ 에서 macOS 용 Go 설치 파일(.pkg)을 받아 설치한다(한 번만). 저장소가 정한 판(go1.27.5)은 처음 빌드할 때 Go 가 알아서 받아 쓴다.
2. 만들고 올린다.

```sh
# mac$ 저장소를 받는다(처음 한 번만. 이미 있으면 그 폴더에서 git pull).
git clone https://github.com/mie-geung/CONTACT.git ~/CONTACT
# mac$ 서버 폴더로 간다.
cd ~/CONTACT/server
# mac$ 라즈베리파이(64비트 리눅스)용 서버 프로그램 파일 하나를 만든다. 만든 시각을 함께 넣는다(시계 검사 기준).
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -ldflags "-X main.buildTime=$(date -u +%Y-%m-%dT%H:%M:%SZ)" -o contact-server ./cmd/contact-server
# mac$ 만든 파일과 설정 예시·서비스 파일을 Pi 의 임시 폴더로 보낸다.
scp contact-server deploy/config.example.json deploy/contact-server.service pi:/tmp/
```

```sh
# pi$ 서버 프로그램을 제자리(/usr/local/bin)에 root 소유로 놓는다.
sudo install -m 0755 -o root -g root /tmp/contact-server /usr/local/bin/contact-server
# pi$ 설정 폴더를 만든다.
sudo install -d -m 0755 -o root -g root /etc/contact
# pi$ 설정 파일을 놓는다(비밀 없음 — 서브도메인도 들어가지 않는다).
sudo install -m 0644 -o root -g root /tmp/config.example.json /etc/contact/config.json
# pi$ 서비스 파일을 놓는다(자동 시작·보호 설정이 들어 있음).
sudo install -m 0644 -o root -g root /tmp/contact-server.service /etc/systemd/system/contact-server.service
# pi$ 임시 파일을 지운다.
rm /tmp/contact-server /tmp/config.example.json /tmp/contact-server.service
```

SD 카드가 32GB 보다 작으면 `config.json` 의 `"disk_limit_bytes"`(기본 8GiB)를 빈 공간의 절반쯤으로 줄인다(README 9절). 예: 16GB 카드면 4GiB = `4294967296`.

```sh
# pi$ (16GB 카드일 때만) 디스크 한도를 4GiB 로 줄인다.
sudo sed -i 's/"disk_limit_bytes": 8589934592/"disk_limit_bytes": 4294967296/' /etc/contact/config.json
```

## 6. 웹 페이지 올리기와 진짜 값 채우기 (호스팅 B)

초대 안내 페이지(`/contact/i/`), 처리방침·지원 페이지, 앱 링크 확인 파일(`/.well-known/…`)을 **같은 서브도메인에서 이 서버가 함께 내보낸다**(호스팅 B — `docs/USER_TODO.md` 의 (제안)). 진짜 메일 주소·Team ID 는 **Pi 에 복사한 웹 파일에만** 넣는다(공개 저장소에는 자리표시자 그대로).

```sh
# mac$ 저장소의 web 폴더를 통째로 Pi 로 보낸다(폴더 배치를 바꾸지 않는다).
cd ~/CONTACT && scp -r web pi:/tmp/contact-web
```

```sh
# pi$ 웹 파일을 제자리(/usr/local/share/contact-web)에 놓는다(옛것이 있으면 바꿈).
sudo rm -rf /usr/local/share/contact-web && sudo cp -r /tmp/contact-web /usr/local/share/contact-web && rm -rf /tmp/contact-web
# pi$ 처리방침·지원 페이지의 자리표시자 메일을 진짜 지원 메일로 바꾼다. <지원 메일> 을 바꿔서 붙여 넣는다.
sudo sed -i 's/support@example\.com/<지원 메일>/g' /usr/local/share/contact-web/contact/privacy.html /usr/local/share/contact-web/contact/support.html
# pi$ iPhone 앱 링크 파일의 TEAMID 를 내 Apple Team ID 로 바꾼다(Apple 개발자 계정이 생긴 뒤).
sudo sed -i 's/TEAMID/<Apple Team ID>/' /usr/local/share/contact-web/.well-known/apple-app-site-association
# pi$ 파일을 root 소유·모두 읽기만 가능하게 한다.
sudo chown -R root:root /usr/local/share/contact-web && sudo chmod -R a+rX,go-w /usr/local/share/contact-web
# pi$ 설정 파일에 "웹 폴더" 한 줄을 넣는다(첫 줄 "{" 바로 다음에).
sudo sed -i '1a\  "web_dir": "/usr/local/share/contact-web",' /etc/contact/config.json
# pi$ 설정 파일 모양이 맞는지 본다. 둘째 줄에 web_dir 이 한 번만 보여야 한다.
head -3 /etc/contact/config.json
```

- Android 앱 링크 파일(`assetlinks.json`)의 지문은 **Android 출시 때**(Play 앱 서명이 생긴 뒤) 같은 방법으로 0 자리를 바꾼다(`docs/release.md` 3절 6번).
- 웹 파일을 다시 올리면(11절) 이 바꾸기 명령도 **다시** 해야 한다.

## 7. 서버 켜기와 Pi 안에서 확인

```sh
# pi$ 새 서비스 파일을 읽힌다.
sudo systemctl daemon-reload
# pi$ 서버를 켜고, 전원을 다시 넣어도 자동으로 켜지게 한다.
sudo systemctl enable --now contact-server
# pi$ "active (running)" 이 보이면 정상. q 로 나온다.
systemctl status contact-server
# pi$ 서버가 대답하는지 본다. "ok" 가 나와야 한다.
curl -s http://127.0.0.1:8080/healthz; echo
# pi$ 웹 페이지가 나오는지 본다. 첫 줄에 "200" 이 보여야 한다.
curl -sI http://127.0.0.1:8080/contact/i/ | head -1
# pi$ 보호 설정 점수를 본다. 맨 아래 "Overall exposure level" 이 OK(낮은 숫자)면 된다.
systemd-analyze security contact-server | tail -1
# pi$ 막힌 동작 때문에 생긴 오류가 없는지 본다. 아무것도 안 나와야 한다.
journalctl -u contact-server -b | grep -iE 'SIGSYS|seccomp|denied|permission'
```

안 켜지면 `journalctl -u contact-server -b --no-pager | tail -20` 의 마지막 줄들을 그대로(내용·IP 는 원래 찍히지 않음) 개발 담당에게 보여 준다.

## 8. Cloudflare 터널 — 이 Pi 전용으로 새로 만들기

**지킬 것(다른 서버를 지키기 위해)**
- 다른 기기의 터널·DNS 기록은 **보기만 하고 바꾸거나 지우지 않는다**. `cloudflared tunnel delete`·`cleanup` 은 이 Pi 의 터널 이름에만 쓴다.
- DNS 에는 이 앱의 서브도메인 **하나만** 더한다. `--overwrite-dns`(또는 `-f`) 옵션은 **절대 쓰지 않는다**(이미 있는 기록을 덮어씀).
- Cloudflare 대시보드의 **도메인 전체 설정**(Bot Fight Mode, SSL/TLS, Security Level 등)은 다른 서브도메인에도 함께 걸리므로 혼자 바꾸지 않는다 — 8.3 참고.

### 8.1 cloudflared 설치와 로그인

```sh
# pi$ Cloudflare 의 프로그램 저장소 서명 열쇠를 받는다.
sudo mkdir -p --mode=0755 /usr/share/keyrings && curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | sudo tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null
# pi$ Cloudflare 프로그램 저장소를 등록한다.
echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' | sudo tee /etc/apt/sources.list.d/cloudflared.list
# pi$ cloudflared 를 설치한다.
sudo apt update && sudo apt install -y cloudflared
# pi$ Cloudflare 계정에 로그인한다. 나오는 https://… 주소를 Mac 브라우저에 붙여 넣고, 내 도메인을 골라 "Authorize".
cloudflared tunnel login
# pi$ 이미 있는 터널 목록을 본다(다른 기기의 터널이 보여도 건드리지 않는다). 아래에서 만들 이름 "connect-pi" 가 없어야 한다.
cloudflared tunnel list
```

목록에 이미 `connect-pi` 가 있으면 아래 명령의 `connect-pi` 를 모두 다른 새 이름(예: `connect-pi-2`)으로 바꾼다.

### 8.2 새 터널 만들기와 서브도메인 하나 연결

```sh
# pi$ 이 Pi 전용 새 터널을 만든다. 출력의 "Created tunnel connect-pi with id <TUNNEL_ID>" 에서 id 를 적어 둔다.
cloudflared tunnel create connect-pi
# pi$ 새 서브도메인 하나만 이 터널로 잇는다(DNS 에 CNAME 하나 추가). <서버 주소> 를 바꿔서 붙여 넣는다.
cloudflared tunnel route dns connect-pi <서버 주소>
```

`route dns` 가 "already exists"(이미 있음) 같은 오류를 내면 **멈춘다** — 그 이름을 다른 기기가 쓰고 있다는 뜻이다. 덮어쓰지 말고 다른 서브도메인 이름을 고른다.

```sh
# pi$ 설정 폴더를 만든다.
sudo mkdir -p /etc/cloudflared
# pi$ 터널 열쇠 파일을 root 만 읽게 옮긴다. <TUNNEL_ID> 를 바꿔서 붙여 넣는다.
sudo install -m 0600 -o root -g root ~/.cloudflared/<TUNNEL_ID>.json /etc/cloudflared/<TUNNEL_ID>.json && rm ~/.cloudflared/<TUNNEL_ID>.json
# pi$ 터널 설정 파일을 쓴다(저장소 deploy/cloudflared-config.example.yml 과 같은 내용). <TUNNEL_ID> 두 곳, <서버 주소> 한 곳을 바꾼다.
printf 'tunnel: <TUNNEL_ID>\ncredentials-file: /etc/cloudflared/<TUNNEL_ID>.json\nloglevel: info\ningress:\n  - hostname: <서버 주소>\n    service: http://127.0.0.1:8080\n  - service: http_status:404\n' | sudo tee /etc/cloudflared/config.yml
# pi$ 설정 파일이 맞는지 Cloudflare 프로그램으로 검사한다. "OK" 가 나와야 한다.
sudo cloudflared tunnel --config /etc/cloudflared/config.yml ingress validate
# pi$ 터널을 서비스로 설치해 부팅 때 자동으로 켜지게 한다.
sudo cloudflared service install
# pi$ 터널이 돌고 있는지 본다("active (running)").
systemctl status cloudflared
# pi$ 계정 인증서(이 도메인의 터널·DNS 를 바꿀 수 있는 열쇠)를 Pi 에서 지운다. 다시 필요하면 8.1 의 login 을 다시 하면 된다.
rm ~/.cloudflared/cert.pem
```

- 로그 수준은 `info` 로 둔다. `debug` 로 바꾸면 접속한 사람의 IP 가 로그에 남는다(README 5절).
- `/etc/contact/config.json` 의 `"trust_cf_header": true` 는 예시 파일에 이미 들어 있다(바꾸지 않는다).
- cloudflared 는 자동 보안 업데이트 대상이 아니다. 한 달에 한 번 `sudo apt update && sudo apt full-upgrade -y` 를 한다.

### 8.3 Cloudflare 대시보드에서 볼 것 (도메인 전체 설정 주의)
앱은 브라우저가 아니라서, Cloudflare 가 "사람인지 확인"(챌린지) 페이지를 끼워 넣으면 그 응답을 읽지 못해 연결 실패로 본다(API 요청·실시간 연결(WebSocket) 모두).

**(1) Bot Fight Mode — 켜져 있는지 확인만 한다 (`docs/USER_TODO.md` 1.1절 23번)**
- 어디서 보나: Cloudflare 대시보드 → 내 도메인 → **Security → Settings**, 위의 거르기에서 **Bot traffic** → **Bot fight mode** 의 켜짐/꺼짐(옛 화면에서는 **Security → Bots**). 켜져 있었다면 **Security → Analytics → Events** 에서 "Service" 가 **Bot Fight Mode** 인 줄로 실제로 막힌 요청을 볼 수 있다.
- 왜 문제인가: Cloudflare 문서가 Bot Fight Mode 는 "API 나 모바일 앱 요청에도 챌린지를 걸 수 있다"고 적는다. 켜져 있으면 앱의 `/v1/…` 요청이나 실시간 연결이 가끔 또는 계속 막힐 수 있다(9절 확인에서 `ok` 대신 "Just a moment…" HTML).
- **도메인 전체 설정이다**: 이 서브도메인만 끌 수 없다. 끄면 **같은 도메인의 다른 서브도메인 서버 모두**에서 함께 꺼진다. 그래서 혼자 끄지 않고 사용자가 정한다.
- **무료 요금제에서는 이 서브도메인만 빼는 안전한 방법이 없다**(2026-12-22 Cloudflare 문서 확인):
  - WAF 사용자 규칙(custom rule)의 Skip(건너뛰기)·Allow·Bypass, Page Rules 로는 Bot Fight Mode 를 건너뛸 수 **없다**(따로 도는 장치라 효과 없음).
  - Configuration Rules 에도 Bot Fight Mode 를 끄는 항목이 없다(아래 (2)의 두 가지만 있음).
  - IP Access 규칙에 맞는 요청은 건너뛰지만, 앱 사용자의 IP 는 정해져 있지 않아 쓸 수 없다. 문서는 IP Access 규칙이 하나라도 있으면 Bot Fight Mode 가 꺼진다고도 적는데, 이것도 결국 **도메인 전체**를 끄는 셈이라 우회로 쓰지 않는다.
- **더 안전한 방법은 유료 요금제에만 있다**: Pro 이상에 들어 있는 **Super Bot Fight Mode** 는 WAF 사용자 규칙의 **Skip** 으로 건너뛸 수 있어서, "호스트 이름 = `<서버 주소>`" 일 때만 건너뛰는 규칙을 만들 수 있다(다른 서브도메인은 그대로 보호). 그때는 Bot Fight Mode 를 끄고 Super Bot Fight Mode 를 쓴다. Super Bot Fight Mode 를 쓸 때 Cloudflare Tunnel 이 있으면 **"Definitely automated" 를 Allow 로** 두라고 문서가 경고한다(아니면 터널 연결이 `websocket: bad handshake` 로 실패할 수 있음).
- 그래서 사용자가 고를 것(23번): ① 지금 꺼져 있으면 그대로(할 일 없음) ② 켜져 있고 9절 확인·앱 사용이 문제없으면 일단 둔다(막히는 일이 보이면 다시 정함) ③ 도메인 전체에서 끈다(다른 서브도메인도 꺼짐) ④ Pro 요금제로 올리고 위의 Skip 규칙.

**(2) 이 서브도메인에만 걸 수 있는 것 — Configuration Rules (무료 요금제 10개까지)**
- 대시보드 → Rules → **Configuration Rules** → 새 규칙, 조건 "Hostname equals `<서버 주소>`" → **Browser Integrity Check** 끔, **I'm Under Attack**(Security Level) 끔. 이 규칙은 이 서브도메인에만 걸린다(다른 서브도메인에 영향 없음).

**(3) 그 밖**
- WebSockets(Network)는 기본으로 켜져 있다. 꺼져 있으면 실시간 받기가 안 되고 60초마다 가져오기로만 동작한다. 이것도 도메인 전체 설정이라 꺼져 있으면 사용자에게 먼저 묻는다.
- DNS 화면에는 `<서버 주소>` CNAME(대상 `<TUNNEL_ID>.cfargotunnel.com`, 주황 구름) 하나가 새로 생겼는지만 본다.

근거(Cloudflare 문서, 2026-12-22 확인):
- Bot Fight Mode — 켜고 끄는 곳, Skip·Allow·Bypass 효과 없음, 도메인 전체, API·모바일 앱 챌린지: https://developers.cloudflare.com/bots/get-started/bot-fight-mode/ , https://developers.cloudflare.com/bots/get-started/free/
- 오탐 대응(Bot Fight Mode 는 건너뛸 수 없음, Super Bot Fight Mode 는 Skip 가능, IP Access 규칙): https://developers.cloudflare.com/bots/troubleshooting/false-positives/
- Super Bot Fight Mode(Pro·Business·Enterprise, Skip 규칙, Tunnel 경고): https://developers.cloudflare.com/bots/get-started/super-bot-fight-mode/
- Configuration Rules(무료 10개, Browser Integrity Check·I'm Under Attack 설정): https://developers.cloudflare.com/rules/configuration-rules/ , https://developers.cloudflare.com/rules/configuration-rules/settings/

## 9. 바깥에서 확인 (건강 주소)

```sh
# mac$ 인터넷 쪽에서 서버가 대답하는지 본다. "ok" 가 나와야 한다.
curl -s https://<서버 주소>/healthz; echo
# mac$ 초대 안내 페이지가 열리는지 본다. 첫 줄에 "200" 이 나와야 한다.
curl -sI https://<서버 주소>/contact/i/ | head -1
# mac$ iPhone 앱 링크 파일이 나오는지 본다. TEAMID 자리가 내 Team ID 로 바뀌어 있어야 한다.
curl -s https://<서버 주소>/.well-known/apple-app-site-association
```

- 브라우저로 `https://<서버 주소>/contact/privacy.html` 과 `support.html` 을 열어 메일 주소가 진짜 주소로 보이는지 본다(이 두 주소를 App Store Connect 의 처리방침·지원 URL 로 쓴다).
- `ok` 대신 HTML(“Just a moment…”, Cloudflare 확인 페이지)이 나오면 8.3 을 본다. 530·1033 오류면 터널이 꺼진 것이다(`systemctl status cloudflared`).
- 앱 빌드에는 `CONTACT_SERVER=https://<서버 주소>` 를 넣고, `CONTACT_WEB_BASE` 는 비워 둔다. iOS `app/ios/Flutter/ContactLinks.xcconfig` 의 `CONTACT_LINK_HOST` 는 `<서버 주소>` 로 — 이 값은 **내 Mac 에서 빌드할 때만** 바꾸고 커밋하지 않는다(`docs/release.md` 2절).

## 10. 알림 켜기 (iPhone 먼저)

Apple 개발자 계정에서 APNs 키(.p8)를 받은 뒤 README "알림 켜기" 절을 그대로 따른다. iPhone 먼저 출시하므로 `apns.p8` 줄만 넣고 `fcm.json` 줄·`fcm_credentials_path` 는 **뺀다**(Android 때 더함). 확인: `journalctl -u contact-server -b | grep '알림:'` 에 "APNs 켬".

## 11. 업데이트와 되돌리기

새 판으로 바꿀 때(내 Mac 에서 5절 2번의 `git pull` → `go build` 를 다시 한 뒤):

```sh
# mac$ 새 서버 파일을 Pi 로 보낸다.
cd ~/CONTACT/server && scp contact-server pi:/tmp/contact-server.new
```

```sh
# pi$ 지금 판을 .prev 로 한 개만 남겨 둔다(되돌리기용).
sudo cp -p /usr/local/bin/contact-server /usr/local/bin/contact-server.prev
# pi$ 새 판으로 바꾼다.
sudo install -m 0755 -o root -g root /tmp/contact-server.new /usr/local/bin/contact-server && rm /tmp/contact-server.new
# pi$ 다시 켜고 2초 뒤 상태와 건강 주소를 본다. "active" 와 "ok" 가 나와야 한다.
sudo systemctl restart contact-server && sleep 2 && systemctl is-active contact-server && curl -s http://127.0.0.1:8080/healthz; echo
```

되돌리기(새 판이 안 켜지거나 이상할 때):

```sh
# pi$ 바로 앞 판으로 되돌리고 다시 켠다.
sudo install -m 0755 -o root -g root /usr/local/bin/contact-server.prev /usr/local/bin/contact-server && sudo systemctl restart contact-server
```

- 다시 켜는 몇 초 동안 앱은 스스로 다시 시도한다(보낼 메시지는 휴대폰에 남아 있음).
- DB 구조를 바꾼 판에서 옛 판으로 되돌리면 안 켜질 수 있다 — README 8절.
- 웹 페이지를 바꿨으면 6절을 처음부터 다시 한다(메일·Team ID 바꾸기 포함, `web_dir` 줄은 이미 있으니 `sed -i '1a…'` 는 **다시 하지 않는다**).
- 커널 업데이트 뒤에는 가끔 `sudo reboot`. 서버·터널은 저절로 다시 켜진다.

## 12. 전기나 인터넷이 끊기면

| 일 | 무슨 일이 생기나 | 할 일 |
|---|---|---|
| 정전·전원 빠짐 | 전기가 돌아오면 Pi 가 켜지고, **시계가 맞은 뒤** 서버가, 이어 터널이 저절로 켜진다. DB(SQLite)는 갑자기 꺼져도 깨지지 않게 쓴다. 꺼져 있던 동안 서버의 만료된 메시지는 켜지자마자 지워진다. | 몇 분 뒤 9절의 `curl …/healthz` 로 확인. 정전이 잦으면 작은 UPS(무정전 전원)를 쓴다 — 갑자기 꺼지는 일이 SD 카드를 상하게 할 수 있다. |
| 집 인터넷 끊김 | 앱은 "보내지 못했어요"를 보이고 스스로 다시 시도한다. 받는 쪽은 인터넷이 돌아오면 받는다. 보낸 메시지가 휴대폰에서 서버로 못 간 채 정한 시간이 지나면 휴대폰에서 그대로 사라진다(약속대로). | 기다리면 터널이 저절로 다시 붙는다. 오래 안 붙으면 `sudo systemctl restart cloudflared`. |
| 인터넷 없이 부팅 | 시계를 못 맞춰 서버가 **일부러 켜지지 않고 기다린다**(틀린 시계로 메시지를 지우지 않으려고). | 인터넷이 돌아오면 저절로 켜진다. `timedatectl` 이 synchronized: yes 인지 본다. |
| Pi 가 아예 안 켜짐·카드 고장 | 아직 안 받은 메시지는 사라진다(백업하지 않으므로). | 새 카드(또는 SSD)에 2절부터 다시. 8절 전에: Cloudflare 대시보드의 터널 목록에서 **옛 `connect-pi` 하나만** 지우고, DNS 화면에서 **`<서버 주소>` CNAME 하나만** 지운다(다른 터널·기록은 그대로). 그다음 8절을 그대로 한다. 앱들은 새 서버에 자동으로 다시 등록된다. |
| 디스크 가득 | 새 메시지·사진이 거절된다(앱은 "보내지 못했어요"). | README 9절. `/var/lib/private/contact` 안의 파일을 손으로 지우지 않는다. |

## 13. 하지 않는 것 (약속을 지키려고)
- 메시지 DB·사진 폴더(`/var/lib/private/contact`)·SD 카드 통째 백업 하지 않음(README 10절).
- 로그 수준을 `debug` 로 올리지 않음(서버·cloudflared 모두).
- 공유기 포트 포워딩, 비밀번호 SSH 로그인 켜지 않음.
- 이 Pi 에 다른 프로그램·다른 사용자 두지 않음.
- 비밀 파일(터널 열쇠 `/etc/cloudflared/<TUNNEL_ID>.json`, 알림 키 `/etc/contact/secrets/*`)을 저장소·메신저에 올리지 않음. 보관은 비밀번호 관리자에만.
