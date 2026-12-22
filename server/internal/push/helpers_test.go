package push

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// 시험 공통: 가짜 Apple·Google 서버(HTTP/2 TLS), 메모리 Store, 열쇠 파일.

var t0 = time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC)

const (
	testKeyID  = "ABCDE12345"
	testTeamID = "TEAM123456"
	testTopic  = "app.mie.connect"
	testEmail  = "push@contact-test.iam.gserviceaccount.com"
	testProj   = "contact-test"
	// 기기 토큰(16진)과 FCM 토큰.
	apnsTok = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
	fcmTok  = "fcm-token_abc:DEF-123"
)

var (
	ecOnce sync.Once
	ecKey  *ecdsa.PrivateKey
	rsOnce sync.Once
	rsKey  *rsa.PrivateKey
)

func testEC(t testing.TB) *ecdsa.PrivateKey {
	ecOnce.Do(func() {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		ecKey = k
	})
	return ecKey
}

func testRSA(t testing.TB) *rsa.PrivateKey {
	rsOnce.Do(func() {
		k, err := rsa.GenerateKey(rand.Reader, 2048)
		if err != nil {
			t.Fatal(err)
		}
		rsKey = k
	})
	return rsKey
}

func pkcs8PEM(t testing.TB, k any) []byte {
	der, err := x509.MarshalPKCS8PrivateKey(k)
	if err != nil {
		t.Fatal(err)
	}
	return pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
}

func writeSecret(t testing.TB, name string, data []byte, mode os.FileMode) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(p, mode); err != nil {
		t.Fatal(err)
	}
	return p
}

// serviceAccountJSON 은 가짜 서비스 계정 JSON 이다. mutate 로 필드를 바꿀 수 있다.
func serviceAccountJSON(t testing.TB, mutate func(map[string]any)) []byte {
	m := map[string]any{
		"type":           "service_account",
		"project_id":     testProj,
		"private_key_id": "abc",
		"private_key":    string(pkcs8PEM(t, testRSA(t))),
		"client_email":   testEmail,
		"client_id":      "1234",
		"auth_uri":       "https://accounts.google.com/o/oauth2/auth",
		"token_uri":      googleTokenURI,
	}
	if mutate != nil {
		mutate(m)
	}
	b, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

// memStore 는 메모리 Store 다.
type memStore struct {
	mu   sync.Mutex
	toks map[string][2]string
	// onClear 는 ClearPushIf 가 불릴 때마다 알린다(시험 동기화).
	clears int
}

func newMemStore() *memStore { return &memStore{toks: map[string][2]string{}} }

func (m *memStore) set(id []byte, kind, tok string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.toks[string(id)] = [2]string{kind, tok}
}

func (m *memStore) Push(_ context.Context, id []byte) (string, string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v := m.toks[string(id)]
	return v[0], v[1], nil
}

func (m *memStore) ClearPushIf(_ context.Context, id []byte, kind, tok string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.clears++
	if v, ok := m.toks[string(id)]; ok && v == [2]string{kind, tok} {
		delete(m.toks, string(id))
		return true, nil
	}
	return false, nil
}

func (m *memStore) get(id []byte) [2]string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.toks[string(id)]
}

func (m *memStore) clearCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.clears
}

// captured 는 가짜 서버가 받은 요청 하나다.
type captured struct {
	path   string
	proto  string
	header http.Header
	body   []byte
}

// fakeServer 는 HTTP/2 TLS 가짜 서버다. handle 이 응답을 정한다(nil 이면 200).
type fakeServer struct {
	srv  *httptest.Server
	mu   sync.Mutex
	reqs []captured
	// handle 은 요청 번호(0부터)와 요청을 받아 상태·본문을 정한다.
	handle func(n int, r *http.Request, body []byte) (int, string)
}

func newFake(t testing.TB, handle func(n int, r *http.Request, body []byte) (int, string)) *fakeServer {
	f := &fakeServer{handle: handle}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var buf bytes.Buffer
		buf.ReadFrom(r.Body)
		f.mu.Lock()
		n := len(f.reqs)
		f.reqs = append(f.reqs, captured{path: r.URL.Path, proto: r.Proto, header: r.Header.Clone(), body: buf.Bytes()})
		h := f.handle
		f.mu.Unlock()
		status, body := http.StatusOK, ""
		if h != nil {
			status, body = h(n, r, buf.Bytes())
		}
		if status == 0 {
			return // 핸들러가 직접 씀
		}
		w.WriteHeader(status)
		w.Write([]byte(body))
	}))
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeServer) requests() []captured {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]captured(nil), f.reqs...)
}

func (f *fakeServer) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.reqs)
}

// pool 은 가짜 서버들의 인증서만 믿는 묶음이다.
func pool(servers ...*fakeServer) *x509.CertPool {
	p := x509.NewCertPool()
	for _, s := range servers {
		p.AddCert(s.srv.Certificate())
	}
	return p
}

// syncBuf 는 여러 고루틴이 쓰는 로그 버퍼다.
type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (b *syncBuf) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.b.Write(p)
}

func (b *syncBuf) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.b.String()
}

// rig 는 시험 한 벌: 가짜 APNs·OAuth·FCM, 서비스, 가짜 시계, 메모리 Store, 로그.
type rig struct {
	t     *testing.T
	apns  *fakeServer
	oauth *fakeServer
	fcm   *fakeServer
	svc   *Service
	clk   *clock.Fake
	st    *memStore
	log   *syncBuf
}

type rigOpts struct {
	apns, oauth, fcm func(n int, r *http.Request, body []byte) (int, string)
	maxDevices       int
	queue, workers   int
	noFCM            bool
}

// okOAuth 는 정상 OAuth 응답이다(접근 토큰 "ya29.n<번호>").
func okOAuth(n int, _ *http.Request, _ []byte) (int, string) {
	return 200, `{"access_token":"ya29.n` + string(rune('0'+n%10)) + `","expires_in":3600,"token_type":"Bearer"}`
}

func newRig(t *testing.T, o rigOpts) *rig {
	t.Helper()
	if o.oauth == nil {
		o.oauth = okOAuth
	}
	r := &rig{t: t, clk: clock.NewFake(t0), st: newMemStore(), log: &syncBuf{}}
	r.apns = newFake(t, o.apns)
	r.oauth = newFake(t, o.oauth)
	r.fcm = newFake(t, o.fcm)
	ep := endpoints{
		apnsProd:    r.apns.srv.URL,
		apnsSandbox: r.apns.srv.URL + "/sandbox",
		fcmSend:     r.fcm.srv.URL,
		oauth:       r.oauth.srv.URL + "/token",
		rootCAs:     pool(r.apns, r.oauth, r.fcm),
	}
	s := Settings{
		APNSKeyPath: writeSecret(t, "apns.p8", pkcs8PEM(t, testEC(t)), 0o600),
		APNSKeyID:   testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic,
	}
	if !o.noFCM {
		s.FCMCredentialsPath = writeSecret(t, "fcm.json", serviceAccountJSON(t, nil), 0o600)
	}
	svc, err := newService(Options{
		Settings: s, Store: r.st, Clock: r.clk,
		Log:        slog.New(slog.NewTextHandler(r.log, nil)),
		MaxDevices: o.maxDevices, QueueSize: o.queue, Workers: o.workers,
	}, ep)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(svc.Stop)
	r.svc = svc
	return r
}

// notifyAndWait 는 Notify 하고, 대기열에 들어갔으면 일꾼이 끝낼 때까지 기다린다. 넣었으면 true.
func (r *rig) notifyAndWait(id []byte, expiresAt int64) bool {
	r.t.Helper()
	h, q := r.svc.handled.Load(), r.svc.queued.Load()
	r.svc.Notify(context.Background(), id, expiresAt)
	if r.svc.queued.Load() == q {
		return false
	}
	r.waitHandled(h + 1)
	return true
}

func (r *rig) waitHandled(n int64) {
	r.t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for r.svc.handled.Load() < n {
		if time.Now().After(deadline) {
			r.t.Fatalf("일꾼이 %d 개를 끝내지 않음(지금 %d)", n, r.svc.handled.Load())
		}
		time.Sleep(2 * time.Millisecond)
	}
}

// exp 는 지금부터 d 뒤 만료 시각(ms)이다.
func (r *rig) exp(d time.Duration) int64 { return r.clk.Now().Add(d).UnixMilli() }

func devID(b byte) []byte { return bytes.Repeat([]byte{b}, 16) }
