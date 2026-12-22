package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/pem"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// writePushConfig 는 APNs 를 켠 설정 파일과 열쇠 파일(권한 mode)을 만든다. 열쇠는 ${CREDENTIALS_DIRECTORY} 아래.
func writePushConfig(t *testing.T, mode os.FileMode) string {
	t.Helper()
	cred := t.TempDir()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	keyPath := filepath.Join(cred, "apns.p8")
	if err := os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600); err != nil {
		t.Fatal(err)
	}
	os.Chmod(keyPath, mode)
	t.Setenv("CREDENTIALS_DIRECTORY", cred)
	cfg := filepath.Join(t.TempDir(), "config.json")
	body := `{"apns_key_path":"${CREDENTIALS_DIRECTORY}/apns.p8","apns_key_id":"ABCDE12345","apns_team_id":"TEAM123456","apns_topic":"app.mie.connect"}`
	if err := os.WriteFile(cfg, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return cfg
}

// startStop 은 서버를 띄웠다가 멈추고 stderr 를 돌려준다.
func startStop(t *testing.T, args []string) string {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var stdout, stderr syncBuffer
	ready := make(chan net.Addr, 1)
	done := make(chan error, 1)
	go func() {
		done <- runWithReady(ctx, args, &stdout, &stderr, func(a net.Addr) { ready <- a })
	}()
	select {
	case <-ready:
	case err := <-done:
		t.Fatalf("시작 전에 끝남: %v", err)
	case <-time.After(10 * time.Second):
		t.Fatal("시작 시간 초과")
	}
	cancel()
	if err := <-done; err != nil {
		t.Fatalf("run = %v", err)
	}
	return stderr.String()
}

// TestRunPushStartupLog: 시작할 때 "알림: APNs 켬/꺼짐, FCM 켬/꺼짐" 한 줄(값 없음), 종료 때 배달 → 알림 → 청소 순서.
func TestRunPushStartupLog(t *testing.T) {
	logs := startStop(t, withData(t, "-addr", "127.0.0.1:0"))
	if !strings.Contains(logs, "알림: APNs 꺼짐, FCM 꺼짐") {
		t.Fatalf("설정 없음 로그 = %q", logs)
	}

	cfg := writePushConfig(t, 0o600)
	logs = startStop(t, withData(t, "-config", cfg, "-addr", "127.0.0.1:0"))
	if !strings.Contains(logs, "알림: APNs 켬, FCM 꺼짐") {
		t.Fatalf("APNs 켬 로그 = %q", logs)
	}
	for _, secret := range []string{"ABCDE12345", "TEAM123456", os.Getenv("CREDENTIALS_DIRECTORY"), "PRIVATE"} {
		if strings.Contains(logs, secret) {
			t.Fatalf("로그에 %q 가 들어감: %q", secret, logs)
		}
	}
	i, j, k := strings.Index(logs, "배달 멈춤"), strings.Index(logs, "알림 멈춤"), strings.Index(logs, "청소 멈춤")
	if i < 0 || j < i || k < j {
		t.Fatalf("종료 순서가 배달 → 알림 → 청소 가 아님: %q", logs)
	}
}

// TestRunPushBadSecretExit2: 비밀 파일을 다른 사용자가 읽을 수 있으면 시작하지 않는다(종료 코드 2, 경로 없음).
func TestRunPushBadSecretExit2(t *testing.T) {
	cfg := writePushConfig(t, 0o644)
	var stdout, stderr syncBuffer
	err := run(context.Background(), withData(t, "-config", cfg, "-addr", "127.0.0.1:0"), &stdout, &stderr)
	if exitCode(err) != 2 {
		t.Fatalf("종료 코드 = %d (err=%v)", exitCode(err), err)
	}
	if strings.Contains(err.Error(), os.Getenv("CREDENTIALS_DIRECTORY")) || !strings.Contains(err.Error(), "apns_key_path") {
		t.Fatalf("오류 = %q", err)
	}
}
