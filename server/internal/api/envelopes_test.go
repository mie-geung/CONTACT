package api

import (
	"bytes"
	"encoding/json"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
)

func TestSendRequiresDeliveryToken(t *testing.T) {
	e := newEnv(t, nil)
	to := newDevice(t)
	e.register(to)
	res := e.send(to, 3600, []byte("hello"))
	if res.StatusCode != 201 {
		t.Fatalf("상태 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	var out struct {
		ID        string `json:"id"`
		ServerTS  int64  `json:"server_ts"`
		ExpiresAt int64  `json:"expires_at"`
	}
	decodeJSON(t, res, &out)
	if len(out.ID) != 22 || out.ServerTS != fakeNow.UnixMilli() || out.ExpiresAt != out.ServerTS+3_600_000 {
		t.Fatalf("응답 = %+v", out)
	}
	e.mu.Lock()
	called := len(e.enveloped) == 1 && bytes.Equal(e.enveloped[0].to, to.id) && e.enveloped[0].expiresAt == out.ExpiresAt
	e.mu.Unlock()
	if !called {
		t.Fatal("OnEnvelope 가 불리지 않음")
	}
	// 토큰 없음 → 400(형식 오류)
	res = e.do(sendReq(nil, sendBody(to, 3600, []byte("x"))))
	expectError(t, res, 400, "bad_request")
}

func TestWrongTokenSameAsUnknown(t *testing.T) {
	e := newEnv(t, nil)
	to := newDevice(t)
	e.register(to)
	ghost := newDevice(t) // 등록 안 됨
	wrong := bytes.Repeat([]byte{9}, 32)
	r1 := e.do(sendReq(wrong, sendBody(to, 3600, []byte("x"))))
	r2 := e.do(sendReq(ghost.token, sendBody(ghost, 3600, []byte("x"))))
	b1, b2 := bodyOf(t, r1), bodyOf(t, r2)
	if r1.StatusCode != 404 || r2.StatusCode != 404 || b1 != b2 || b1 != "{\"error\":\"unknown_recipient\"}\n" {
		t.Fatalf("다름: %d %q / %d %q", r1.StatusCode, b1, r2.StatusCode, b2)
	}
	// 헤더 이름 목록도 같다(값이 다른 X-Contact-Now 말고).
	if len(r1.Header) != len(r2.Header) || r1.Header.Get("Content-Type") != r2.Header.Get("Content-Type") {
		t.Fatalf("헤더 다름: %v / %v", r1.Header, r2.Header)
	}
}

func TestMalformedTokenIs400(t *testing.T) {
	e := newEnv(t, nil)
	to := newDevice(t)
	e.register(to)
	for _, v := range []string{"", "abc", b64(to.token) + "=", b64(to.token)[:42], b64(to.token) + "A", strings.Replace(b64(to.token), b64(to.token)[5:6], "+", 1)} {
		r := sendReq(nil, sendBody(to, 3600, []byte("x")))
		r.Header.Set(auth.HeaderDelivery, v)
		expectError(t, e.do(r), 400, "bad_request")
	}
	// 헤더 두 개
	r := sendReq(to.token, sendBody(to, 3600, []byte("x")))
	r.Header.Add(auth.HeaderDelivery, b64(to.token))
	expectError(t, e.do(r), 400, "bad_request")
}

func TestTTLAllowedValuesOnly(t *testing.T) {
	e := newEnv(t, nil)
	to := newDevice(t)
	e.register(to)
	for _, ttl := range []int64{3600, 86400, 604800} {
		if res := e.send(to, ttl, []byte("x")); res.StatusCode != 201 {
			t.Fatalf("ttl %d = %d", ttl, res.StatusCode)
		}
	}
	for _, ttl := range []int64{0, -3600, 3599, 3601, 7200, 1, 604801, 2592000} {
		expectError(t, e.send(to, ttl, []byte("x")), 400, "bad_request")
	}
	// 숫자가 아닌 ttl
	for _, raw := range []string{`"3600"`, `3600.0`, `3.6e3`, `null`} {
		body := []byte(`{"to":"` + to.idStr + `","ttl":` + raw + `,"body":"eA"}`)
		expectError(t, e.do(sendReq(to.token, body)), 400, "bad_request")
	}
}

func TestBodySizeLimits(t *testing.T) {
	e := newEnv(t, nil)
	to := newDevice(t)
	e.register(to)
	// 0바이트 → 400
	body := []byte(`{"to":"` + to.idStr + `","ttl":3600,"body":""}`)
	expectError(t, e.do(sendReq(to.token, body)), 400, "bad_request")
	// 65,536 → OK
	if res := e.send(to, 3600, make([]byte, 65536)); res.StatusCode != 201 {
		t.Fatalf("65536 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	// 65,537 → 413
	expectError(t, e.send(to, 3600, make([]byte, 65537)), 413, "too_large")
	// 요청 본문 90KiB 넘음 → 413 (읽다가 멈춤)
	huge := []byte(`{"to":"` + to.idStr + `","ttl":3600,"body":"` + strings.Repeat("A", 92*1024) + `"}`)
	expectError(t, e.do(sendReq(to.token, huge)), 413, "too_large")
	// Content-Length 를 모르는 경우도 같음
	r := sendReq(to.token, huge)
	r.ContentLength = -1
	expectError(t, e.do(r), 413, "too_large")
	// body 가 b64u 가 아님 → 400
	for _, b := range []string{"eA==", "e A", "e\nA", "e+A", "A"} {
		raw, _ := json.Marshal(map[string]any{"to": to.idStr, "ttl": 3600, "body": b})
		expectError(t, e.do(sendReq(to.token, raw)), 400, "bad_request")
	}
	// Content-Type 틀림 → 415 (해석보다 먼저)
	r = sendReq(to.token, []byte("garbage"))
	r.Header.Set("Content-Type", "text/plain")
	expectError(t, e.do(r), 415, "unsupported_media_type")
}

func TestSendErrorOrder(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxPending = 1 })
	to := newDevice(t)
	e.register(to)
	// 415 가 400 보다 먼저: Content-Type 이 틀리고 본문도 틀림
	r := sendReq(nil, []byte("x"))
	r.Header.Del("Content-Type")
	expectError(t, e.do(r), 415, "unsupported_media_type")
	// 400 이 404 보다 먼저: 토큰은 틀리고 ttl 도 틀림
	expectError(t, e.do(sendReq(bytes.Repeat([]byte{1}, 32), sendBody(to, 5, []byte("x")))), 400, "bad_request")
	// 404 가 507 보다 먼저
	e.send(to, 3600, []byte("x"))
	expectError(t, e.do(sendReq(bytes.Repeat([]byte{1}, 32), sendBody(to, 3600, []byte("x")))), 404, "unknown_recipient")
	// 507 mailbox_full 이 server_full 보다 먼저
	e.srv.cfg.DiskLimitBytes = 1
	expectError(t, e.send(to, 3600, []byte("x")), 507, "mailbox_full")
	// 쿼리 붙임 → 400
	expectError(t, e.do(sendReqURI("/v1/envelopes?x=1", to.token, sendBody(to, 3600, []byte("x")))), 400, "bad_request")
}

func TestFetchOnlyMine(t *testing.T) {
	e := newEnv(t, nil)
	a, b := newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	e.send(a, 3600, []byte("for a"))
	e.send(b, 3600, []byte("for b"))
	_, fa := e.fetch(a, "/v1/envelopes")
	if len(fa.Envelopes) != 1 || fa.Envelopes[0].Body != b64([]byte("for a")) || fa.More || fa.Now != fakeNow.UnixMilli() {
		t.Fatalf("a = %+v", fa)
	}
	_, fb := e.fetch(b, "/v1/envelopes")
	if len(fb.Envelopes) != 1 || fb.Envelopes[0].Body != b64([]byte("for b")) {
		t.Fatalf("b = %+v", fb)
	}
	env := fa.Envelopes[0]
	if len(env.ID) != 22 || env.ServerTS != fakeNow.UnixMilli() || env.ExpiresAt != env.ServerTS+3_600_000 || env.Seq <= 0 {
		t.Fatalf("봉투 = %+v", env)
	}
	// 빈 목록은 null 이 아니라 []
	c := newDevice(t)
	e.register(c)
	res := e.do(e.signedRequest(c, "GET", "/v1/envelopes", nil))
	if body := bodyOf(t, res); !strings.Contains(body, `"envelopes":[]`) || !strings.Contains(body, `"more":false`) {
		t.Fatalf("빈 응답 = %s", body)
	}
}

func TestFetchSkipsExpired(t *testing.T) {
	e := newEnv(t, nil)
	a := newDevice(t)
	e.register(a)
	e.send(a, 3600, []byte("short"))
	e.send(a, 86400, []byte("long"))
	advance(e, time.Hour) // expires_at == 지금 → 만료(청소 전이라도 보이지 않음)
	_, f := e.fetch(a, "/v1/envelopes")
	if len(f.Envelopes) != 1 || f.Envelopes[0].Body != b64([]byte("long")) {
		t.Fatalf("= %+v", f)
	}
}

func TestFetchPaging(t *testing.T) {
	e := newEnv(t, nil)
	a := newDevice(t)
	e.register(a)
	for i := 0; i < 5; i++ {
		e.send(a, 3600, []byte{byte(i)})
	}
	_, f := e.fetch(a, "/v1/envelopes?after=0&limit=2")
	if len(f.Envelopes) != 2 || !f.More {
		t.Fatalf("첫 쪽 = %+v", f)
	}
	last := f.Envelopes[1].Seq
	_, f = e.fetch(a, "/v1/envelopes?after="+strconv.FormatInt(last, 10)+"&limit=2")
	if len(f.Envelopes) != 2 || !f.More || f.Envelopes[0].Seq <= last {
		t.Fatalf("둘째 쪽 = %+v", f)
	}
	last = f.Envelopes[1].Seq
	_, f = e.fetch(a, "/v1/envelopes?limit=2&after="+strconv.FormatInt(last, 10)) // 순서가 달라도 됨(서명한 그대로면)
	if len(f.Envelopes) != 1 || f.More {
		t.Fatalf("마지막 쪽 = %+v", f)
	}
	// 기본 limit 100, 정확히 100 개면 more=false
	b := newDevice(t)
	e.register(b)
	for i := 0; i < 100; i++ {
		if res := e.send(b, 3600, []byte{1}); res.StatusCode != 201 {
			t.Fatalf("보내기 %d = %d", i, res.StatusCode)
		}
	}
	_, f = e.fetch(b, "/v1/envelopes")
	if len(f.Envelopes) != 100 || f.More {
		t.Fatalf("100개 = %d more=%v", len(f.Envelopes), f.More)
	}
	advance(e, time.Minute) // IP 제한(120/분) 회복
	e.send(b, 3600, []byte{1})
	_, f = e.fetch(b, "/v1/envelopes")
	if len(f.Envelopes) != 100 || !f.More {
		t.Fatalf("101개 = %d more=%v", len(f.Envelopes), f.More)
	}
	// 잘못된 쿼리
	for _, q := range []string{"?limit=0", "?limit=101", "?limit=01", "?after=-1", "?after=01", "?x=1", "?after=1&after=2", "?limit=", "?after=99999999999999999999", "?limit=1%30"} {
		expectError(t, e.do(e.signedRequest(a, "GET", "/v1/envelopes"+q, nil)), 400, "bad_request")
	}
}

func TestSeqNeverReused(t *testing.T) {
	e := newEnv(t, nil)
	a := newDevice(t)
	e.register(a)
	e.send(a, 3600, []byte("1"))
	_, f := e.fetch(a, "/v1/envelopes")
	first := f.Envelopes[0]
	e.ack(a, first.ID)
	e.send(a, 3600, []byte("2"))
	_, f = e.fetch(a, "/v1/envelopes")
	if len(f.Envelopes) != 1 || f.Envelopes[0].Seq <= first.Seq {
		t.Fatalf("seq 재사용: %d → %+v", first.Seq, f.Envelopes)
	}
}

func TestAckDeletesOnlyMine(t *testing.T) {
	e := newEnv(t, nil)
	a, b := newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	e.send(a, 3600, []byte("a"))
	e.send(b, 3600, []byte("b"))
	_, fa := e.fetch(a, "/v1/envelopes")
	_, fb := e.fetch(b, "/v1/envelopes")
	// a 가 b 의 봉투 ID 를 ack 해도 지워지지 않는다(조용히 무시).
	res := e.ack(a, fb.Envelopes[0].ID, fa.Envelopes[0].ID)
	var out map[string]int64
	decodeJSON(t, res, &out)
	if res.StatusCode != 200 || out["deleted"] != 1 {
		t.Fatalf("ack = %d %v", res.StatusCode, out)
	}
	if _, f := e.fetch(b, "/v1/envelopes"); len(f.Envelopes) != 1 {
		t.Fatal("남의 봉투가 지워짐")
	}
	if _, f := e.fetch(a, "/v1/envelopes"); len(f.Envelopes) != 0 {
		t.Fatal("내 봉투가 안 지워짐")
	}
	// 잘못된 ack
	bad := []string{`{"ids":[]}`, `{"ids":["x"]}`, `{"ids":"x"}`, `{}`, `{"ids":[1]}`, `{"IDS":["` + fa.Envelopes[0].ID + `"]}`}
	for _, body := range bad {
		expectError(t, e.do(e.signedRequest(a, "POST", "/v1/envelopes/ack", []byte(body))), 400, "bad_request")
	}
	many := make([]string, 101)
	for i := range many {
		many[i] = fa.Envelopes[0].ID
	}
	expectError(t, e.ack(a, many...), 400, "bad_request")
	if res := e.ack(a, many[:100]...); res.StatusCode != 200 {
		t.Fatalf("100개 = %d", res.StatusCode)
	}
}

func TestAckIdempotent(t *testing.T) {
	e := newEnv(t, nil)
	a := newDevice(t)
	e.register(a)
	e.send(a, 3600, []byte("a"))
	_, f := e.fetch(a, "/v1/envelopes")
	id := f.Envelopes[0].ID
	var out map[string]int64
	decodeJSON(t, e.ack(a, id, id), &out) // 같은 ID 두 번
	if out["deleted"] != 1 {
		t.Fatalf("첫 ack = %v", out)
	}
	res := e.ack(a, id)
	decodeJSON(t, res, &out)
	if res.StatusCode != 200 || out["deleted"] != 0 {
		t.Fatalf("두 번째 ack = %d %v", res.StatusCode, out)
	}
}

func TestMailboxFull(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxPending = 3 })
	a := newDevice(t)
	e.register(a)
	for i := 0; i < 3; i++ {
		if res := e.send(a, 3600, []byte("x")); res.StatusCode != 201 {
			t.Fatal(res.StatusCode)
		}
	}
	expectError(t, e.send(a, 3600, []byte("x")), 507, "mailbox_full")
	// ack 하면 다시 받는다.
	_, f := e.fetch(a, "/v1/envelopes")
	e.ack(a, f.Envelopes[0].ID)
	if res := e.send(a, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatalf("ack 뒤 = %d", res.StatusCode)
	}
	// 기본값은 2,000
	if MaxPendingDefault != 2000 || New(Config{Store: e.st}).cfg.MaxPending != 2000 {
		t.Fatal("기본 대기 한도가 2,000 이 아님")
	}
}

func TestServerFullDisk(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.DiskLimitBytes = 1 << 20 })
	a := newDevice(t)
	e.register(a)
	if res := e.send(a, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatalf("작은 것 = %d", res.StatusCode)
	}
	// DB 가 이미 쓰는 양 + 이번 body 가 한도를 넘으면 507.
	used, _ := e.st.UsedBytes(t.Context())
	e.srv.cfg.DiskLimitBytes = used + 100
	if res := e.send(a, 3600, make([]byte, 50)); res.StatusCode != 201 {
		t.Fatalf("한도 안 = %d", res.StatusCode)
	}
	used, _ = e.st.UsedBytes(t.Context())
	e.srv.cfg.DiskLimitBytes = used + 100
	expectError(t, e.send(a, 3600, make([]byte, 101)), 507, "server_full")
	if New(Config{Store: e.st}).cfg.DiskLimitBytes != 8<<30 {
		t.Fatal("기본 디스크 한도가 8GiB 가 아님")
	}
}

func FuzzEnvelopeJSON(f *testing.F) {
	f.Add([]byte(`{"to":"AAAAAAAAAAAAAAAAAAAAAA","ttl":3600,"body":"eA"}`))
	f.Add([]byte(`{"to":"AAAAAAAAAAAAAAAAAAAAAA","ttl":3600,"body":"eA","to":"x"}`))
	f.Add([]byte(`{"TO":"AAAAAAAAAAAAAAAAAAAAAA","ttl":3600,"body":"eA"}`))
	f.Add([]byte(`{"to":"AAAAAAAAAAAAAAAAAAAAAA","ttl":1e400,"body":"eA"}`))
	f.Add([]byte(`[[[[[]]]]]`))
	e := newEnv(f, func(c *Config) {
		c.Limits.EnvelopeIP = ratelimit.Rule{Count: 1 << 30, Window: time.Second}
		c.Limits.EnvelopeRecipient = ratelimit.Rule{Count: 1 << 30, Window: time.Second}
		c.MaxPending = 1 << 30
	})
	to := newDevice(f)
	e.register(to)
	f.Fuzz(func(t *testing.T, data []byte) {
		// 받는 사람 ID 를 실제 기기로 바꾼 판도 같이 시험한다.
		for _, body := range [][]byte{data, bytes.ReplaceAll(data, []byte("AAAAAAAAAAAAAAAAAAAAAA"), []byte(to.idStr))} {
			res := e.do(sendReq(to.token, body))
			raw := bodyOf(t, res)
			switch res.StatusCode {
			case 201:
				var out map[string]any
				if err := json.Unmarshal([]byte(raw), &out); err != nil || len(out) != 3 {
					t.Fatalf("201 본문 = %q", raw)
				}
			case 400, 404, 413:
				var out map[string]string
				if err := json.Unmarshal([]byte(raw), &out); err != nil || out["error"] == "" || len(out) != 1 {
					t.Fatalf("오류 본문 = %q", raw)
				}
			default:
				t.Fatalf("예상 밖 상태 %d (%q) for %q", res.StatusCode, raw, body)
			}
		}
	})
}
