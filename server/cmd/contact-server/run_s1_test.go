package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/strict"
)

// startServer 는 실제 run 을 띄우고 주소와 멈추기 함수를 돌려준다.
func startServer(t *testing.T, args []string, opts runOpts) (addr string, stop func() error, stderr *syncBuffer) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	var stdout syncBuffer
	stderr = &syncBuffer{}
	addrCh := make(chan net.Addr, 1)
	done := make(chan error, 1)
	opts.ready = func(a net.Addr) { addrCh <- a }
	go func() { done <- runWith(ctx, args, &stdout, stderr, opts) }()
	select {
	case a := <-addrCh:
		addr = a.String()
	case err := <-done:
		cancel()
		t.Fatalf("시작 전에 끝남: %v (%s)", err, stderr.String())
	case <-time.After(15 * time.Second):
		cancel()
		t.Fatal("시작 시간 초과")
	}
	var stopped bool
	var stopErr error
	stop = func() error {
		if stopped {
			return stopErr
		}
		stopped = true
		cancel()
		select {
		case stopErr = <-done:
		case <-time.After(20 * time.Second):
			t.Fatal("종료 시간 초과")
		}
		return stopErr
	}
	t.Cleanup(func() { stop() })
	return addr, stop, stderr
}

func TestStartRefusesBadClock(t *testing.T) {
	var stdout, stderr syncBuffer
	fc := clock.NewFake(time.Date(1970, 1, 1, 0, 0, 30, 0, time.UTC)) // 라즈베리파이 부팅 직후 같은 시각
	err := runWith(context.Background(), withData(t, "-addr", "127.0.0.1:0"), &stdout, &stderr, runOpts{clock: fc})
	if err == nil || !strings.Contains(err.Error(), "시계가 맞지 않음") || exitCode(err) != 1 {
		t.Fatalf("err = %v (code %d)", err, exitCode(err))
	}
	// 빌드 시각을 넣으면 그 값을 쓴다.
	old := buildTime
	defer func() { buildTime = old }()
	buildTime = "2030-01-01T00:00:00Z"
	if !minClock().Equal(time.Date(2030, 1, 1, 0, 0, 0, 0, time.UTC)) {
		t.Fatal("buildTime 무시")
	}
	buildTime = "엉터리"
	if !minClock().Equal(time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)) {
		t.Fatal("잘못된 buildTime 이면 기본값")
	}
}

func TestConfigFileUnknownFieldExit2(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"addr":"127.0.0.1:0","nope":true}`), 0o600)
	var stdout, stderr syncBuffer
	err := run(context.Background(), []string{"-config", p}, &stdout, &stderr)
	if exitCode(err) != 2 {
		t.Fatalf("종료 코드 = %d (%v)", exitCode(err), err)
	}
}

func TestRefusesWritableDir(t *testing.T) {
	dir := t.TempDir()
	os.Chmod(dir, 0o777)
	var stdout, stderr syncBuffer
	err := run(context.Background(), []string{"-addr", "127.0.0.1:0", "-db-path", filepath.Join(dir, "c.db"), "-blob-dir", filepath.Join(t.TempDir(), "b")}, &stdout, &stderr)
	if err == nil || exitCode(err) != 1 || !strings.Contains(err.Error(), "다른 사용자가 쓸 수") {
		t.Fatalf("err = %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "c.db")); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("거절했는데 DB 파일이 생김")
	}
}

type client struct {
	t     *testing.T
	base  string
	pub   ed25519.PublicKey
	priv  ed25519.PrivateKey
	id    string
	token []byte
}

func newClient(t *testing.T, addr string) *client {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	id := auth.DeviceIDFromPub(pub)
	tok := make([]byte, 32)
	rand.Read(tok)
	return &client{t, "http://" + addr, pub, priv, strict.B64uEncode(id[:]), tok}
}

func (c *client) signed(method, uri string, body []byte) *http.Response {
	c.t.Helper()
	req, _ := http.NewRequest(method, c.base+uri, bytes.NewReader(body))
	if body != nil {
		req.Header.Set("Content-Type", "application/json; charset=utf-8")
	}
	nonce := make([]byte, 16)
	rand.Read(nonce)
	ts := strconv.FormatInt(time.Now().UnixMilli(), 10)
	n := strict.B64uEncode(nonce)
	req.Header.Set(auth.HeaderDevice, c.id)
	req.Header.Set(auth.HeaderTs, ts)
	req.Header.Set(auth.HeaderNonce, n)
	req.Header.Set(auth.HeaderSig, strict.B64uEncode(ed25519.Sign(c.priv, auth.SigningBytes(method, uri, ts, n, body))))
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	return res
}

func (c *client) register() {
	c.t.Helper()
	h := sha256.Sum256(c.token)
	body, _ := json.Marshal(map[string]string{"sign_pub": strict.B64uEncode(c.pub), "delivery_hash": strict.B64uEncode(h[:])})
	res := c.signed("POST", "/v1/devices", body)
	res.Body.Close()
	if res.StatusCode != 201 {
		c.t.Fatalf("등록 = %d", res.StatusCode)
	}
}

// 실제 TCP 서버로 등록 → 보내기 → 가져오기 → ack 를 한 바퀴 돈다.
func TestEndToEndRealServer(t *testing.T) {
	addr, stop, stderr := startServer(t, withData(t, "-addr", "127.0.0.1:0"), runOpts{})
	alice, bob := newClient(t, addr), newClient(t, addr)
	alice.register()
	bob.register()
	body, _ := json.Marshal(map[string]any{"to": bob.id, "ttl": 3600, "body": strict.B64uEncode([]byte("sealed"))})
	req, _ := http.NewRequest("POST", "http://"+addr+"/v1/envelopes", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(auth.HeaderDelivery, strict.B64uEncode(bob.token))
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != 201 {
		t.Fatalf("보내기 = %v %v", res, err)
	}
	res.Body.Close()
	res = bob.signed("GET", "/v1/envelopes?after=0&limit=100", nil)
	var f struct {
		Envelopes []struct {
			ID   string `json:"id"`
			Body string `json:"body"`
		} `json:"envelopes"`
	}
	json.NewDecoder(res.Body).Decode(&f)
	res.Body.Close()
	if len(f.Envelopes) != 1 || f.Envelopes[0].Body != strict.B64uEncode([]byte("sealed")) {
		t.Fatalf("가져오기 = %+v", f)
	}
	ack, _ := json.Marshal(map[string][]string{"ids": {f.Envelopes[0].ID}})
	res = bob.signed("POST", "/v1/envelopes/ack", ack)
	b, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != 200 || string(b) != "{\"deleted\":1}\n" {
		t.Fatalf("ack = %d %s", res.StatusCode, b)
	}
	if err := stop(); err != nil {
		t.Fatal(err)
	}
	// 로그에 ID·토큰·주소가 없다.
	logs := stderr.String()
	for _, s := range []string{alice.id, bob.id, strict.B64uEncode(bob.token), "127.0.0.1:", "/v1"} {
		if strings.Contains(logs, s) {
			t.Errorf("로그에 %q:\n%s", s, logs)
		}
	}
}

func TestGracefulShutdown(t *testing.T) {
	args := withData(t, "-addr", "127.0.0.1:0")
	dbPath := args[1]
	addr, stop, stderr := startServer(t, args, runOpts{})
	c := newClient(t, addr)
	c.register()
	if err := stop(); err != nil {
		t.Fatal(err)
	}
	logs := stderr.String()
	// 종료 순서: http 멈춤 → 청소 멈춤 → checkpoint 뒤 DB 닫음
	i1 := strings.Index(logs, "http 멈춤")
	i2 := strings.Index(logs, "청소 멈춤")
	i3 := strings.Index(logs, "checkpoint 뒤 DB 닫음")
	if i1 < 0 || i2 < i1 || i3 < i2 {
		t.Fatalf("종료 순서가 다름:\n%s", logs)
	}
	// DB 가 닫혔고 checkpoint 로 WAL 이 비었다(파일이 없거나 0바이트).
	if fi, err := os.Stat(dbPath + "-wal"); err == nil && fi.Size() != 0 {
		t.Fatalf("WAL 이 남음: %d 바이트", fi.Size())
	}
	// 서버가 더는 받지 않는다.
	if _, err := net.DialTimeout("tcp", addr, time.Second); err == nil {
		t.Fatal("종료 뒤에도 접속됨")
	}
	// 같은 DB 로 다시 켜면 기기가 남아 있다(정상적으로 닫혔음).
	args2 := append([]string{}, args...)
	addr2, stop2, _ := startServer(t, args2, runOpts{})
	res := newClientWithKey(c, addr2).signed("GET", "/v1/envelopes", nil)
	res.Body.Close()
	if res.StatusCode != 200 {
		t.Fatalf("다시 켠 뒤 = %d", res.StatusCode)
	}
	stop2()
}

func newClientWithKey(c *client, addr string) *client {
	cc := *c
	cc.base = "http://" + addr
	return &cc
}

func TestDBFilePermissions(t *testing.T) {
	args := withData(t, "-addr", "127.0.0.1:0")
	dbPath, blobDir := args[1], args[3]
	addr, stop, _ := startServer(t, args, runOpts{})
	newClient(t, addr).register() // WAL·SHM 이 생기게
	for _, suf := range []string{"", "-wal", "-shm"} {
		fi, err := os.Stat(dbPath + suf)
		if err != nil {
			t.Fatalf("%s: %v", suf, err)
		}
		if fi.Mode().Perm() != 0o600 {
			t.Errorf("contact.db%s 권한 = %o", suf, fi.Mode().Perm())
		}
	}
	fi, err := os.Stat(blobDir)
	if err != nil || fi.Mode().Perm() != 0o700 {
		t.Fatalf("blob 폴더 = %v %v", fi, err)
	}
	stop()
}

func TestFixedErrorLog(t *testing.T) {
	var buf syncBuffer
	l := fixedErrorLog(slogTo(&buf))
	l.Printf("http: TLS handshake error from 203.0.113.9:4444: EOF")
	if s := buf.String(); strings.Contains(s, "203.0.113.9") || !strings.Contains(s, "http 내부 오류") {
		t.Fatalf("로그 = %q", s)
	}
}

func slogTo(w io.Writer) *slog.Logger { return slog.New(slog.NewTextHandler(w, nil)) }
