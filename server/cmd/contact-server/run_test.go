package main

import (
	"bytes"
	"context"
	"errors"
	"flag"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/config"
)

// syncBuffer 는 여러 고루틴이 같이 써도 안전한 버퍼다(race 검사용).
type syncBuffer struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (b *syncBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.Write(p)
}

func (b *syncBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

// withData 는 시험용 임시 폴더의 DB·blob 경로를 붙인 인자를 만든다(기본 경로 /var/lib/contact 대신).
func withData(t *testing.T, args ...string) []string {
	t.Helper()
	dir := t.TempDir()
	return append([]string{"-db-path", filepath.Join(dir, "contact.db"), "-blob-dir", filepath.Join(dir, "blobs")}, args...)
}

func TestServerTimeouts(t *testing.T) {
	srv := newServer(http.NotFoundHandler(), nil)
	checks := []struct {
		name      string
		got, want time.Duration
	}{
		{"ReadHeaderTimeout", srv.ReadHeaderTimeout, 5 * time.Second},
		{"ReadTimeout", srv.ReadTimeout, 30 * time.Second},
		{"WriteTimeout", srv.WriteTimeout, 60 * time.Second},
		{"IdleTimeout", srv.IdleTimeout, 120 * time.Second},
	}
	for _, c := range checks {
		if c.got != c.want {
			t.Errorf("%s = %v, want %v", c.name, c.got, c.want)
		}
	}
	if srv.MaxHeaderBytes != 16*1024 {
		t.Errorf("MaxHeaderBytes = %d, want 16384", srv.MaxHeaderBytes)
	}
	if shutdownTimeout != 10*time.Second {
		t.Errorf("shutdownTimeout = %v, want 10s", shutdownTimeout)
	}
}

func TestRunShutdown(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	var stdout, stderr syncBuffer
	addrCh := make(chan net.Addr, 1)
	done := make(chan error, 1)
	go func() {
		done <- runWithReady(ctx, withData(t, "-addr", "127.0.0.1:0"), &stdout, &stderr, func(a net.Addr) { addrCh <- a })
	}()

	var addr net.Addr
	select {
	case addr = <-addrCh:
	case err := <-done:
		t.Fatalf("서버가 시작 전에 끝남: %v", err)
	case <-time.After(10 * time.Second):
		t.Fatal("서버 시작 시간 초과")
	}

	client := &http.Client{Timeout: 5 * time.Second}
	res, err := client.Get("http://" + addr.String() + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != http.StatusOK || string(body) != "ok" {
		t.Fatalf("healthz = %d %q", res.StatusCode, body)
	}
	if res.Header.Get("X-Contact-Now") == "" {
		t.Error("X-Contact-Now 없음")
	}

	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("run 오류: %v", err)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("종료 시간 초과")
	}

	out := stdout.String()
	if !strings.Contains(out, addr.String()) || !strings.Contains(out, "종료") {
		t.Errorf("stdout = %q", out)
	}
	// 기본(127.0.0.1)에서는 경고가 없다. 요청 경로도 로그에 남지 않는다.
	if s := stderr.String() + out; strings.Contains(s, "경고") || strings.Contains(s, "/healthz") {
		t.Errorf("로그에 경고나 요청 경로가 있음: %q", s)
	}
}

func TestRunBadFlag(t *testing.T) {
	cases := [][]string{
		{"-nope"},
		{"-addr"},
		{"-addr", "no-port"},
		{"-addr", "127.0.0.1:99999"},
		{"-addr", "127.0.0.1:abc"},
		{"-addr", "example.com:8080"},
		{"extra"},
	}
	for _, args := range cases {
		t.Run(strings.Join(args, " "), func(t *testing.T) {
			var stdout, stderr syncBuffer
			err := run(context.Background(), args, &stdout, &stderr)
			if err == nil {
				t.Fatal("오류가 나야 함")
			}
			if !errors.Is(err, errUsage) {
				t.Errorf("errUsage 가 아님: %v", err)
			}
			if code := exitCode(err); code == 0 {
				t.Errorf("종료 코드 0")
			}
		})
	}
}

// 이미 쓰는 포트면 시작하지 못하고 종료 코드 1(환경 문제, "잘못된 사용" 2 가 아님).
func TestRunAddrInUse(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	var stdout, stderr syncBuffer
	err = run(context.Background(), withData(t, "-addr", ln.Addr().String()), &stdout, &stderr)
	if err == nil {
		t.Fatal("오류여야 함")
	}
	if errors.Is(err, errUsage) || exitCode(err) != 1 {
		t.Fatalf("종료 코드 = %d, want 1 (err=%v)", exitCode(err), err)
	}
}

// 종료 기한 안에 끝나지 않는 요청이 있으면 남은 연결을 강제로 닫고 오류를 돌려준다(S0 검정 4번).
func TestShutdownServerForceCloses(t *testing.T) {
	started := make(chan struct{})
	release := make(chan struct{})
	defer close(release)
	srv := newServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		select {
		case <-r.Context().Done(): // 연결이 닫히면 여기로 온다.
		case <-release:
		}
	}), nil)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	reqErr := make(chan error, 1)
	go func() {
		res, err := (&http.Client{Timeout: 10 * time.Second}).Get("http://" + ln.Addr().String() + "/slow")
		if err == nil {
			res.Body.Close()
		}
		reqErr <- err
	}()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("요청이 시작되지 않음")
	}

	begin := time.Now()
	err = shutdownServer(context.Background(), srv, 100*time.Millisecond)
	if err == nil || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("시간 초과 오류여야 함: %v", err)
	}
	if d := time.Since(begin); d > 3*time.Second {
		t.Errorf("종료가 너무 오래 걸림: %v", d)
	}
	// 강제로 닫혔으므로 느린 요청은 오류로 끝난다(10초 클라이언트 시간 초과보다 훨씬 먼저).
	select {
	case err := <-reqErr:
		if err == nil {
			t.Error("느린 요청이 정상으로 끝남 — 연결이 닫히지 않았다")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("남은 연결이 닫히지 않음")
	}
	if err := <-serveErr; !errors.Is(err, http.ErrServerClosed) {
		t.Errorf("Serve = %v", err)
	}
}

func TestListensOnAllWarning(t *testing.T) {
	for addr, want := range map[string]bool{
		"127.0.0.1:8080": false,
		"localhost:8080": false,
		"[::1]:8080":     false,
		"0.0.0.0:8080":   true,
		"[::]:8080":      true,
		":8080":          true,
	} {
		if got := listensOnAll(addr); got != want {
			t.Errorf("listensOnAll(%q) = %v, want %v", addr, got, want)
		}
	}

	// 실제로 모든 주소로 띄우면 경고 한 줄이 stderr 에 나온다.
	ctx, cancel := context.WithCancel(context.Background())
	var stdout, stderr syncBuffer
	done := make(chan error, 1)
	go func() {
		done <- runWithReady(ctx, withData(t, "-addr", "0.0.0.0:0"), &stdout, &stderr, func(net.Addr) { cancel() })
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("시간 초과")
	}
	if !strings.Contains(stderr.String(), "경고") {
		t.Errorf("경고가 없음: %q", stderr.String())
	}
}

func TestExitCodeAndReport(t *testing.T) {
	if exitCode(nil) != 0 || exitCode(flag.ErrHelp) != 0 {
		t.Error("정상·도움말은 0")
	}
	if exitCode(errUsage) != 2 {
		t.Error("잘못된 사용은 2")
	}
	if exitCode(errors.New("x")) != 1 {
		t.Error("그 밖은 1")
	}
	var buf bytes.Buffer
	if code := report(errors.New("boom"), &buf); code != 1 || !strings.Contains(buf.String(), "boom") {
		t.Errorf("report = %d %q", code, buf.String())
	}
	buf.Reset()
	if code := report(nil, &buf); code != 0 || buf.Len() != 0 {
		t.Errorf("report(nil) = %d %q", code, buf.String())
	}
}

// SIGTERM 을 받으면 오류 없이 깔끔히 끝난다.
// ready 는 신호 받기를 켠 뒤에 불리므로, 그 뒤에 보내는 신호는 테스트 프로세스를 죽이지 않는다.
func TestRunSignal(t *testing.T) {
	var stdout, stderr syncBuffer
	done := make(chan error, 1)
	go func() {
		done <- runWithReady(context.Background(), withData(t, "-addr", "127.0.0.1:0"), &stdout, &stderr, func(net.Addr) {
			if err := syscall.Kill(syscall.Getpid(), syscall.SIGTERM); err != nil {
				t.Errorf("신호 보내기: %v", err)
			}
		})
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("run 오류: %v", err)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("신호를 받고도 끝나지 않음")
	}
	if !strings.Contains(stdout.String(), "종료") {
		t.Errorf("stdout = %q", stdout.String())
	}
}

// TestLimitsFromWSPerIP: 설정 max_ws_per_ip 가 서버의 IP별 실시간 연결 한도로 넘어간다(S1b 넓은 검정 1번).
func TestLimitsFromWSPerIP(t *testing.T) {
	c := config.Default()
	if got := limitsFrom(c); got.WSPerIP != 50 || got.ConcurrentPerIP != 20 {
		t.Fatalf("WSPerIP = %d ConcurrentPerIP = %d", got.WSPerIP, got.ConcurrentPerIP)
	}
	c.MaxWSPerIP = 7
	if got := limitsFrom(c); got.WSPerIP != 7 {
		t.Fatalf("WSPerIP = %d", got.WSPerIP)
	}
}

// -web-dir 을 켰는데 폴더가 없거나 파일이면 시작하지 않고 종료 코드 2(S5).
func TestWebDirMissingDirExit2(t *testing.T) {
	file := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(file, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	for _, dir := range []string{filepath.Join(t.TempDir(), "없음"), file} {
		var stdout, stderr syncBuffer
		err := run(context.Background(), withData(t, "-addr", "127.0.0.1:0", "-web-dir", dir), &stdout, &stderr)
		if err == nil || !errors.Is(err, errUsage) || exitCode(err) != 2 {
			t.Fatalf("종료 코드 = %d, want 2 (err=%v)", exitCode(err), err)
		}
	}
}
