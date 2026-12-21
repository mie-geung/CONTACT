package config

import (
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
)

// S1a 넓은 검정 9번.
func TestTrustCFHeaderNeedsLoopback(t *testing.T) {
	for addr, ok := range map[string]bool{
		"127.0.0.1:8080": true,
		"127.0.0.2:8080": true,
		"[::1]:8080":     true,
		"localhost:8080": true,
		"0.0.0.0:8080":   false,
		"[::]:8080":      false,
		":8080":          false,
		"192.0.2.1:8080": false,
	} {
		_, err := Load([]string{"-addr", addr, "-trust-cf-header"}, io.Discard)
		if ok && err != nil {
			t.Errorf("%s: %v", addr, err)
		}
		if !ok && !errors.Is(err, ErrUsage) {
			t.Errorf("%s: err=%v, want ErrUsage", addr, err)
		}
		// 꺼져 있으면 어떤 주소든 괜찮다.
		if _, err := Load([]string{"-addr", addr}, io.Discard); err != nil {
			t.Errorf("trust 꺼짐 %s: %v", addr, err)
		}
	}
	// 설정 파일로 켠 경우도 같다.
	p := writeFile(t, `{"addr":"0.0.0.0:8080","trust_cf_header":true}`)
	if _, err := Load([]string{"-config", p}, io.Discard); !errors.Is(err, ErrUsage) {
		t.Errorf("파일: %v", err)
	}
}

// S1a 넓은 검정 2·3번에서 보탠 설정 키.
func TestNewLimitKeys(t *testing.T) {
	d := Default()
	if d.RateDevicesPerHour48 != 30 || d.RateDevicesTotalPerHour != 1000 || d.RateEnvelopeBytesPerHour != 32<<20 ||
		d.RateEnvelopeBytesPerHour48 != 128<<20 || d.MaxPendingBytes != 64<<20 {
		t.Fatalf("기본값 = %+v", d)
	}
	p := writeFile(t, `{"rate_devices_per_hour_48":5,"rate_devices_total_per_hour":6,"rate_envelope_bytes_per_hour":7,"rate_envelope_bytes_per_hour_48":8,"max_pending_bytes":9}`)
	cfg, err := Load([]string{"-config", p}, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.RateDevicesPerHour48 != 5 || cfg.RateDevicesTotalPerHour != 6 || cfg.RateEnvelopeBytesPerHour != 7 ||
		cfg.RateEnvelopeBytesPerHour48 != 8 || cfg.MaxPendingBytes != 9 {
		t.Fatalf("파일 값 = %+v", cfg)
	}
	for _, k := range []string{"rate_devices_per_hour_48", "rate_devices_total_per_hour", "rate_envelope_bytes_per_hour", "rate_envelope_bytes_per_hour_48", "max_pending_bytes"} {
		p := writeFile(t, `{"`+k+`":0}`)
		if _, err := Load([]string{"-config", p}, io.Discard); !errors.Is(err, ErrUsage) {
			t.Errorf("%s=0 허용", k)
		}
	}
}

func TestLooseDir(t *testing.T) {
	dir := t.TempDir()
	tight := filepath.Join(dir, "a")
	loose := filepath.Join(dir, "b")
	os.Mkdir(tight, 0o700)
	os.Mkdir(loose, 0o700)
	os.Chmod(loose, 0o750)
	if LooseDir(tight) || !LooseDir(loose) || LooseDir(filepath.Join(dir, "없음")) {
		t.Fatal("LooseDir 판단이 틀림")
	}
}
