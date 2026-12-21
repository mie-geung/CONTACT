package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/blob"
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// syncBuf 는 여러 고루틴이 같이 써도 안전한 버퍼다(로그 확인용).
type syncBuf struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (b *syncBuf) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.Write(p)
}

func (b *syncBuf) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

type envCall struct {
	to        []byte
	expiresAt int64
}

// env 는 실제 SQLite(임시 폴더)와 가짜 시계로 띄운 API 서버다.
type env struct {
	t     testing.TB
	srv   *Server
	st    *store.Store
	clk   *clock.Fake
	logs  *syncBuf
	blobs *blob.Store

	mu        sync.Mutex
	enveloped []envCall
	deleted   [][]byte
}

func newEnv(t testing.TB, mutate func(*Config)) *env {
	t.Helper()
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "contact.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close(context.Background()) })
	e := &env{t: t, st: st, clk: clock.NewFake(fakeNow), logs: &syncBuf{}}
	blobs, err := blob.Open(filepath.Join(t.TempDir(), "blobs"), nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := blobs.Reconcile(nil); err != nil {
		t.Fatal(err)
	}
	e.blobs = blobs
	cfg := Config{
		Clock: e.clk,
		Store: st,
		Blobs: blobs,
		Log:   slog.New(slog.NewTextHandler(e.logs, &slog.HandlerOptions{Level: slog.LevelInfo})),
		OnEnvelope: func(to []byte, exp int64) {
			e.mu.Lock()
			defer e.mu.Unlock()
			e.enveloped = append(e.enveloped, envCall{append([]byte{}, to...), exp})
		},
		OnDeviceDeleted: func(id []byte, _ [][]byte) {
			e.mu.Lock()
			defer e.mu.Unlock()
			e.deleted = append(e.deleted, append([]byte{}, id...))
		},
	}
	if mutate != nil {
		mutate(&cfg)
	}
	e.srv = New(cfg)
	// 등록 순서의 반대로 불린다: 실시간 연결·배달 고루틴을 DB 닫기 전에 멈춘다.
	t.Cleanup(func() {
		e.srv.CloseRealtime()
		e.srv.StopDispatcher()
	})
	return e
}

// device 는 시험용 앱 기기 하나(열쇠·배달 토큰)다.
type device struct {
	pub   ed25519.PublicKey
	priv  ed25519.PrivateKey
	id    []byte
	idStr string
	token []byte
}

func newDevice(t testing.TB) *device {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	id := auth.DeviceIDFromPub(pub)
	tok := make([]byte, 32)
	_, _ = rand.Read(tok)
	return &device{pub, priv, id[:], strict.B64uEncode(id[:]), tok}
}

func (d *device) hash() []byte {
	h := sha256.Sum256(d.token)
	return h[:]
}

func b64(b []byte) string { return strict.B64uEncode(b) }

// signedRequest 는 지금 가짜 시각으로 서명한 요청을 만든다.
func (e *env) signedRequest(d *device, method, uri string, body []byte) *http.Request {
	return e.signedRequestAt(d, method, uri, body, e.clk.Now().UnixMilli())
}

func (e *env) signedRequestAt(d *device, method, uri string, body []byte, ts int64) *http.Request {
	var rd io.Reader
	if body != nil {
		rd = bytes.NewReader(body)
	}
	r := httptest.NewRequest(method, uri, rd)
	if body != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	nonce := make([]byte, 16)
	_, _ = rand.Read(nonce)
	tsStr := strconv.FormatInt(ts, 10)
	n := b64(nonce)
	sig := ed25519.Sign(d.priv, auth.SigningBytes(method, uri, tsStr, n, body))
	r.Header.Set(auth.HeaderDevice, d.idStr)
	r.Header.Set(auth.HeaderTs, tsStr)
	r.Header.Set(auth.HeaderNonce, n)
	r.Header.Set(auth.HeaderSig, b64(sig))
	return r
}

func (e *env) do(r *http.Request) *http.Response {
	rec := httptest.NewRecorder()
	e.srv.ServeHTTP(rec, r)
	return rec.Result()
}

func (e *env) registerReq(d *device) *http.Request {
	body, _ := json.Marshal(map[string]string{"sign_pub": b64(d.pub), "delivery_hash": b64(d.hash())})
	return e.signedRequest(d, "POST", "/v1/devices", body)
}

// register 는 기기를 등록하고 201/200 이 아니면 시험을 멈춘다.
func (e *env) register(d *device) {
	e.t.Helper()
	r := e.registerReq(d)
	r.RemoteAddr = randomIP()
	res := e.do(r)
	if res.StatusCode != 201 && res.StatusCode != 200 {
		e.t.Fatalf("등록 = %d %s", res.StatusCode, bodyOf(e.t, res))
	}
}

func randomIP() string {
	b := make([]byte, 4)
	_, _ = rand.Read(b)
	return strconv.Itoa(int(b[0]%200)+10) + "." + strconv.Itoa(int(b[1])) + "." + strconv.Itoa(int(b[2])) + "." + strconv.Itoa(int(b[3])) + ":1234"
}

func sendBody(to *device, ttl int64, payload []byte) []byte {
	b, _ := json.Marshal(map[string]any{"to": to.idStr, "ttl": ttl, "body": b64(payload)})
	return b
}

// sendReq 는 봉투 보내기 요청(배달 토큰)을 만든다.
func sendReq(token []byte, body []byte) *http.Request {
	return sendReqURI("/v1/envelopes", token, body)
}

func sendReqURI(uri string, token []byte, body []byte) *http.Request {
	r := httptest.NewRequest("POST", uri, bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	if token != nil {
		r.Header.Set(auth.HeaderDelivery, b64(token))
	}
	return r
}

func (e *env) send(to *device, ttl int64, payload []byte) *http.Response {
	return e.do(sendReq(to.token, sendBody(to, ttl, payload)))
}

type fetched struct {
	Now       int64         `json:"now"`
	Envelopes []envelopeOut `json:"envelopes"`
	More      bool          `json:"more"`
}

func (e *env) fetch(d *device, uri string) (int, fetched) {
	e.t.Helper()
	res := e.do(e.signedRequest(d, "GET", uri, nil))
	var f fetched
	if res.StatusCode == 200 {
		decodeJSON(e.t, res, &f)
	}
	return res.StatusCode, f
}

func (e *env) ack(d *device, ids ...string) *http.Response {
	body, _ := json.Marshal(map[string][]string{"ids": ids})
	return e.do(e.signedRequest(d, "POST", "/v1/envelopes/ack", body))
}

func bodyOf(t testing.TB, res *http.Response) string {
	t.Helper()
	defer res.Body.Close()
	b, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func decodeJSON(t testing.TB, res *http.Response, v any) {
	t.Helper()
	defer res.Body.Close()
	if err := json.NewDecoder(res.Body).Decode(v); err != nil {
		t.Fatal(err)
	}
}

// expectError 는 상태와 오류 코드를 확인한다.
func expectError(t testing.TB, res *http.Response, status int, code string) {
	t.Helper()
	body := bodyOf(t, res)
	if res.StatusCode != status {
		t.Fatalf("상태 = %d, want %d (본문 %s)", res.StatusCode, status, body)
	}
	var v map[string]any
	if err := json.Unmarshal([]byte(body), &v); err != nil {
		t.Fatalf("JSON 아님: %q", body)
	}
	if v["error"] != code {
		t.Fatalf("오류 코드 = %v, want %s", v["error"], code)
	}
	if ct := res.Header.Get("Content-Type"); ct != "application/json" {
		t.Fatalf("Content-Type = %q", ct)
	}
}

func advance(e *env, d time.Duration) { e.clk.Advance(d) }

// cloneWithBody 는 헤더까지 똑같은 요청을 다시 만든다(재전송 시험용).
func cloneWithBody(r *http.Request, body []byte) *http.Request {
	r2 := r.Clone(context.Background())
	r2.Body = io.NopCloser(bytes.NewReader(body))
	r2.ContentLength = int64(len(body))
	return r2
}

func mustAddr(s string) netip.Addr { return netip.MustParseAddr(s) }
