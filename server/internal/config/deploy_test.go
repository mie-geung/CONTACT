package config

import (
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// deployDir 는 server/deploy 폴더다(이 시험 파일 기준).
const deployDir = "../../deploy"

// TestDeployConfigExampleValid: 예시 설정 파일을 config 패키지로 읽으면 검증을 통과하고,
// 운영 값(루프백 주소 + trust_cf_header, /var/lib/contact 경로)이 맞다.
func TestDeployConfigExampleValid(t *testing.T) {
	path := filepath.Join(deployDir, "config.example.json")
	cfg, err := Load([]string{"-config", path}, io.Discard)
	if err != nil {
		t.Fatalf("예시 설정 = %v", err)
	}
	if cfg.Addr != "127.0.0.1:8080" || !cfg.TrustCFHeader {
		t.Fatalf("addr = %q trust_cf_header = %v", cfg.Addr, cfg.TrustCFHeader)
	}
	if cfg.DBPath != "/var/lib/contact/contact.db" || cfg.BlobDir != "/var/lib/contact/blobs" {
		t.Fatalf("경로 = %q %q", cfg.DBPath, cfg.BlobDir)
	}
	// 예시 값은 기본값과 같다(문서와 코드가 어긋나지 않게).
	if cfg != Default().withOps() {
		t.Fatalf("예시가 기본값과 다름:\n%+v\n%+v", cfg, Default().withOps())
	}
	// cloudflared 예시도 같은 주소로 넘긴다.
	cf, err := os.ReadFile(filepath.Join(deployDir, "cloudflared-config.example.yml"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(cf), "service: http://"+cfg.Addr) {
		t.Fatal("cloudflared 예시의 service 주소가 설정 addr 와 다름")
	}
}

// withOps 는 기본값에 운영 설정(trust_cf_header)을 켠 것이다.
func (c Config) withOps() Config {
	c.TrustCFHeader = true
	return c
}

// TestDeployServiceHardening: 서비스 파일에 보안 설정 줄이 모두 있고 값이 맞다(systemd 없이 줄 단위 확인).
// S10a 에서 IPAddressAllow·IPAddressDeny 를 뺐다(없어야 통과).
func TestDeployServiceHardening(t *testing.T) {
	b, err := os.ReadFile(filepath.Join(deployDir, "contact-server.service"))
	if err != nil {
		t.Fatal(err)
	}
	got := map[string][]string{}
	for _, line := range strings.Split(string(b), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "[") {
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			t.Fatalf("이상한 줄: %q", line)
		}
		got[k] = append(got[k], v)
	}
	want := map[string]string{
		"DynamicUser":             "yes",
		"StateDirectory":          "contact",
		"StateDirectoryMode":      "0700",
		"UMask":                   "0077",
		"ProtectSystem":           "strict",
		"ProtectHome":             "yes",
		"PrivateTmp":              "yes",
		"PrivateDevices":          "yes",
		"NoNewPrivileges":         "yes",
		"CapabilityBoundingSet":   "",
		"RestrictAddressFamilies": "AF_INET AF_INET6",
		"SystemCallArchitectures": "native",
		"SystemCallErrorNumber":   "EPERM",
		"ProtectClock":            "yes",
		"ProtectKernelLogs":       "yes",
		"ProtectHostname":         "yes",
		"ProtectProc":             "invisible",
		"ProcSubset":              "pid",
		"MemoryDenyWriteExecute":  "yes",
		"ProtectKernelTunables":   "yes",
		"ProtectKernelModules":    "yes",
		"ProtectControlGroups":    "yes",
		"RestrictNamespaces":      "yes",
		"LockPersonality":         "yes",
		"RestrictRealtime":        "yes",
		"RestrictSUIDSGID":        "yes",
		"MemoryMax":               "512M",
		"Environment":             "GOMEMLIMIT=384MiB",
		"TimeoutStopSec":          "30",
		"After":                   "network-online.target time-sync.target",
		"Wants":                   "network-online.target time-sync.target",
		"ExecStart":               "/usr/local/bin/contact-server -config /etc/contact/config.json",
	}
	for k, v := range want {
		vals := got[k]
		if len(vals) != 1 || vals[0] != v {
			t.Errorf("%s = %q, want %q", k, vals, v)
		}
	}
	// S10a: 알림이 Apple·Google 로 나가야 하므로 IP 막기 두 줄은 없어야 하고(README 의 drop-in 으로만 다시 넣음),
	// 비밀 파일은 서비스 파일 본문에 넣지 않는다(없는 파일을 LoadCredential 로 적으면 서비스가 시작하지 않음).
	for _, k := range []string{"IPAddressAllow", "IPAddressDeny", "LoadCredential", "LoadCredentialEncrypted", "SetCredential"} {
		if v, ok := got[k]; ok {
			t.Errorf("%s 줄이 있으면 안 됨: %q", k, v)
		}
	}
	// 시스템 호출 허용 목록은 두 줄(허용 묶음 → 그중 뺄 것) 순서 그대로(S1b 넓은 검정 4번).
	if f := got["SystemCallFilter"]; len(f) != 2 || f[0] != "@system-service" || f[1] != "~@privileged @resources" {
		t.Errorf("SystemCallFilter = %q", f)
	}
}

// TestDeployCloudflaredNotDebug: cloudflared 예시가 요청마다 IP·헤더를 남기는 debug 로그를 켜지 않는다(S12 보안 점검).
func TestDeployCloudflaredNotDebug(t *testing.T) {
	cf, err := os.ReadFile(filepath.Join(deployDir, "cloudflared-config.example.yml"))
	if err != nil {
		t.Fatal(err)
	}
	s := string(cf)
	if !strings.Contains(s, "\nloglevel: info\n") {
		t.Fatal("cloudflared 예시에 loglevel: info 가 없음")
	}
	for _, line := range strings.Split(s, "\n") {
		l := strings.TrimSpace(line)
		if strings.HasPrefix(l, "#") {
			continue
		}
		if strings.Contains(l, "debug") || strings.Contains(l, "trace") {
			t.Fatalf("debug/trace 로그 설정: %q", l)
		}
	}
}

// TestDeployJournaldRetention: 로그 보관 drop-in 이 7일 보관과 하루 넘김을 함께 적고, README 가 그 파일을 쓰게 한다
// (S12 넓은 검정 1번 — MaxRetentionSec 만으로는 지금 쓰는 파일이 1달까지 남음).
func TestDeployJournaldRetention(t *testing.T) {
	b, err := os.ReadFile(filepath.Join(deployDir, "journald-contact.conf"))
	if err != nil {
		t.Fatal(err)
	}
	lines := map[string]bool{}
	for _, line := range strings.Split(string(b), "\n") {
		l := strings.TrimSpace(line)
		if l != "" && !strings.HasPrefix(l, "#") {
			lines[l] = true
		}
	}
	for _, want := range []string{"[Journal]", "MaxRetentionSec=7day", "MaxFileSec=1day"} {
		if !lines[want] {
			t.Errorf("journald-contact.conf 에 %q 가 없음", want)
		}
	}
	readme, err := os.ReadFile(filepath.Join(deployDir, "README.md"))
	if err != nil {
		t.Fatal(err)
	}
	r := string(readme)
	for _, want := range []string{"deploy/journald-contact.conf /etc/systemd/journald.conf.d/contact.conf", "systemctl is-active rsyslog", "/var/lib/private/contact"} {
		if !strings.Contains(r, want) {
			t.Errorf("README 에 %q 가 없음", want)
		}
	}
	// 옛 설정 명령(보관 기간만 적는 printf)이 남아 있으면 안 된다.
	if strings.Contains(r, `printf '[Journal]\nMaxRetentionSec=7day\n'`) {
		t.Error("README 에 MaxFileSec 없는 옛 journald 명령이 남음")
	}
}
