package api

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/store"
)

func TestNoRequestLogging(t *testing.T) {
	e := newEnv(t, nil)
	a, b := newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	put, _ := json.Marshal(map[string]string{"kind": "fcm", "token": "PUSHTOKEN-SECRET"})
	e.do(e.signedRequest(a, "PUT", "/v1/devices/me/push", put))
	e.send(a, 3600, []byte("BODY-SECRET"))
	_, f := e.fetch(a, "/v1/envelopes?after=0&limit=10")
	e.ack(a, f.Envelopes[0].ID)
	// 여러 오류도 낸다.
	bad := e.signedRequest(a, "GET", "/v1/envelopes", nil)
	nonce := bad.Header.Get(auth.HeaderNonce)
	e.do(bad.Clone(context.Background()))
	e.do(bad.Clone(context.Background())) // replay
	e.do(sendReq(b.token, sendBody(a, 3600, []byte("x"))))
	e.do(httptest.NewRequest("GET", "/v1/nope", nil))
	cl := &store.Cleaner{Store: e.st, Clock: e.clk, Log: e.srv.log}
	cl.CleanupOnce(context.Background(), e.clk.Now())
	// 저장소를 닫아 내부 오류(500)를 일부러 낸다.
	e.st.Close(context.Background())
	res := e.do(e.signedRequest(b, "GET", "/v1/envelopes", nil))
	expectError(t, res, 500, "internal")

	logs := e.logs.String()
	if !strings.Contains(logs, "내부 오류") || !strings.Contains(logs, "op=get_device") {
		t.Fatalf("오류 종류는 남아야 함: %q", logs)
	}
	for _, secret := range []string{
		a.idStr, b.idStr, b64(a.token), b64(b.token), b64(a.pub), f.Envelopes[0].ID, nonce,
		"192.0.2.1", "/v1", "/healthz", "BODY-SECRET", b64([]byte("BODY-SECRET")), "PUSHTOKEN-SECRET",
	} {
		if strings.Contains(logs, secret) {
			t.Errorf("로그에 %q 가 있음:\n%s", secret, logs)
		}
	}
}

func TestPanicRecovered(t *testing.T) {
	var buf syncBuf
	logger := slog.New(slog.NewTextHandler(&buf, nil))
	h := commonHeaders(clock.NewFake(fakeNow), recoverPanicLog(logger, http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		panic("PANIC-VALUE-WITH-SECRET")
	})))
	r := httptest.NewRequest("POST", "/v1/secret-path?q=SECRETQ", strings.NewReader("BODY"))
	r.RemoteAddr = "203.0.113.77:1234"
	res := do2(h, r)
	expectError(t, res, 500, "internal")
	checkCommonHeaders(t, res)
	logs := buf.String()
	if !strings.Contains(logs, "panic") || !strings.Contains(logs, "goroutine") {
		t.Fatalf("panic 과 스택이 남아야 함: %q", logs)
	}
	for _, s := range []string{"PANIC-VALUE-WITH-SECRET", "secret-path", "SECRETQ", "203.0.113.77", "BODY"} {
		if strings.Contains(logs, s) {
			t.Errorf("로그에 %q", s)
		}
	}
}

func do2(h http.Handler, r *http.Request) *http.Response {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, r)
	return rec.Result()
}

func TestSecurityHeadersEverywhere(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	reqs := map[string]*http.Request{
		"healthz":   httptest.NewRequest("GET", "/healthz", nil),
		"404":       httptest.NewRequest("GET", "/v1/nope", nil),
		"405":       httptest.NewRequest("GET", "/v1/devices", nil),
		"400 쿼리":    e.signedRequest(d, "GET", "/v1/envelopes?x=1", nil),
		"401":       httptest.NewRequest("GET", "/v1/envelopes", nil),
		"415":       sendReqCT("text/plain"),
		"200 가져오기":  e.signedRequest(d, "GET", "/v1/envelopes", nil),
		"201 보내기":   sendReq(d.token, sendBody(d, 3600, []byte("x"))),
		"204 push":  e.signedRequest(d, "DELETE", "/v1/devices/me/push", nil),
		"404 토큰":    sendReq(make([]byte, 32), sendBody(d, 3600, []byte("x"))),
		"413":       e.signedRequest(d, "DELETE", "/v1/devices/me/push", []byte("x")),
		"absolute":  absoluteReq(),
		"unclean":   httptest.NewRequest("GET", "/v1//envelopes", nil),
		"HEAD 405":  httptest.NewRequest("HEAD", "/v1/envelopes", nil),
		"PUT 405":   httptest.NewRequest("PUT", "/v1/envelopes/ack", nil),
		"trailing/": httptest.NewRequest("GET", "/v1/envelopes/", nil),
	}
	for name, r := range reqs {
		t.Run(name, func(t *testing.T) {
			res := e.do(r)
			checkCommonHeaders(t, res)
			if res.StatusCode >= 400 && res.Header.Get("Content-Type") != "application/json" {
				t.Errorf("오류인데 JSON 이 아님: %d %q", res.StatusCode, res.Header.Get("Content-Type"))
			}
			if strings.Contains(strings.ToLower(bodyOf(t, res)), "<html") {
				t.Error("HTML 을 보냄")
			}
		})
	}
	// 429 도
	cf := newEnv(t, func(c *Config) { c.Limits.ConcurrentPerIP = 1 })
	cf.srv.conc.Acquire(cf.srv.keyer.IPKey(mustAddr("192.0.2.1")))
	res := cf.do(httptest.NewRequest("GET", "/healthz", nil))
	checkCommonHeaders(t, res)
	expectError(t, res, 429, "rate_limited")
}

func sendReqCT(ct string) *http.Request {
	r := sendReq(nil, []byte("{}"))
	r.Header.Set("Content-Type", ct)
	return r
}

func absoluteReq() *http.Request {
	r := httptest.NewRequest("GET", "/v1/envelopes", nil)
	r.RequestURI = "http://example.com/v1/envelopes"
	return r
}

func TestAbsoluteFormRequestRejectedAPI(t *testing.T) {
	e := newEnv(t, nil)
	expectError(t, e.do(absoluteReq()), 400, "bad_request")
}

func TestMethodNotAllowedJSON(t *testing.T) {
	e := newEnv(t, nil)
	cases := map[string]string{
		"GET /v1/devices":         "POST",
		"POST /v1/devices/me":     "DELETE",
		"GET /v1/devices/me/push": "DELETE, PUT",
		"DELETE /v1/envelopes":    "GET, POST",
		"GET /v1/envelopes/ack":   "POST",
		"POST /healthz":           "GET, HEAD",
	}
	for c, allow := range cases {
		m, p, _ := strings.Cut(c, " ")
		res := e.do(httptest.NewRequest(m, p, nil))
		if got := res.Header.Get("Allow"); got != allow {
			t.Errorf("%s Allow = %q, want %q", c, got, allow)
		}
		expectError(t, res, 405, "method_not_allowed")
	}
}
