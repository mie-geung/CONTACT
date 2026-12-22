package push_test

// 배달 고루틴(ws.Dispatcher)과 함께 보는 시험. ws 가 push 를 가져다 쓰므로 바깥 시험 패키지에 둔다.

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/pem"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/push"
	"github.com/mie-geung/contact/server/internal/ws"
)

const extTok = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

type extStore struct {
	mu   sync.Mutex
	toks map[string]string
}

func (s *extStore) Push(_ context.Context, id []byte) (string, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if t, ok := s.toks[string(id)]; ok {
		return "apns", t, nil
	}
	return "", "", nil
}

func (s *extStore) ClearPushIf(context.Context, []byte, string, string) (bool, error) {
	return false, nil
}

// extRig 는 가짜 APNs(handle 이 막을 수 있음) + push.Service + Hub + Dispatcher 다.
type extRig struct {
	apnsCount atomic.Int32
	svc       *push.Service
	hub       *ws.Hub
	disp      *ws.Dispatcher
	clk       *clock.Fake
}

func newExtRig(t *testing.T, hold <-chan struct{}) *extRig {
	t.Helper()
	r := &extRig{clk: clock.NewFake(time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC))}
	apns := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, rq *http.Request) {
		r.apnsCount.Add(1)
		if hold != nil {
			select {
			case <-hold:
			case <-rq.Context().Done():
			}
		}
	}))
	apns.EnableHTTP2 = true
	apns.StartTLS()
	t.Cleanup(apns.Close)
	roots := x509.NewCertPool()
	roots.AddCert(apns.Certificate())

	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(k)
	keyPath := filepath.Join(t.TempDir(), "apns.p8")
	os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)

	st := &extStore{toks: map[string]string{}}
	for i := range 8 {
		st.toks[string(dev(byte(i)))] = extTok
	}
	svc, err := push.NewWithAPNsForTest(push.Options{
		Settings: push.Settings{APNSKeyPath: keyPath, APNSKeyID: "ABCDE12345", APNSTeamID: "TEAM123456", APNSTopic: "app.mie.connect"},
		Store:    st, Clock: r.clk,
	}, apns.URL, roots)
	if err != nil {
		t.Fatal(err)
	}
	r.svc = svc
	r.hub = ws.NewHub(ws.Options{}, r.clk, nil)
	r.disp = ws.NewDispatcher(r.hub, svc, 0, nil)
	// 종료 순서: 배달 → 알림 → 연결.
	t.Cleanup(func() {
		r.disp.Stop()
		svc.Stop()
		r.hub.CloseAll()
	})
	return r
}

func dev(b byte) []byte { return []byte(strings.Repeat(string(rune('A'+b)), 16)) }

// connect 는 기기 id 로 실시간 연결을 하나 열고 ready 를 읽은 연결을 돌려준다.
func (r *extRig) connect(t *testing.T, id []byte) *websocket.Conn {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, rq *http.Request) {
		if !r.hub.Reserve() {
			http.Error(w, "full", 429)
			return
		}
		c, err := websocket.Accept(w, rq, nil)
		if err != nil {
			r.hub.Unreserve()
			return
		}
		r.hub.Serve(c, id, nil)
	}))
	t.Cleanup(srv.Close)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.CloseNow() })
	if _, msg, err := c.Read(ctx); err != nil || !strings.Contains(string(msg), `"ready"`) {
		t.Fatalf("ready = %s %v", msg, err)
	}
	// Hub 목록에 들어갈 때까지.
	for r.hub.DeviceCount(id) == 0 {
		time.Sleep(time.Millisecond)
	}
	return c
}

func readNew(t *testing.T, c *websocket.Conn, within time.Duration) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), within)
	defer cancel()
	_, msg, err := c.Read(ctx)
	if err != nil || string(msg) != `{"t":"new"}` {
		t.Fatalf("new 신호 = %s %v (%v 안에)", msg, err, within)
	}
}

// TestNotifyDoesNotBlock(배달 고루틴): 가짜 APNs 가 응답을 붙잡고 있어도, 그 뒤에 온 다른 기기의
// 실시간 "new" 신호는 늦지 않는다(Notify 가 Apple 응답을 기다리지 않으므로).
func TestNotifyDoesNotBlock(t *testing.T) {
	hold := make(chan struct{})
	defer close(hold)
	r := newExtRig(t, hold)
	online := dev(7)
	c := r.connect(t, online)
	exp := r.clk.Now().Add(time.Hour).UnixMilli()
	// 연결 없는 기기 다섯 → 알림(가짜 APNs 가 붙잡음).
	for i := range 5 {
		r.disp.Enqueue(dev(byte(i)), exp)
	}
	deadline := time.Now().Add(5 * time.Second)
	for r.apnsCount.Load() < 4 { // 일꾼 4개가 모두 붙잡힘
		if time.Now().After(deadline) {
			t.Fatalf("APNs 요청 수 = %d", r.apnsCount.Load())
		}
		time.Sleep(time.Millisecond)
	}
	start := time.Now()
	r.disp.Enqueue(online, exp)
	readNew(t, c, 2*time.Second)
	if d := time.Since(start); d > time.Second {
		t.Fatalf("실시간 new 가 %v 늦음", d)
	}
}

// TestNoPushWhenWSConnected: 받는 기기에 실시간 연결이 있으면 알림을 보내지 않고 "new" 만 보낸다.
func TestNoPushWhenWSConnected(t *testing.T) {
	r := newExtRig(t, nil)
	online := dev(3)
	c := r.connect(t, online)
	exp := r.clk.Now().Add(time.Hour).UnixMilli()
	r.disp.Enqueue(online, exp)
	readNew(t, c, 2*time.Second)
	// 비교용: 연결 없는 기기는 알림이 간다.
	r.disp.Enqueue(dev(4), exp)
	deadline := time.Now().Add(5 * time.Second)
	for r.apnsCount.Load() < 1 {
		if time.Now().After(deadline) {
			t.Fatal("연결 없는 기기에 알림이 가지 않음")
		}
		time.Sleep(time.Millisecond)
	}
	time.Sleep(50 * time.Millisecond)
	if n := r.apnsCount.Load(); n != 1 {
		t.Fatalf("APNs 요청 수 = %d, want 1(연결된 기기는 보내지 않음)", n)
	}
}
