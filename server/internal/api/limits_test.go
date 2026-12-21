package api

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/ratelimit"
)

func retryAfter(t *testing.T, res *http.Response) int {
	t.Helper()
	n, err := strconv.Atoi(res.Header.Get("Retry-After"))
	if err != nil || n < 1 {
		t.Fatalf("Retry-After = %q", res.Header.Get("Retry-After"))
	}
	return n
}

func TestRateLimitPerIP(t *testing.T) {
	e := newEnv(t, nil)
	// 등록: IP당 10회/시간
	for i := 0; i < 10; i++ {
		r := e.registerReq(newDevice(t))
		r.RemoteAddr = "198.51.100.7:1000"
		if res := e.do(r); res.StatusCode != 201 {
			t.Fatalf("%d번째 등록 = %d", i, res.StatusCode)
		}
	}
	r := e.registerReq(newDevice(t))
	r.RemoteAddr = "198.51.100.7:2000" // 포트가 달라도 같은 IP
	res := e.do(r)
	if ra := retryAfter(t, res); ra != 360 {
		t.Errorf("Retry-After = %d, want 360", ra)
	}
	expectError(t, res, 429, "rate_limited")
	r = e.registerReq(newDevice(t))
	r.RemoteAddr = "198.51.100.8:1000"
	if res := e.do(r); res.StatusCode != 201 {
		t.Fatalf("다른 IP = %d", res.StatusCode)
	}

	// 봉투: IP당 120회/분
	to := newDevice(t)
	e.register(to)
	for i := 0; i < 120; i++ {
		if res := e.send(to, 3600, []byte("x")); res.StatusCode != 201 {
			t.Fatalf("%d번째 보내기 = %d", i, res.StatusCode)
		}
	}
	res = e.send(to, 3600, []byte("x"))
	retryAfter(t, res)
	expectError(t, res, 429, "rate_limited")
	// IP 제한은 해석보다 먼저: 엉터리 요청도 429
	expectError(t, e.do(sendReq(nil, []byte("junk"))), 429, "rate_limited")
	advance(e, time.Second)
	if res := e.send(to, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatalf("1초 뒤 = %d", res.StatusCode)
	}
}

func TestRateLimitSignedPerDevice(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Signed = ratelimit.Rule{Count: 3, Window: time.Minute} })
	a, b := newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	for i := 0; i < 3; i++ {
		if code, _ := e.fetch(a, "/v1/envelopes"); code != 200 {
			t.Fatalf("%d = %d", i, code)
		}
	}
	res := e.do(e.signedRequest(a, "GET", "/v1/envelopes", nil))
	if ra := retryAfter(t, res); ra != 20 {
		t.Errorf("Retry-After = %d, want 20", ra)
	}
	expectError(t, res, 429, "rate_limited")
	if code, _ := e.fetch(b, "/v1/envelopes"); code != 200 {
		t.Fatal("다른 기기가 막힘")
	}
	// 기본값 300/분
	if DefaultLimits().Signed != (ratelimit.Rule{Count: 300, Window: time.Minute}) {
		t.Fatal("기본값")
	}
}

func TestRateLimitPerRecipient(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.EnvelopeRecipient = ratelimit.Rule{Count: 3, Window: time.Hour} })
	a, b := newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	for i := 0; i < 3; i++ {
		r := sendReq(a.token, sendBody(a, 3600, []byte("x")))
		r.RemoteAddr = randomIP() // IP 를 바꿔도 받는 사람 한도는 같다
		if res := e.do(r); res.StatusCode != 201 {
			t.Fatalf("%d = %d", i, res.StatusCode)
		}
	}
	r := sendReq(a.token, sendBody(a, 3600, []byte("x")))
	r.RemoteAddr = randomIP()
	res := e.do(r)
	retryAfter(t, res)
	expectError(t, res, 429, "rate_limited")
	if res := e.send(b, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatal("다른 받는 사람이 막힘")
	}
	if DefaultLimits().EnvelopeRecipient != (ratelimit.Rule{Count: 600, Window: time.Hour}) {
		t.Fatal("기본값")
	}
}

func TestRecipientLimitCountsOnlyValidToken(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.EnvelopeRecipient = ratelimit.Rule{Count: 2, Window: time.Hour} })
	a := newDevice(t)
	e.register(a)
	for i := 0; i < 20; i++ {
		res := e.do(sendReq(bytes.Repeat([]byte{byte(i)}, 32), sendBody(a, 3600, []byte("x"))))
		expectError(t, res, 404, "unknown_recipient")
	}
	for i := 0; i < 2; i++ {
		if res := e.send(a, 3600, []byte("x")); res.StatusCode != 201 {
			t.Fatalf("틀린 토큰이 한도를 써 버림: %d", res.StatusCode)
		}
	}
	expectError(t, e.send(a, 3600, []byte("x")), 429, "rate_limited")
}

func TestConcurrentPerIP(t *testing.T) {
	e := newEnv(t, nil)
	key := e.srv.keyer.IPKey(netip.MustParseAddr("203.0.113.5"))
	for i := 0; i < 20; i++ {
		if !e.srv.conc.Acquire(key) {
			t.Fatal("20개까지는 받아야 함")
		}
	}
	r := httptest.NewRequest("GET", "/healthz", nil)
	r.RemoteAddr = "203.0.113.5:9"
	res := e.do(r)
	if retryAfter(t, res) != 1 {
		t.Error("Retry-After 1")
	}
	expectError(t, res, 429, "rate_limited")
	r.RemoteAddr = "203.0.113.6:9"
	if res := e.do(r); res.StatusCode != 200 {
		t.Fatal("다른 IP 막힘")
	}
	e.srv.conc.Release(key)
	r.RemoteAddr = "203.0.113.5:9"
	if res := e.do(r); res.StatusCode != 200 {
		t.Fatal("하나 돌려준 뒤에도 막힘")
	}

	// cloudflared 뒤(trust_cf_header): TCP 주소는 모두 127.0.0.1 이지만 IP별로 센다.
	cf := newEnv(t, func(c *Config) { c.TrustCFHeader = true; c.Limits.ConcurrentPerIP = 2 })
	block := make(chan struct{})
	entered := make(chan struct{}, 10)
	h := cf.srv.limitConcurrent(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		entered <- struct{}{}
		<-block
	}))
	req := func(ip string) *httptest.ResponseRecorder {
		r := httptest.NewRequest("GET", "/healthz", nil)
		r.RemoteAddr = "127.0.0.1:5000"
		r.Header.Set("CF-Connecting-IP", ip)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, r)
		return rec
	}
	var wg sync.WaitGroup
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func() { defer wg.Done(); req("198.51.100.1") }()
	}
	<-entered
	<-entered
	if rec := req("198.51.100.1"); rec.Code != 429 {
		t.Fatalf("같은 IP 3번째 = %d", rec.Code)
	}
	done := make(chan int)
	go func() { done <- req("198.51.100.2").Code }()
	<-entered // 다른 IP 는 들어간다(같은 TCP 주소여도)
	close(block)
	if code := <-done; code != 200 {
		t.Fatalf("다른 IP = %d", code)
	}
	wg.Wait()
	if cf.srv.conc.Len() != 0 {
		t.Fatal("끝난 요청의 계수가 남음")
	}
}
