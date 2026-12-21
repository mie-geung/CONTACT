package api

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
)

// TestSeqPerRecipient: 두 받는 사람의 seq 는 서로의 봉투 수와 무관하고, 같은 기기 안에서는 1씩 늘어난다.
func TestSeqPerRecipient(t *testing.T) {
	e := newEnv(t, nil)
	bob, carol := newDevice(t), newDevice(t)
	e.register(bob)
	e.register(carol)
	e.send(bob, 3600, []byte("b1"))
	_, f := e.fetch(bob, "/v1/envelopes")
	first := f.Envelopes[0].Seq
	// 사이에 carol 에게 50개가 와도 bob 의 다음 번호는 바로 다음.
	for i := 0; i < 50; i++ {
		e.send(carol, 3600, []byte("c"))
	}
	e.send(bob, 3600, []byte("b2"))
	_, f = e.fetch(bob, "/v1/envelopes")
	if len(f.Envelopes) != 2 || f.Envelopes[1].Seq != first+1 {
		t.Fatalf("bob seq = %+v (처음 %d)", f.Envelopes, first)
	}
	// after 로 이어 가져오기도 그대로 된다.
	_, f = e.fetch(bob, "/v1/envelopes?after="+strconv.FormatInt(first, 10))
	if len(f.Envelopes) != 1 || string(mustB64(t, f.Envelopes[0].Body)) != "b2" {
		t.Fatalf("after = %+v", f.Envelopes)
	}
	// 범위: 1 이상 2^40 + 보낸 수 미만.
	if first < 2 || first > store.SeqStartMax+1 {
		t.Fatalf("seq 범위 밖: %d", first)
	}
}

func TestSeqRandomStartPerDevice(t *testing.T) {
	e := newEnv(t, nil)
	seen := map[int64]bool{}
	for i := 0; i < 8; i++ {
		d := newDevice(t)
		e.register(d)
		e.send(d, 3600, []byte("x"))
		_, f := e.fetch(d, "/v1/envelopes")
		s := f.Envelopes[0].Seq
		if seen[s] {
			t.Fatalf("같은 시작 값: %d", s)
		}
		seen[s] = true
		// 2^40 이하의 무작위 값이라 거의 모두 2^20 보다 크다(작은 값이면 "지금까지 받은 수"처럼 보임).
		if s < 1<<20 {
			t.Logf("작은 시작 값 %d (확률 2^-20)", s)
		}
	}
	// 기기를 지웠다 다시 등록하면 새 시작 값.
	d := newDevice(t)
	e.register(d)
	e.send(d, 3600, []byte("x"))
	_, f := e.fetch(d, "/v1/envelopes")
	s1 := f.Envelopes[0].Seq
	e.do(e.signedRequest(d, "DELETE", "/v1/devices/me", nil))
	e.register(d)
	e.send(d, 3600, []byte("y"))
	_, f = e.fetch(d, "/v1/envelopes")
	if f.Envelopes[0].Seq == s1+1 {
		t.Fatalf("다시 등록했는데 번호가 이어짐: %d → %d", s1, f.Envelopes[0].Seq)
	}
}

func mustB64(t *testing.T, s string) []byte {
	t.Helper()
	b, err := base64.RawURLEncoding.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

// weakKeys 는 약한 Ed25519 공개 열쇠 목록(작은 위수 점 8개 × x 부호 비트 + 정규형 아닌 y)이다.
func weakKeys(t *testing.T) [][]byte {
	t.Helper()
	ys := []string{
		"0000000000000000000000000000000000000000000000000000000000000000",
		"0100000000000000000000000000000000000000000000000000000000000000",
		"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
		"c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
		"edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", // y = p
		"eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", // y = p+1
		"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", // y = 2^255−1
	}
	var out [][]byte
	for _, h := range ys {
		b, err := hex.DecodeString(h)
		if err != nil {
			t.Fatal(err)
		}
		out = append(out, b)
		neg := append([]byte(nil), b...)
		neg[31] |= 0x80 // x 부호 비트
		out = append(out, neg)
	}
	return out
}

func TestRegisterWeakSignPubRejected(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.Register = ratelimit.Rule{Count: 1000, Window: time.Hour}
		c.Limits.RegisterGlobal = ratelimit.Rule{Count: 1000, Window: time.Hour}
	})
	ctx := context.Background()
	for _, pub := range weakKeys(t) {
		id := auth.DeviceIDFromPub(pub)
		h := sha256.Sum256([]byte("token"))
		body, _ := json.Marshal(map[string]string{"sign_pub": b64(pub), "delivery_hash": b64(h[:])})
		r := e.signedRequest(&device{id: id[:], idStr: b64(id[:]), priv: ed25519.NewKeyFromSeed(make([]byte, 32))}, "POST", "/v1/devices", body)
		// 항등원 열쇠에 맞는 "서명": R = 항등원(01 00…00), S = 0 → Go ed25519.Verify 는 아무 메시지에나 true.
		sig := make([]byte, 64)
		sig[0] = 1
		r.Header.Set(auth.HeaderSig, b64(sig))
		expectError(t, e.do(r), 400, "bad_request")
		if n, _, _, _, _ := e.st.CountRows(ctx, id[:]); n != 0 {
			t.Fatalf("약한 열쇠 %x 로 기기가 생김", pub)
		}
	}
	// 확인: 이 위조 서명은 Go 표준 검증을 실제로 통과한다(그래서 서버가 직접 막아야 함).
	identity := make([]byte, 32)
	identity[0] = 1
	sig := make([]byte, 64)
	sig[0] = 1
	if !ed25519.Verify(identity, []byte("any message"), sig) {
		t.Log("이 Go 판은 항등원 열쇠를 거절한다(그래도 서버는 막음)")
	}
	// 정상 열쇠는 그대로 된다.
	d := newDevice(t)
	e.register(d)
}

// TestAuthFailureLimitPerIP: 61번째 틀린 서명은 DB 조회(기기 찾기) 없이 429.
func TestAuthFailureLimitPerIP(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	var lookups atomic.Int64
	orig := e.srv.getDevice
	e.srv.getDevice = func(ctx context.Context, id []byte) (*store.Device, error) {
		lookups.Add(1)
		return orig(ctx, id)
	}
	bad := func(addr string) *http.Response {
		r := e.signedRequest(bob, "GET", "/v1/envelopes", nil)
		r.Header.Set(auth.HeaderSig, b64(make([]byte, 64)))
		r.RemoteAddr = addr
		return e.do(r)
	}
	for i := 0; i < 60; i++ {
		if res := bad("192.0.2.50:1"); res.StatusCode != 401 {
			t.Fatalf("%d번째 = %d", i, res.StatusCode)
		}
	}
	if lookups.Load() != 60 {
		t.Fatalf("조회 수 = %d", lookups.Load())
	}
	res := bad("192.0.2.50:1")
	if res.StatusCode != 429 || res.Header.Get("Retry-After") == "" {
		t.Fatalf("61번째 = %d", res.StatusCode)
	}
	if lookups.Load() != 60 {
		t.Fatalf("429 인데 DB 를 봄: %d", lookups.Load())
	}
	// 같은 IP 의 올바른 서명 요청도 한도가 찬 동안은 429(DB·검증 전에 거름).
	r := e.signedRequest(bob, "GET", "/v1/envelopes", nil)
	r.RemoteAddr = "192.0.2.50:1"
	expectError(t, e.do(r), 429, "rate_limited")
	// 없는 기기·재전송도 센다. 다른 IP 는 상관없음.
	for i := 0; i < 59; i++ {
		r := e.signedRequest(newDevice(t), "GET", "/v1/envelopes", nil)
		r.RemoteAddr = "192.0.2.51:1"
		expectError(t, e.do(r), 401, "unknown_device")
	}
	r = e.signedRequest(bob, "GET", "/v1/envelopes", nil)
	r.RemoteAddr = "192.0.2.51:1"
	if res := e.do(r); res.StatusCode != 200 {
		t.Fatalf("성공 = %d", res.StatusCode)
	}
	replay := cloneWithBody(r, nil)
	expectError(t, e.do(replay), 401, "replay") // 60번째 실패
	r = e.signedRequest(bob, "GET", "/v1/envelopes", nil)
	r.RemoteAddr = "192.0.2.51:1"
	expectError(t, e.do(r), 429, "rate_limited")
	// 등록 경로도 같은 몫을 쓴다.
	d := newDevice(t)
	rr := e.registerReq(d)
	rr.RemoteAddr = "192.0.2.51:1"
	expectError(t, e.do(rr), 429, "rate_limited")
	// 1분 지나면 다시 찬다.
	advance(e, time.Minute)
	r = e.signedRequest(bob, "GET", "/v1/envelopes", nil)
	r.RemoteAddr = "192.0.2.50:1"
	if res := e.do(r); res.StatusCode != 200 {
		t.Fatalf("1분 뒤 = %d", res.StatusCode)
	}
}

// TestAuthFailureLimitIgnoresSuccess: 성공과 clock_skew 는 세지 않는다.
func TestAuthFailureLimitIgnoresSuccess(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.AuthFailures = ratelimit.Rule{Count: 3, Window: time.Minute}
		c.Limits.Signed = ratelimit.Rule{Count: 1000, Window: time.Minute}
	})
	bob := newDevice(t)
	e.register(bob)
	for i := 0; i < 20; i++ {
		r := e.signedRequest(bob, "GET", "/v1/envelopes", nil)
		r.RemoteAddr = "192.0.2.60:1"
		if res := e.do(r); res.StatusCode != 200 {
			t.Fatalf("성공 %d = %d", i, res.StatusCode)
		}
		r = e.signedRequestAt(bob, "GET", "/v1/envelopes", nil, e.clk.Now().Add(-10*time.Minute).UnixMilli())
		r.RemoteAddr = "192.0.2.60:1"
		expectError(t, e.do(r), 401, "clock_skew")
	}
	// 약한 열쇠 400·형식 400 도 세지 않는다.
	for i := 0; i < 10; i++ {
		r := e.signedRequest(bob, "GET", "/v1/envelopes?x=1", nil)
		r.RemoteAddr = "192.0.2.60:1"
		expectError(t, e.do(r), 400, "bad_request")
	}
	r := e.signedRequest(bob, "GET", "/v1/envelopes", nil)
	r.RemoteAddr = "192.0.2.60:1"
	if res := e.do(r); res.StatusCode != 200 {
		t.Fatalf("마지막 = %d", res.StatusCode)
	}
}

// TestNonceOverflowWarnsAPI: 서버가 nonce 넘침을 개수만 경고한다(ID·nonce 없음).
func TestNonceOverflowWarnsAPI(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.NonceMax = 5; c.Limits.Signed = ratelimit.Rule{Count: 1000, Window: time.Minute} })
	bob := newDevice(t)
	e.register(bob)
	var nonces []string
	for i := 0; i < 10; i++ {
		r := e.signedRequest(bob, "GET", "/v1/envelopes", nil)
		nonces = append(nonces, r.Header.Get(auth.HeaderNonce))
		e.do(r)
	}
	logs := e.logs.String()
	if strings.Count(logs, "nonce 캐시 넘침") != 1 {
		t.Fatalf("경고 수가 다름:\n%s", logs)
	}
	for _, n := range append(nonces, bob.idStr) {
		if strings.Contains(logs, n) {
			t.Fatalf("로그에 %q", n)
		}
	}
}
