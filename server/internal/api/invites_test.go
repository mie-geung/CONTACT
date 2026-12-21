package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/ratelimit"
)

func claimReq(id string) *http.Request {
	body, _ := json.Marshal(map[string]string{"id": id})
	r := httptest.NewRequest("POST", "/v1/invites/claim", bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	r.RemoteAddr = randomIP()
	return r
}

type inviteOut struct {
	ExpiresAt int64 `json:"expires_at"`
}

func TestInviteCreateClaimOnce(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	id := b64(randBytes(16))
	res := e.createInvite(bob, id)
	if res.StatusCode != 201 {
		t.Fatalf("만들기 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	var out inviteOut
	decodeJSON(t, res, &out)
	if out.ExpiresAt != fakeNow.UnixMilli()+24*3600_000 {
		t.Fatalf("expires_at = %d", out.ExpiresAt)
	}
	res = e.do(claimReq(id))
	if res.StatusCode != 200 || bodyOf(t, res) != "{}\n" {
		t.Fatalf("claim = %d", res.StatusCode)
	}
	expectError(t, e.do(claimReq(id)), 404, "invite_unavailable")
	// 없는 ID 도 같은 응답.
	expectError(t, e.do(claimReq(b64(randBytes(16)))), 404, "invite_unavailable")
	// 형식 오류는 400.
	expectError(t, e.do(claimReq("abc")), 400, "bad_request")
	r := claimReq(id)
	r.Header.Set("Content-Type", "text/plain")
	expectError(t, e.do(r), 415, "unsupported_media_type")
	// 만들기 형식 오류.
	expectError(t, e.createInvite(bob, "short"), 400, "bad_request")
	body := []byte(`{"id":"` + id + `","x":1}`)
	expectError(t, e.do(e.signedRequest(bob, "POST", "/v1/invites", body)), 400, "bad_request")
}

func TestInviteCreateIdempotentSameOwner(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	id := b64(randBytes(16))
	res := e.createInvite(bob, id)
	var first inviteOut
	decodeJSON(t, res, &first)
	advance(e, time.Hour)
	res = e.createInvite(bob, id)
	if res.StatusCode != 200 {
		t.Fatalf("다시 = %d", res.StatusCode)
	}
	var again inviteOut
	decodeJSON(t, res, &again)
	if again.ExpiresAt != first.ExpiresAt {
		t.Fatalf("expires_at 이 바뀜: %d → %d", first.ExpiresAt, again.ExpiresAt)
	}
	// 만료 뒤 같은 ID 로 다시 만들면 새 초대(201, 새 시각).
	advance(e, 24*time.Hour)
	res = e.createInvite(bob, id)
	if res.StatusCode != 201 {
		t.Fatalf("만료 뒤 = %d", res.StatusCode)
	}
}

func TestInviteConflict(t *testing.T) {
	e := newEnv(t, nil)
	bob, eve := newDevice(t), newDevice(t)
	e.register(bob)
	e.register(eve)
	id := b64(randBytes(16))
	e.createInvite(bob, id)
	expectError(t, e.createInvite(eve, id), 409, "conflict")
}

func TestInviteExpired(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	id := b64(randBytes(16))
	e.createInvite(bob, id)
	advance(e, 24*time.Hour) // expires_at 과 같은 시각 = 만료
	expectError(t, e.do(claimReq(id)), 404, "invite_unavailable")
}

func TestInviteLimit20(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	for i := 0; i < MaxLiveInvites; i++ {
		if res := e.createInvite(bob, b64(randBytes(16))); res.StatusCode != 201 {
			t.Fatalf("%d번째 = %d", i, res.StatusCode)
		}
	}
	expectError(t, e.createInvite(bob, b64(randBytes(16))), 429, "too_many_invites")
	// 하나를 쓰면(claim) 다시 만들 수 있다.
	id := b64(randBytes(16))
	advance(e, 25*time.Hour) // 모두 만료
	if res := e.createInvite(bob, id); res.StatusCode != 201 {
		t.Fatalf("만료 뒤 = %d", res.StatusCode)
	}
}

func TestInviteRatePerDevice(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Invite.Count = 3; c.Limits.Invite.Window = 24 * time.Hour })
	bob := newDevice(t)
	e.register(bob)
	for i := 0; i < 3; i++ {
		e.createInvite(bob, b64(randBytes(16)))
	}
	res := e.createInvite(bob, b64(randBytes(16)))
	if res.StatusCode != 429 || retryAfter(t, res) < 1 {
		t.Fatalf("네 번째 = %d", res.StatusCode)
	}
}

func TestClaimRatePerIP(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Claim.Count = 2; c.Limits.Claim.Window = time.Hour })
	for i := 0; i < 2; i++ {
		r := claimReq(b64(randBytes(16)))
		r.RemoteAddr = "192.0.2.1:1"
		expectError(t, e.do(r), 404, "invite_unavailable")
	}
	r := claimReq(b64(randBytes(16)))
	r.RemoteAddr = "192.0.2.1:1"
	expectError(t, e.do(r), 429, "rate_limited")
}

func TestInviteConcurrentClaimOneWins(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.Claim = ratelimit.Rule{Count: 1000, Window: time.Hour}
		c.Limits.ConcurrentPerIP = 1000
	})
	bob := newDevice(t)
	e.register(bob)
	id := b64(randBytes(16))
	e.createInvite(bob, id)
	var wg sync.WaitGroup
	var mu sync.Mutex
	codes := map[int]int{}
	start := make(chan struct{})
	for i := 0; i < 100; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			r := claimReq(id)
			<-start
			res := e.do(r)
			mu.Lock()
			codes[res.StatusCode]++
			mu.Unlock()
		}()
	}
	close(start)
	wg.Wait()
	if codes[200] != 1 || codes[404] != 99 {
		t.Fatalf("결과 = %v", codes)
	}
}
