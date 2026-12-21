package config

import (
	"errors"
	"flag"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func writeFile(t *testing.T, content string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "config.json")
	if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestConfigFileAndFlags(t *testing.T) {
	// 기본값
	cfg, err := Load(nil, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	if cfg != Default() || cfg.Addr != "127.0.0.1:8080" || cfg.TrustCFHeader || cfg.DiskLimitBytes != 8<<30 || cfg.MaxDevices != 100000 || cfg.MaxWSTotal != 2000 {
		t.Fatalf("기본값 = %+v", cfg)
	}
	if cfg.RateEnvelopesPerMinute != 120 || cfg.RateEnvelopesRecipientPerHr != 600 || cfg.RateDevicesPerHour != 10 || cfg.RateSignedPerMinute != 300 || cfg.MaxConcurrentPerIP != 20 || cfg.MaxWSPerIP != 50 {
		t.Fatalf("제한 기본값 = %+v", cfg)
	}

	// 파일이 기본값을 덮고, 플래그가 파일을 덮는다.
	p := writeFile(t, `{"addr":"127.0.0.1:9000","db_path":"/tmp/x/a.db","trust_cf_header":true,"max_devices":5,"rate_signed_per_minute":7,"apns_key_id":""}`)
	cfg, err = Load([]string{"-config", p, "-addr", "127.0.0.1:9100", "-max-devices", "6"}, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Addr != "127.0.0.1:9100" || cfg.MaxDevices != 6 {
		t.Errorf("플래그가 덮지 않음: %+v", cfg)
	}
	if cfg.DBPath != "/tmp/x/a.db" || !cfg.TrustCFHeader || cfg.RateSignedPerMinute != 7 {
		t.Errorf("파일 값이 안 들어감: %+v", cfg)
	}
	if cfg.BlobDir != Default().BlobDir {
		t.Errorf("파일에 없는 값은 기본값이어야 함: %q", cfg.BlobDir)
	}
	// 플래그로 끌 수도 있다(명시한 플래그만 덮음).
	cfg, _ = Load([]string{"-config", p, "-trust-cf-header=false"}, io.Discard)
	if cfg.TrustCFHeader {
		t.Error("-trust-cf-header=false 가 파일 값을 덮지 않음")
	}

	bad := map[string]string{
		"모르는 필드":   `{"addr":"127.0.0.1:1","nope":1}`,
		"중복 키":     `{"addr":"127.0.0.1:1","addr":"127.0.0.1:2"}`,
		"대소문자":     `{"ADDR":"127.0.0.1:1"}`,
		"형 오류":     `{"max_devices":"5"}`,
		"뒤에 남음":    `{} {}`,
		"0 값":      `{"max_devices":0}`,
		"음수":       `{"rate_envelopes_per_minute":-1}`,
		"잘못된 주소":   `{"addr":"example.com:80"}`,
		"db 경로에 ?": `{"db_path":"/tmp/a?b"}`,
		"배열":       `[]`,
	}
	for name, content := range bad {
		t.Run(name, func(t *testing.T) {
			if _, err := Load([]string{"-config", writeFile(t, content)}, io.Discard); !errors.Is(err, ErrUsage) {
				t.Fatalf("err = %v, want ErrUsage", err)
			}
		})
	}
	if _, err := Load([]string{"-config", "/nonexistent/c.json"}, io.Discard); !errors.Is(err, ErrUsage) {
		t.Errorf("없는 파일 = %v", err)
	}
	if _, err := Load([]string{"-h"}, io.Discard); !errors.Is(err, flag.ErrHelp) {
		t.Errorf("-h = %v", err)
	}
}

func TestEnsureDir(t *testing.T) {
	base := t.TempDir()
	d := filepath.Join(base, "a", "b")
	if err := EnsureDir(d); err != nil {
		t.Fatal(err)
	}
	fi, _ := os.Stat(d)
	if fi.Mode().Perm()&0o077 != 0 {
		t.Errorf("새 폴더 권한 = %o", fi.Mode().Perm())
	}
	if err := EnsureDir(d); err != nil {
		t.Fatalf("다시 확인: %v", err)
	}
	for _, mode := range []os.FileMode{0o770, 0o707, 0o777} {
		os.Chmod(d, mode)
		if err := EnsureDir(d); !errors.Is(err, ErrUnsafeDir) {
			t.Errorf("권한 %o = %v", mode, err)
		}
	}
	os.Chmod(d, 0o755) // 읽기만 열린 것은 괜찮다
	if err := EnsureDir(d); err != nil {
		t.Errorf("755 거절: %v", err)
	}
	f := filepath.Join(base, "file")
	os.WriteFile(f, nil, 0o600)
	if err := EnsureDir(f); err == nil {
		t.Error("파일을 폴더로 받아들임")
	}
}
