package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/ws"
)

// startHTTP 는 env 서버를 실제 TCP(127.0.0.1)로 띄운다(WebSocket 은 가로채기가 필요해서).
func (e *env) startHTTP(t *testing.T, tune func(*http.Server)) *httptest.Server {
	t.Helper()
	ts := httptest.NewUnstartedServer(e.srv)
	if tune != nil {
		tune(ts.Config)
	}
	ts.Start()
	t.Cleanup(func() {
		e.srv.CloseRealtime()
		ts.Close()
	})
	return ts
}

// wsHeaders 는 GET /v1/ws 서명 헤더다.
func (e *env) wsHeaders(d *device) http.Header {
	r := e.signedRequest(d, "GET", "/v1/ws", nil)
	h := http.Header{}
	for _, k := range []string{auth.HeaderDevice, auth.HeaderTs, auth.HeaderNonce, auth.HeaderSig} {
		h.Set(k, r.Header.Get(k))
	}
	return h
}

func dialWS(t *testing.T, ts *httptest.Server, h http.Header) (*websocket.Conn, *http.Response, error) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	url := "ws" + strings.TrimPrefix(ts.URL, "http") + "/v1/ws"
	c, res, err := websocket.Dial(ctx, url, &websocket.DialOptions{HTTPHeader: h, HTTPClient: ts.Client()})
	if c != nil {
		t.Cleanup(func() { c.CloseNow() })
	}
	return c, res, err
}

// openWS 는 연결하고 ready 를 받는다.
func (e *env) openWS(t *testing.T, ts *httptest.Server, d *device) *websocket.Conn {
	t.Helper()
	c, res, err := dialWS(t, ts, e.wsHeaders(d))
	if err != nil {
		code := 0
		if res != nil {
			code = res.StatusCode
		}
		t.Fatalf("연결 = %v (%d)", err, code)
	}
	m := readMsg(t, c, 5*time.Second)
	if m["t"] != "ready" || m["now"] != float64(e.clk.Now().UnixMilli()) {
		t.Fatalf("첫 메시지 = %v", m)
	}
	return c
}

func readMsg(t *testing.T, c *websocket.Conn, wait time.Duration) map[string]any {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), wait)
	defer cancel()
	typ, b, err := c.Read(ctx)
	if err != nil {
		t.Fatalf("읽기: %v", err)
	}
	if typ != websocket.MessageText {
		t.Fatalf("종류 = %v", typ)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatal(err)
	}
	return m
}

// expectNoMsg 는 wait 동안 메시지가 오지 않는지 본다.
func expectNoMsg(t *testing.T, c *websocket.Conn, wait time.Duration) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), wait)
	defer cancel()
	if _, b, err := c.Read(ctx); err == nil {
		t.Fatalf("오지 않아야 할 메시지: %s", b)
	}
}

func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("기다림 시간 초과: %s", what)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func TestWSRequiresSignature(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	// 서명 없음 → 업그레이드하지 않고 401 JSON.
	_, res, err := dialWS(t, ts, nil)
	if err == nil || res == nil || res.StatusCode != 401 {
		t.Fatalf("서명 없음 = %v", err)
	}
	expectError(t, res, 401, "bad_signature")
	// 틀린 서명.
	h := e.wsHeaders(bob)
	h.Set(auth.HeaderNonce, b64(randBytes(16)))
	_, res, _ = dialWS(t, ts, h)
	expectError(t, res, 401, "bad_signature")
	// 등록되지 않은 기기.
	_, res, _ = dialWS(t, ts, e.wsHeaders(newDevice(t)))
	expectError(t, res, 401, "unknown_device")
	// 같은 서명 헤더 재사용(재전송).
	h = e.wsHeaders(bob)
	c, _, err := dialWS(t, ts, h)
	if err != nil {
		t.Fatal(err)
	}
	c.CloseNow()
	_, res, _ = dialWS(t, ts, h)
	expectError(t, res, 401, "replay")
	// 업그레이드 헤더가 틀림 → 400 JSON(라이브러리의 text/plain 이 아님).
	r := e.signedRequest(bob, "GET", "/v1/ws", nil)
	r.Header.Set("Connection", "Upgrade")
	r.Header.Set("Upgrade", "websocket")
	r.Header.Set("Sec-WebSocket-Version", "8")
	r.Header.Set("Sec-WebSocket-Key", "dGhlIHNhbXBsZSBub25jZQ==")
	expectError(t, e.do(r), 400, "bad_request")
	r = e.signedRequest(bob, "GET", "/v1/ws", nil) // 업그레이드 헤더 없음
	expectError(t, e.do(r), 400, "bad_request")
	// 쿼리가 붙으면 400.
	r = e.signedRequest(bob, "GET", "/v1/ws?x=1", nil)
	expectError(t, e.do(r), 400, "bad_request")
	// GET 말고는 405.
	expectError(t, e.do(e.signedRequest(bob, "POST", "/v1/ws", nil)), 405, "method_not_allowed")
}

func TestWSRejectsOrigin(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	h := e.wsHeaders(bob)
	h.Set("Origin", "https://evil.example")
	_, res, err := dialWS(t, ts, h)
	if err == nil {
		t.Fatal("Origin 이 있는데 연결됨")
	}
	expectError(t, res, 400, "bad_request")
	// 같은 호스트 Origin 도 거절.
	h = e.wsHeaders(bob)
	h.Set("Origin", ts.URL)
	_, res, _ = dialWS(t, ts, h)
	expectError(t, res, 400, "bad_request")
}

func TestWSNotifyOnNewEnvelope(t *testing.T) {
	e := newEnv(t, nil)
	bob, carol := newDevice(t), newDevice(t)
	e.register(bob)
	e.register(carol)
	ts := e.startHTTP(t, nil)
	c := e.openWS(t, ts, bob)
	other := e.openWS(t, ts, carol)
	if res := e.send(bob, 3600, []byte("hi")); res.StatusCode != 201 {
		t.Fatal(res.StatusCode)
	}
	m := readMsg(t, c, 5*time.Second)
	if len(m) != 1 || m["t"] != "new" {
		t.Fatalf("알림 = %v", m)
	}
	// 다른 기기에는 오지 않는다.
	expectNoMsg(t, other, 300*time.Millisecond)
}

func TestWSCoalesce(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.WS.Coalesce = 500 * time.Millisecond })
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	c := e.openWS(t, ts, bob)
	// 시간은 첫 보내기 **전**부터 잰다. 묶음 시간은 첫 알림 때 시작하므로, 보내기 10번이 느린
	// CI(-race)에서 오래 걸려도 두 번째 알림은 이 시각에서 묶음 시간(500ms)보다 일찍 올 수 없다.
	// (전에는 보내기가 끝난 뒤부터 재서, 보내기에 300ms 넘게 걸리면 맞는 동작인데도 실패했다.)
	start := time.Now()
	for i := 0; i < 10; i++ {
		e.send(bob, 3600, []byte("x"))
	}
	// 첫 알림은 바로, 나머지 9개는 묶음 시간 뒤 한 번.
	readMsg(t, c, 5*time.Second)
	readMsg(t, c, 5*time.Second)
	if d := time.Since(start); d < 400*time.Millisecond {
		t.Fatalf("두 번째 알림이 너무 빨리 옴: %v", d)
	}
	expectNoMsg(t, c, 800*time.Millisecond)
}

func TestWSClientMessageCloses(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	// 앱이 데이터를 보냄 → 1008(닫기 프레임으로 정확히).
	c := dialRawWS(t, ts, e.wsHeaders(bob))
	c.writeFrame(opText, []byte("hello"))
	c.expectCloseCode(1008, 5*time.Second)
	waitFor(t, "연결 목록에서 빠짐", func() bool { return e.srv.Hub().Count() == 0 })

	// 정확히 1KiB 프레임은 한도 안이라 "데이터를 보냄" 1008.
	c = dialRawWS(t, ts, e.wsHeaders(bob))
	c.writeFrame(opBinary, make([]byte, ws.ReadLimit))
	c.expectCloseCode(1008, 5*time.Second)

	// 1KiB 를 넘는 프레임 → 1009.
	c = dialRawWS(t, ts, e.wsHeaders(bob))
	c.writeFrame(opBinary, make([]byte, ws.ReadLimit+1))
	c.expectCloseCode(1009, 5*time.Second)
	waitFor(t, "연결 목록에서 빠짐", func() bool { return e.srv.Hub().Count() == 0 })
}

// TestWSClientCloseEchoed: 앱이 먼저 1000 으로 닫으면 서버도 1000 으로 답한다.
func TestWSClientCloseEchoed(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	c := dialRawWS(t, ts, e.wsHeaders(bob))
	c.writeFrame(opClose, closePayload(1000))
	c.expectCloseCode(1000, 5*time.Second)
	waitFor(t, "연결 목록에서 빠짐", func() bool { return e.srv.Hub().Count() == 0 })
}

func TestWSMaxTwoConnections(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	c1 := dialRawWS(t, ts, e.wsHeaders(bob))
	c2 := e.openWS(t, ts, bob)
	c3 := e.openWS(t, ts, bob)
	// 가장 오래된 것(c1)이 4000 으로 닫힌다.
	c1.expectCloseCode(4000, 5*time.Second)
	waitFor(t, "기기 연결 2개", func() bool { return e.srv.Hub().DeviceCount(bob.id) == 2 })
	e.send(bob, 3600, []byte("x"))
	for _, c := range []*websocket.Conn{c2, c3} {
		if m := readMsg(t, c, 5*time.Second); m["t"] != "new" {
			t.Fatalf("알림 = %v", m)
		}
	}
}

func TestWSTotalLimit(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.WS.MaxTotal = 2 })
	a, b, c := newDevice(t), newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	e.register(c)
	ts := e.startHTTP(t, nil)
	e.openWS(t, ts, a)
	cb := e.openWS(t, ts, b)
	_, res, err := dialWS(t, ts, e.wsHeaders(c))
	if err == nil {
		t.Fatal("한도를 넘어 연결됨")
	}
	if res.StatusCode != 429 || res.Header.Get("Retry-After") == "" {
		t.Fatalf("한도 초과 = %d", res.StatusCode)
	}
	expectError(t, res, 429, "rate_limited")
	// 하나가 닫히면 자리가 생긴다.
	cb.Close(websocket.StatusNormalClosure, "")
	waitFor(t, "자리 생김", func() bool { return e.srv.Hub().Count() == 1 })
	e.openWS(t, ts, c)
}

func TestWSClosedOnDeviceDelete(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	c1 := dialRawWS(t, ts, e.wsHeaders(bob))
	c2 := dialRawWS(t, ts, e.wsHeaders(bob))
	if res := e.do(e.signedRequest(bob, "DELETE", "/v1/devices/me", nil)); res.StatusCode != 204 {
		t.Fatal(res.StatusCode)
	}
	// 두 연결 모두 4001.
	c1.expectCloseCode(4001, 5*time.Second)
	c2.expectCloseCode(4001, 5*time.Second)
	waitFor(t, "연결 목록에서 빠짐", func() bool { return e.srv.Hub().Count() == 0 })
}

// TestWSDeleteRaceClosesConn: 서명 확인 뒤 ~ Hub 목록에 넣기 전 사이에 기기가 지워져도
// (그때 CloseDevice 는 이 연결을 못 찾음) 연결이 4001 로 닫힌다(S1b 넓은 검정 2번).
func TestWSDeleteRaceClosesConn(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	e.srv.beforeWSServe = func() {
		// 기기 삭제(DELETE /v1/devices/me 와 같은 순서: DB 커밋 → DeviceDeleted).
		_, blobIDs, err := e.st.DeleteDevice(context.Background(), bob.id)
		if err != nil {
			t.Error(err)
		}
		e.srv.DeviceDeleted(bob.id, blobIDs)
	}
	nc := rawUpgrade(t, ts, e.wsHeaders(bob))
	// ready 없이 바로 닫기 프레임 4001.
	nc.expectCloseCode(4001, 5*time.Second)
	waitFor(t, "연결 목록에서 빠짐", func() bool { return e.srv.Hub().Count() == 0 })
}

func TestWSClosedOnShutdownAPI(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	c := dialRawWS(t, ts, e.wsHeaders(bob))
	e.srv.CloseRealtime()
	c.expectCloseCode(1001, 5*time.Second)
	// 닫는 중에는 새 연결을 받지 않는다(429).
	_, res, err := dialWS(t, ts, e.wsHeaders(bob))
	if err == nil || res.StatusCode != 429 {
		t.Fatalf("닫은 뒤 연결 = %v", err)
	}
}

// TestWSSurvivesServerTimeouts: http.Server 의 ReadTimeout·WriteTimeout 이 지나도 연결이 살아 있고 알림을 받는다.
func TestWSSurvivesServerTimeouts(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.WS.PingEvery = 150 * time.Millisecond })
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, func(s *http.Server) {
		s.ReadTimeout = 300 * time.Millisecond
		s.WriteTimeout = 300 * time.Millisecond
	})
	c := e.openWS(t, ts, bob)
	// 클라이언트도 읽고 있어야 ping 에 답한다.
	msgs := make(chan string, 4)
	go func() {
		for {
			_, b, err := c.Read(context.Background())
			if err != nil {
				close(msgs)
				return
			}
			msgs <- string(b)
		}
	}()
	time.Sleep(1200 * time.Millisecond) // 기한의 4배
	e.send(bob, 3600, []byte("x"))
	select {
	case m, ok := <-msgs:
		if !ok || m != `{"t":"new"}` {
			t.Fatalf("알림 = %q %v", m, ok)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("알림이 오지 않음")
	}
}

// TestWSPingTimeoutCloses: ping 에 답하지 않으면(읽지 않는 앱) PongWait 뒤 닫는다.
func TestWSPingTimeoutCloses(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.WS.PingEvery = 100 * time.Millisecond
		c.WS.PongWait = 200 * time.Millisecond
	})
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	e.openWS(t, ts, bob) // 그 뒤로 읽지 않음 → pong 이 나가지 않음
	waitFor(t, "무응답 연결 닫힘", func() bool { return e.srv.Hub().Count() == 0 })
}

// recNotifier 는 Notify 호출을 기록한다.
type recNotifier struct {
	mu    sync.Mutex
	calls []envCall
}

func (n *recNotifier) Notify(_ context.Context, id []byte, exp int64) error {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.calls = append(n.calls, envCall{append([]byte(nil), id...), exp})
	return nil
}

func (n *recNotifier) count() int {
	n.mu.Lock()
	defer n.mu.Unlock()
	return len(n.calls)
}

func TestNotifierCalledWhenNoWS(t *testing.T) {
	n := &recNotifier{}
	e := newEnv(t, func(c *Config) { c.Notifier = n })
	bob := newDevice(t)
	e.register(bob)
	ts := e.startHTTP(t, nil)
	res := e.send(bob, 3600, []byte("x"))
	var out struct {
		ExpiresAt int64 `json:"expires_at"`
	}
	decodeJSON(t, res, &out)
	waitFor(t, "Notify 불림", func() bool { return n.count() == 1 })
	n.mu.Lock()
	got := n.calls[0]
	n.mu.Unlock()
	if string(got.to) != string(bob.id) || got.expiresAt != out.ExpiresAt {
		t.Fatalf("Notify(%x, %d)", got.to, got.expiresAt)
	}
	// 실시간 연결이 있으면 Notify 대신 "new".
	c := e.openWS(t, ts, bob)
	e.send(bob, 3600, []byte("y"))
	if m := readMsg(t, c, 5*time.Second); m["t"] != "new" {
		t.Fatalf("알림 = %v", m)
	}
	if n.count() != 1 {
		t.Fatalf("연결이 있는데 Notify 가 불림: %d", n.count())
	}
}

// realSigned 는 서명한 요청을 실제 TCP 서버(ts)로 보낸다(같은 IP 127.0.0.1 에서).
func (e *env) realSigned(t *testing.T, ts *httptest.Server, d *device, method, uri string) *http.Response {
	t.Helper()
	r := e.signedRequest(d, method, uri, nil)
	req, err := http.NewRequest(method, ts.URL+uri, nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header = r.Header.Clone()
	res, err := ts.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	return res
}

// TestWSNotCountedInConcurrentPerIP: 열린 실시간 연결은 업그레이드 뒤 IP별 동시 처리 수에서 빠진다.
// 같은 IP 에서 연결이 동시 처리 한도보다 많이 열려 있어도, 그 기기의 가져오기·/healthz 는 된다(S1b 넓은 검정 1번).
func TestWSNotCountedInConcurrentPerIP(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.ConcurrentPerIP = 2 })
	devs := []*device{newDevice(t), newDevice(t), newDevice(t)}
	for _, d := range devs {
		e.register(d)
	}
	ts := e.startHTTP(t, nil)
	for _, d := range devs {
		e.openWS(t, ts, d) // 한도 2 보다 많은 3개
	}
	res, err := ts.Client().Get(ts.URL + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != 200 {
		t.Fatalf("/healthz = %d", res.StatusCode)
	}
	// ws 를 가진 기기 자신의 가져오기.
	res = e.realSigned(t, ts, devs[0], "GET", "/v1/envelopes")
	res.Body.Close()
	if res.StatusCode != 200 {
		t.Fatalf("가져오기 = %d", res.StatusCode)
	}
}

// TestWSPerIPLimit: IP별 열린 실시간 연결 수(max_ws_per_ip)를 넘으면 업그레이드 전에 429, 닫으면 자리가 돌아온다.
func TestWSPerIPLimit(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.WSPerIP = 2 })
	a, b, c := newDevice(t), newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	e.register(c)
	ts := e.startHTTP(t, nil)
	e.openWS(t, ts, a)
	cb := e.openWS(t, ts, b)
	_, res, err := dialWS(t, ts, e.wsHeaders(c))
	if err == nil {
		t.Fatal("IP 한도를 넘어 연결됨")
	}
	if res.Header.Get("Retry-After") != "1" {
		t.Fatalf("Retry-After = %q", res.Header.Get("Retry-After"))
	}
	expectError(t, res, 429, "rate_limited")
	if e.srv.Hub().Count() != 2 {
		t.Fatalf("거절된 연결이 서버 전체 자리를 씀: %d", e.srv.Hub().Count())
	}
	cb.Close(websocket.StatusNormalClosure, "")
	// IP 자리는 연결 처리가 완전히 끝난 뒤 돌아오므로 될 때까지 다시 해 본다.
	waitFor(t, "IP 자리 생김", func() bool {
		_, _, err := dialWS(t, ts, e.wsHeaders(c))
		return err == nil
	})
}

// TestWSMemoryPerConn: 연결 200개를 열고 늘어난 메모리(힙 + 고루틴 스택)를 200으로 나눈 값이 64KiB 이하.
// 같은 프로세스의 클라이언트 쪽 메모리까지 들어가므로 실제 서버 쪽은 이보다 적다.
func TestWSMemoryPerConn(t *testing.T) {
	if testing.Short() {
		t.Skip("짧은 시험에서는 건너뜀")
	}
	const n = 200
	e := newEnv(t, func(c *Config) {
		c.Limits.ConcurrentPerIP = n + 10
		c.Limits.WSPerIP = n + 10
		c.Limits.Signed = ratelimit.Rule{Count: 10_000, Window: time.Minute}
	})
	devs := make([]*device, n/2)
	for i := range devs {
		devs[i] = newDevice(t)
		e.register(devs[i])
	}
	ts := e.startHTTP(t, nil)
	// 연결 하나를 미리 열고 닫아 처음 한 번 드는 메모리(라이브러리 초기화 등)를 빼고 잰다.
	e.openWS(t, ts, devs[0]).CloseNow()
	waitFor(t, "빈 목록", func() bool { return e.srv.Hub().Count() == 0 })

	measure := func() uint64 {
		runtime.GC()
		runtime.GC()
		var m runtime.MemStats
		runtime.ReadMemStats(&m)
		return m.HeapAlloc + m.StackInuse
	}
	before := measure()
	conns := make([]*websocket.Conn, 0, n)
	for i := 0; i < n; i++ {
		conns = append(conns, e.openWS(t, ts, devs[i/2]))
	}
	after := measure()
	if e.srv.Hub().Count() != n {
		t.Fatalf("열린 연결 = %d", e.srv.Hub().Count())
	}
	per := (int64(after) - int64(before)) / n
	t.Logf("연결 하나당 ≈ %d 바이트 (서버+클라이언트)", per)
	if per > 64<<10 {
		t.Fatalf("연결 하나당 %d 바이트 > 64KiB", per)
	}
	for _, c := range conns {
		c.CloseNow()
	}
}

// 이 파일의 시험들이 ws 패키지 기본값과 맞는지(문서와 같은 값).
func TestWSDefaults(t *testing.T) {
	if ws.DefaultPingEvery != 30*time.Second || ws.DefaultPongWait != 60*time.Second ||
		ws.DefaultCoalesce != time.Second || ws.DefaultMaxPerDevice != 2 || ws.DefaultMaxTotal != 2000 || ws.ReadLimit != 1024 {
		t.Fatal("PROTOCOL 3.4 기본값과 다름")
	}
}
