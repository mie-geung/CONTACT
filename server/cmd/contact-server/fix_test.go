package main

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// S1a 넓은 검정 9번: trust_cf_header 를 켜고 루프백이 아닌 주소로 받으면 시작하지 않는다(종료 코드 2).
func TestTrustCFHeaderRequiresLoopback(t *testing.T) {
	for _, addr := range []string{"0.0.0.0:0", "[::]:0", ":0", "192.0.2.10:0"} {
		var stdout, stderr syncBuffer
		err := run(context.Background(), withData(t, "-addr", addr, "-trust-cf-header"), &stdout, &stderr)
		if !errors.Is(err, errUsage) || exitCode(err) != 2 {
			t.Errorf("%s: err=%v code=%d, want 2", addr, err, exitCode(err))
		}
	}
	// 루프백이면 시작한다.
	ctx, cancel := context.WithCancel(context.Background())
	var stdout, stderr syncBuffer
	done := make(chan error, 1)
	go func() {
		done <- runWithReady(ctx, withData(t, "-addr", "127.0.0.1:0", "-trust-cf-header"), &stdout, &stderr, func(net.Addr) { cancel() })
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("시간 초과")
	}
}

// S1a 넓은 검정 7번: 남이 읽을 수 있는 폴더면 경고(경로는 찍지 않음).
func TestLooseDirWarning(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	if err := os.Mkdir(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	var stdout, stderr syncBuffer
	done := make(chan error, 1)
	args := []string{"-addr", "127.0.0.1:0", "-db-path", filepath.Join(dir, "contact.db"), "-blob-dir", filepath.Join(dir, "blobs")}
	go func() {
		done <- runWithReady(ctx, args, &stdout, &stderr, func(net.Addr) { cancel() })
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("시간 초과")
	}
	if !strings.Contains(stderr.String(), "다른 사용자가 읽을 수 있습니다") {
		t.Errorf("경고 없음: %q", stderr.String())
	}
	if strings.Contains(stderr.String(), dir) {
		t.Error("로그에 경로가 찍힘")
	}
	fi, err := os.Stat(filepath.Join(dir, "contact.db"))
	if err != nil || fi.Mode().Perm() != 0o600 {
		t.Errorf("DB 권한 = %v %v", fi.Mode().Perm(), err)
	}
}

// S1a 넓은 검정 10번: 처리 중인 요청 수를 세고, 끝날 때까지 기다린다.
func TestInflightCounterWait(t *testing.T) {
	c := &inflightCounter{}
	release := make(chan struct{})
	started := make(chan struct{})
	h := c.wrap(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		close(started)
		<-release
	}))
	go h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/", nil))
	<-started
	if c.count() != 1 {
		t.Fatalf("처리 중 = %d", c.count())
	}
	if c.wait(30 * time.Millisecond) {
		t.Fatal("처리 중인데 wait 가 true")
	}
	go func() { time.Sleep(20 * time.Millisecond); close(release) }()
	if !c.wait(5 * time.Second) {
		t.Fatal("끝났는데 wait 가 false")
	}
	// panic 이 나도 수가 내려간다.
	p := c.wrap(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { panic("시험") }))
	func() {
		defer func() { _ = recover() }()
		p.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/", nil))
	}()
	if c.count() != 0 {
		t.Fatalf("panic 뒤 처리 중 = %d", c.count())
	}
}
