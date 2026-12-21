package api

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"io"
	"net/http"
	"runtime"
	"strconv"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/ratelimit"
)

func randBytes(n int) []byte {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

// sendFrom 은 RemoteAddr 를 정해 봉투를 보낸다.
func (e *env) sendFrom(addr string, to *device, payload []byte) int {
	r := sendReq(to.token, sendBody(to, 3600, payload))
	r.RemoteAddr = addr
	res := e.do(r)
	res.Body.Close()
	return res.StatusCode
}

// fillMailbox 는 to 에게 size 바이트 봉투 n개를 (IP 를 바꿔 가며) 넣는다.
func (e *env) fillMailbox(t *testing.T, to *device, n, size int) {
	t.Helper()
	for i := 0; i < n; i++ {
		addr := "10.0." + strconv.Itoa(i/200) + "." + strconv.Itoa(i%200+1) + ":1"
		if code := e.sendFrom(addr, to, randBytes(size)); code != 201 {
			t.Fatalf("%d번째 보내기 = %d", i, code)
		}
	}
}

// S1a 넓은 검정 1번: 가져오기 한 페이지의 body 합계는 1MiB 이하, more 로 끝까지 넘길 수 있다.
func TestFetchByteCapPaging(t *testing.T) {
	e := newEnv(t, nil)
	me := newDevice(t)
	e.register(me)
	e.fillMailbox(t, me, 40, MaxEnvelopeBody)
	after := int64(0)
	got := map[string]bool{}
	for page := 0; ; page++ {
		code, f := e.fetch(me, "/v1/envelopes?after="+strconv.FormatInt(after, 10))
		if code != 200 {
			t.Fatalf("가져오기 = %d", code)
		}
		sum := 0
		for _, env := range f.Envelopes {
			sum += len(env.Body) * 3 / 4 // b64u 풀린 크기(대략)
			got[env.ID] = true
			after = env.Seq
		}
		if sum > MaxFetchBytes {
			t.Fatalf("%d페이지 body 합계 %d > %d", page, sum, MaxFetchBytes)
		}
		if f.More && len(f.Envelopes) != MaxFetchBytes/MaxEnvelopeBody {
			t.Fatalf("%d페이지 봉투 %d개", page, len(f.Envelopes))
		}
		if !f.More {
			break
		}
		if page > 10 {
			t.Fatal("페이지가 끝나지 않음")
		}
	}
	if len(got) != 40 {
		t.Fatalf("받은 봉투 %d개, want 40", len(got))
	}
}

// 가져오기 응답 바이트가 json.Marshal 로 만든 것과 정확히 같다(조금씩 써도 모양이 같음).
func TestFetchResponseBytesExact(t *testing.T) {
	e := newEnv(t, nil)
	me := newDevice(t)
	e.register(me)
	check := func() {
		t.Helper()
		res := e.do(e.signedRequest(me, "GET", "/v1/envelopes", nil))
		raw, _ := io.ReadAll(res.Body)
		var f fetched
		if err := json.Unmarshal(raw, &f); err != nil {
			t.Fatalf("JSON 아님: %q", raw)
		}
		if f.Envelopes == nil {
			f.Envelopes = []envelopeOut{}
		}
		want, _ := json.Marshal(struct {
			Now       int64         `json:"now"`
			Envelopes []envelopeOut `json:"envelopes"`
			More      bool          `json:"more"`
		}{f.Now, f.Envelopes, f.More})
		if !bytes.Equal(raw, append(want, '\n')) {
			t.Fatalf("응답 모양이 다름:\n%s\n%s", raw, want)
		}
		if ct := res.Header.Get("Content-Type"); ct != "application/json" {
			t.Fatalf("Content-Type = %q", ct)
		}
	}
	check() // 빈 목록: "envelopes":[]
	e.fillMailbox(t, me, 3, 10)
	check()
}

// S1a 넓은 검정 1번: 64KiB × 100개가 쌓인 기기의 가져오기 한 번이 잡는 메모리가 작다
// (고치기 전에는 한 요청이 약 30MB 를 잡았다).
func TestFetchMemoryBounded(t *testing.T) {
	e := newEnv(t, nil)
	me := newDevice(t)
	e.register(me)
	e.fillMailbox(t, me, 100, MaxEnvelopeBody)
	// 서버 쪽 할당만 재려고 응답을 버리는 기록기로 받는다.
	var before, after runtime.MemStats
	runtime.GC()
	runtime.ReadMemStats(&before)
	w := &discardWriter{h: http.Header{}}
	e.srv.ServeHTTP(w, e.signedRequest(me, "GET", "/v1/envelopes", nil))
	runtime.ReadMemStats(&after)
	if w.status != 200 || w.n < MaxFetchBytes {
		t.Fatalf("가져오기 = %d, %d바이트", w.status, w.n)
	}
	// 원본 1MiB(+ 다음 페이지 확인용 한 개)와 버퍼 정도. 고치기 전에는 약 30MB, 지금 약 2.3MB.
	alloc := after.TotalAlloc - before.TotalAlloc
	t.Logf("가져오기 한 번 할당 %d바이트", alloc)
	if alloc > 4<<20 {
		t.Fatalf("가져오기 한 번이 %d바이트를 할당함(> 4MiB)", alloc)
	}
}

// discardWriter 는 응답을 버리고 크기만 센다.
type discardWriter struct {
	h      http.Header
	status int
	n      int
}

func (w *discardWriter) Header() http.Header { return w.h }
func (w *discardWriter) WriteHeader(s int) {
	if w.status == 0 {
		w.status = s
	}
}
func (w *discardWriter) Write(p []byte) (int, error) {
	if w.status == 0 {
		w.status = 200
	}
	w.n += len(p)
	return len(p), nil
}

// S1a 넓은 검정 1번: 서버 전체 동시 가져오기 수. 자리가 없으면 기다렸다가 429.
func TestFetchInFlightLimit(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxFetchInFlight = 1; c.FetchWait = 30 * time.Millisecond })
	me := newDevice(t)
	e.register(me)
	e.srv.fetchSlots <- struct{}{} // 다른 가져오기가 자리를 차지하고 있음
	res := e.do(e.signedRequest(me, "GET", "/v1/envelopes", nil))
	if ra := res.Header.Get("Retry-After"); ra != "1" {
		t.Errorf("Retry-After = %q", ra)
	}
	expectError(t, res, 429, "rate_limited")
	// 기다리는 사이 자리가 나면 처리한다.
	go func() { time.Sleep(5 * time.Millisecond); <-e.srv.fetchSlots }()
	e.srv.cfg.FetchWait = 2 * time.Second
	if code, _ := e.fetch(me, "/v1/envelopes"); code != 200 {
		t.Fatalf("자리가 난 뒤 = %d", code)
	}
	if len(e.srv.fetchSlots) != 0 {
		t.Fatal("가져오기 자리를 돌려주지 않음")
	}
}

// S1a 넓은 검정 2번: 봉투 body 바이트 한도(IP·IPv6 /48).
func TestEnvelopeByteLimitPerIP(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.EnvelopeBytesIP = ratelimit.Rule{Count: 200_000, Window: time.Hour}
		c.Limits.EnvelopeBytesIP48 = ratelimit.Rule{Count: 300_000, Window: time.Hour}
	})
	to := newDevice(t)
	e.register(to)
	big := randBytes(MaxEnvelopeBody)
	a := "[2001:db8:1:1::1]:1000"
	for i := 0; i < 3; i++ { // 196,608 바이트
		if code := e.sendFrom(a, to, big); code != 201 {
			t.Fatalf("%d = %d", i, code)
		}
	}
	r := sendReq(to.token, sendBody(to, 3600, big))
	r.RemoteAddr = a
	res := e.do(r)
	retryAfter(t, res)
	expectError(t, res, 429, "rate_limited")
	// 같은 /48 의 다른 /64: /64 몫은 남았지만 /48 합계(300,000)에 걸린다.
	b := "[2001:db8:1:2::1]:1000"
	if code := e.sendFrom(b, to, big); code != 201 {
		t.Fatalf("다른 /64 첫 번째 = %d", code)
	}
	if code := e.sendFrom(b, to, big); code != 429 {
		t.Fatalf("/48 합계 초과 = %d, want 429", code)
	}
	// 다른 /48 과 IPv4 는 따로 센다.
	if code := e.sendFrom("[2001:db8:2:1::1]:1000", to, big); code != 201 {
		t.Fatalf("다른 /48 = %d", code)
	}
	if code := e.sendFrom("198.51.100.1:1", to, big); code != 201 {
		t.Fatalf("IPv4 = %d", code)
	}
	// 작은 봉투는 바이트를 조금만 쓴다: 한도가 남은 IP 에서 여러 번.
	for i := 0; i < 50; i++ {
		if code := e.sendFrom("198.51.100.2:1", to, []byte("x")); code != 201 {
			t.Fatalf("작은 봉투 %d = %d", i, code)
		}
	}
}

// S1a 넓은 검정 2번: 받는 사람별 대기 바이트 한도 → 507 mailbox_full.
func TestMailboxBytesFull(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxPendingBytes = 150_000 })
	to := newDevice(t)
	e.register(to)
	e.fillMailbox(t, to, 2, MaxEnvelopeBody)
	res := e.send(to, 3600, randBytes(MaxEnvelopeBody))
	expectError(t, res, 507, "mailbox_full")
	if res := e.send(to, 3600, randBytes(100)); res.StatusCode != 201 {
		t.Fatalf("한도 안 작은 봉투 = %d", res.StatusCode)
	}
}

// S1a 넓은 검정 3번: 등록 한도 — IPv6 /48 묶음, 서버 전체.
func TestRegisterLimitIPv6Group48(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.RegisterIP48 = ratelimit.Rule{Count: 3, Window: time.Hour} })
	reg := func(addr string) int {
		r := e.registerReq(newDevice(t))
		r.RemoteAddr = addr
		res := e.do(r)
		res.Body.Close()
		return res.StatusCode
	}
	for i := 1; i <= 3; i++ {
		if code := reg("[2001:db8:7:" + strconv.Itoa(i) + "::1]:1"); code != 201 {
			t.Fatalf("/64 %d = %d", i, code)
		}
	}
	if code := reg("[2001:db8:7:99::1]:1"); code != 429 {
		t.Fatalf("같은 /48 네 번째 /64 = %d, want 429", code)
	}
	if code := reg("[2001:db8:8:1::1]:1"); code != 201 {
		t.Fatalf("다른 /48 = %d", code)
	}
}

func TestRegisterLimitGlobal(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.RegisterGlobal = ratelimit.Rule{Count: 5, Window: time.Hour} })
	reg := func(addr string) int {
		r := e.registerReq(newDevice(t))
		r.RemoteAddr = addr
		res := e.do(r)
		res.Body.Close()
		return res.StatusCode
	}
	for i := 1; i <= 5; i++ {
		if code := reg("198.51.100." + strconv.Itoa(i) + ":1"); code != 201 {
			t.Fatalf("%d = %d", i, code)
		}
	}
	r := e.registerReq(newDevice(t))
	r.RemoteAddr = "203.0.113.9:1"
	res := e.do(r)
	if ra := retryAfter(t, res); ra != 720 {
		t.Errorf("Retry-After = %d, want 720", ra)
	}
	expectError(t, res, 429, "rate_limited")
	// IP 한도에 걸린 요청은 서버 전체 몫을 쓰지 않는다.
	e2 := newEnv(t, func(c *Config) {
		c.Limits.Register = ratelimit.Rule{Count: 1, Window: time.Hour}
		c.Limits.RegisterGlobal = ratelimit.Rule{Count: 2, Window: time.Hour}
	})
	reg2 := func(addr string) int {
		r := e2.registerReq(newDevice(t))
		r.RemoteAddr = addr
		res := e2.do(r)
		res.Body.Close()
		return res.StatusCode
	}
	reg2("192.0.2.50:1")
	for i := 0; i < 5; i++ {
		if code := reg2("192.0.2.50:1"); code != 429 {
			t.Fatalf("IP 한도 = %d", code)
		}
	}
	if code := reg2("192.0.2.51:1"); code != 201 {
		t.Fatalf("다른 IP = %d (IP 한도 429 가 서버 전체 몫을 씀)", code)
	}
}

// S1a 넓은 검정 5번: 기기당 제한(429)으로 거절한 요청은 nonce 를 기록하지 않는다.
func TestRateLimitedSignedDoesNotRecordNonce(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Signed = ratelimit.Rule{Count: 3, Window: time.Minute} })
	me := newDevice(t)
	e.register(me)
	base := e.srv.verifier.Nonces.Len() // 등록 1개
	ok, limited := 0, 0
	for i := 0; i < 50; i++ {
		res := e.do(e.signedRequest(me, "GET", "/v1/envelopes", nil))
		res.Body.Close()
		switch res.StatusCode {
		case 200:
			ok++
		case 429:
			limited++
		}
	}
	if ok != 3 || limited != 47 {
		t.Fatalf("200 %d개 429 %d개", ok, limited)
	}
	if got := e.srv.verifier.Nonces.Len() - base; got != 3 {
		t.Fatalf("nonce 캐시가 %d개 늘었음, want 3(성공한 것만)", got)
	}
}

// 재전송은 기기당 한도를 쓰지 않는다(nonce 확인이 제한보다 먼저).
func TestReplayDoesNotConsumeDeviceLimit(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Signed = ratelimit.Rule{Count: 2, Window: time.Minute} })
	me := newDevice(t)
	e.register(me)
	r := e.signedRequest(me, "GET", "/v1/envelopes", nil)
	if res := e.do(cloneWithBody(r, nil)); res.StatusCode != 200 {
		t.Fatalf("처음 = %d", res.StatusCode)
	}
	for i := 0; i < 10; i++ {
		expectError(t, e.do(cloneWithBody(r, nil)), 401, "replay")
	}
	if code, _ := e.fetch(me, "/v1/envelopes"); code != 200 {
		t.Fatalf("재전송 뒤 내 요청 = %d (재전송이 한도를 씀)", code)
	}
}
