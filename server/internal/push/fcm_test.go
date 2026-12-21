package push

import (
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"
)

// verifyRS256 은 가짜 OAuth 쪽에서 assertion JWT 를 공개 열쇠로 확인한다.
func verifyRS256(t testing.TB, pub *rsa.PublicKey, jwt string) (hdr, claims map[string]any, ok bool) {
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		return nil, nil, false
	}
	sig, err := b64.DecodeString(parts[2])
	if err != nil {
		return nil, nil, false
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if rsa.VerifyPKCS1v15(pub, crypto.SHA256, sum[:], sig) != nil {
		return nil, nil, false
	}
	for i, dst := range []*map[string]any{&hdr, &claims} {
		raw, err := b64.DecodeString(parts[i])
		if err != nil || json.Unmarshal(raw, dst) != nil {
			return nil, nil, false
		}
	}
	return hdr, claims, true
}

func TestFCMRequestShape(t *testing.T) {
	r := newRig(t, rigOpts{})
	id := devID(1)
	r.st.set(id, "fcm", fcmTok)
	// 남은 시간 3600.001초 → ttl 올림 3601s.
	r.notifyAndWait(id, r.exp(time.Hour+time.Millisecond))
	reqs := r.fcm.requests()
	if len(reqs) != 1 {
		t.Fatalf("요청 수 = %d", len(reqs))
	}
	q := reqs[0]
	if q.path != "/v1/projects/"+testProj+"/messages:send" {
		t.Fatalf("경로 = %q", q.path)
	}
	if q.proto != "HTTP/2.0" {
		t.Errorf("proto = %q", q.proto)
	}
	if q.header.Get("authorization") != "Bearer ya29.n0" || q.header.Get("content-type") != "application/json" {
		t.Errorf("헤더 = %v", q.header)
	}
	want := `{"message":{"token":"` + fcmTok + `","data":{"k":"n"},"android":{"priority":"high","ttl":"3601s","collapse_key":"new"}}}`
	if string(q.body) != want {
		t.Fatalf("본문 =\n%s\nwant\n%s", q.body, want)
	}
	if strings.Contains(string(q.body), "notification") {
		t.Fatal("notification 필드가 있음")
	}
	// 정확히 1초 남음 → "1s", 1ms 남음 → "1s"(올림).
	for left, ttl := range map[int64]string{1000: "1s", 1: "1s", 604_800_000: "604800s"} {
		b, _ := fcmBody("x", left)
		if !strings.Contains(string(b), `"ttl":"`+ttl+`"`) {
			t.Errorf("left %d → %s", left, b)
		}
	}
}

func TestFCMOAuthAssertion(t *testing.T) {
	var mu sync.Mutex
	var problems []string
	oauth := func(n int, r *http.Request, body []byte) (int, string) {
		bad := func(s string) { mu.Lock(); problems = append(problems, s); mu.Unlock() }
		if r.URL.Path != "/token" || r.Method != http.MethodPost || r.Header.Get("content-type") != "application/x-www-form-urlencoded" {
			bad("요청 모양: " + r.Method + " " + r.URL.Path)
		}
		form, err := url.ParseQuery(string(body))
		if err != nil || form.Get("grant_type") != "urn:ietf:params:oauth:grant-type:jwt-bearer" || len(form) != 2 {
			bad("form")
		}
		hdr, claims, ok := verifyRS256(t, &testRSA(t).PublicKey, form.Get("assertion"))
		if !ok {
			bad("RS256 서명")
			return 401, `{"error":"invalid_grant"}`
		}
		if hdr["alg"] != "RS256" || hdr["typ"] != "JWT" || len(hdr) != 2 {
			bad("머리")
		}
		iat := float64(t0.Unix())
		if claims["iss"] != testEmail || claims["scope"] != "https://www.googleapis.com/auth/firebase.messaging" ||
			claims["aud"] != "https://oauth2.googleapis.com/token" || claims["iat"] != iat || claims["exp"] != iat+3600 || len(claims) != 5 {
			bad("내용")
		}
		return okOAuth(n, r, body)
	}
	r := newRig(t, rigOpts{oauth: oauth})
	r.st.set(devID(1), "fcm", fcmTok)
	r.notifyAndWait(devID(1), r.exp(time.Hour))
	if r.oauth.count() != 1 || r.fcm.count() != 1 {
		t.Fatalf("oauth %d fcm %d", r.oauth.count(), r.fcm.count())
	}
	if len(problems) > 0 {
		t.Fatal(problems)
	}
}

func TestFCMTokenRefresh(t *testing.T) {
	r := newRig(t, rigOpts{oauth: func(n int, rq *http.Request, b []byte) (int, string) {
		time.Sleep(30 * time.Millisecond) // 동시 요청이 겹치게
		return okOAuth(n, rq, b)
	}})
	f := r.svc.fcm
	ctx := context.Background()
	// 동시에 8개가 달라고 해도 OAuth 는 한 번.
	var wg sync.WaitGroup
	got := make([]string, 8)
	for i := range got {
		wg.Add(1)
		go func() {
			defer wg.Done()
			got[i], _ = f.accessToken(ctx)
		}()
	}
	wg.Wait()
	if r.oauth.count() != 1 {
		t.Fatalf("동시 요청에 OAuth %d 번", r.oauth.count())
	}
	for _, g := range got {
		if g != "ya29.n0" {
			t.Fatalf("받은 토큰 = %q", g)
		}
	}
	// 만료(60분) 5분 전까지는 그대로.
	r.clk.Advance(54*time.Minute + 59*time.Second)
	if tok, _ := f.accessToken(ctx); tok != "ya29.n0" || r.oauth.count() != 1 {
		t.Fatalf("54:59 에 새로 받음: %q %d", tok, r.oauth.count())
	}
	r.clk.Advance(time.Second)
	if tok, _ := f.accessToken(ctx); tok != "ya29.n1" || r.oauth.count() != 2 {
		t.Fatalf("55:00 에 새로 받지 않음: %q %d", tok, r.oauth.count())
	}
}

func TestFCM401RefreshesOnce(t *testing.T) {
	r := newRig(t, rigOpts{fcm: func(int, *http.Request, []byte) (int, string) {
		return 401, `{"error":{"code":401,"status":"UNAUTHENTICATED"}}`
	}})
	id := devID(1)
	r.st.set(id, "fcm", fcmTok)
	// 다시 받기는 접근 토큰을 받은 지 1분이 넘었을 때만.
	if _, res := r.svc.fcm.accessToken(context.Background()); res.kind != "" {
		t.Fatal(res.kind)
	}
	r.clk.Advance(2 * time.Minute)
	r.notifyAndWait(id, r.exp(time.Hour))
	reqs := r.fcm.requests()
	if len(reqs) != 2 || r.oauth.count() != 2 {
		t.Fatalf("fcm %d oauth %d, want 2 2", len(reqs), r.oauth.count())
	}
	if reqs[0].header.Get("authorization") == reqs[1].header.Get("authorization") {
		t.Fatal("다시 보낼 때 접근 토큰을 새로 받지 않음")
	}
	if r.st.get(id)[1] != fcmTok {
		t.Fatal("401 로 기기 토큰을 지우면 안 됨")
	}
}

func fcmError(code int, status, errorCode string) string {
	return `{"error":{"code":` + itoa(code) + `,"message":"x","status":"` + status + `","details":[{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"` + errorCode + `"}]}}`
}

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

func fcmRejectCase(t *testing.T, status int, body string, wantClear bool) {
	t.Helper()
	r := newRig(t, rigOpts{fcm: func(int, *http.Request, []byte) (int, string) { return status, body }})
	id := devID(1)
	r.st.set(id, "fcm", fcmTok)
	r.notifyAndWait(id, r.exp(time.Hour))
	if r.fcm.count() != 1 {
		t.Fatalf("요청 수 = %d", r.fcm.count())
	}
	if got := r.st.get(id)[1] == ""; got != wantClear {
		t.Fatalf("%d %s: 지움 = %v want %v", status, body, got, wantClear)
	}
}

func TestFCMUnregisteredRemovesToken(t *testing.T) {
	fcmRejectCase(t, 404, fcmError(404, "NOT_FOUND", "UNREGISTERED"), true)
	// details 가 없고 status 만 있어도.
	fcmRejectCase(t, 404, `{"error":{"code":404,"status":"UNREGISTERED"}}`, true)
}

func TestFCMSenderMismatchRemovesToken(t *testing.T) {
	fcmRejectCase(t, 403, fcmError(403, "PERMISSION_DENIED", "SENDER_ID_MISMATCH"), true)
}

func TestFCMInvalidArgumentKeepsToken(t *testing.T) {
	fcmRejectCase(t, 400, fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT"), false)
	fcmRejectCase(t, 500, fcmError(500, "INTERNAL", "INTERNAL"), false)
	fcmRejectCase(t, 429, fcmError(429, "RESOURCE_EXHAUSTED", "QUOTA_EXCEEDED"), false)
	fcmRejectCase(t, 404, `not json`, false)
}

// TestFCMOAuthFailureKeepsToken: OAuth 가 실패하면 FCM 에 보내지 않고 토큰도 지우지 않는다.
func TestFCMOAuthFailureKeepsToken(t *testing.T) {
	for _, h := range []func(int, *http.Request, []byte) (int, string){
		func(int, *http.Request, []byte) (int, string) { return 400, `{"error":"invalid_grant"}` },
		func(int, *http.Request, []byte) (int, string) { return 200, `{"access_token":"a b","expires_in":3600}` },
		func(int, *http.Request, []byte) (int, string) { return 200, `{"access_token":"ok","expires_in":0}` },
	} {
		r := newRig(t, rigOpts{oauth: h})
		r.st.set(devID(1), "fcm", fcmTok)
		r.notifyAndWait(devID(1), r.exp(time.Hour))
		if r.fcm.count() != 0 || r.st.get(devID(1))[1] != fcmTok {
			t.Fatalf("fcm %d 토큰 %q", r.fcm.count(), r.st.get(devID(1))[1])
		}
		if !strings.Contains(r.log.String(), "oauth_") {
			t.Fatalf("로그 = %s", r.log.String())
		}
	}
}

// TestFCM500WithUnregisteredKeepsToken: 이유 낱말이 UNREGISTERED 여도 HTTP 상태가 404 가 아니면 지우지 않는다
// (S10a 넓은 검정 3번). SENDER_ID_MISMATCH 도 403 일 때만.
func TestFCM500WithUnregisteredKeepsToken(t *testing.T) {
	fcmRejectCase(t, 500, fcmError(500, "INTERNAL", "UNREGISTERED"), false)
	fcmRejectCase(t, 400, fcmError(400, "INVALID_ARGUMENT", "UNREGISTERED"), false)
	fcmRejectCase(t, 500, fcmError(500, "INTERNAL", "SENDER_ID_MISMATCH"), false)
	fcmRejectCase(t, 404, fcmError(404, "NOT_FOUND", "SENDER_ID_MISMATCH"), false)
}

// fcmNotifyMany 는 서로 다른 기기 n 개(FCM)에 알림을 하나씩 넣고 일꾼이 끝낼 때까지 기다린다.
func fcmNotifyMany(t *testing.T, r *rig, from, n int) {
	t.Helper()
	for i := from; i < from+n; i++ {
		id := devID(byte(i))
		r.st.set(id, "fcm", fcmTok)
		if !r.notifyAndWait(id, r.exp(time.Hour)) {
			t.Fatalf("기기 %d 가 대기열에 들어가지 않음", i)
		}
	}
}

// TestOAuthFailureBacksOff: OAuth 가 계속 실패하면 실패를 기억해 쉬는 동안(1분, 이어지면 두 배) 다시 부르지 않는다
// (S10a 넓은 검정 1번).
func TestOAuthFailureBacksOff(t *testing.T) {
	var mu sync.Mutex
	fail := true
	r := newRig(t, rigOpts{workers: 1, oauth: func(n int, rq *http.Request, b []byte) (int, string) {
		mu.Lock()
		defer mu.Unlock()
		if fail {
			return 400, `{"error":"invalid_grant"}`
		}
		return okOAuth(n, rq, b)
	}})
	fcmNotifyMany(t, r, 0, 10)
	if r.oauth.count() != 1 || r.fcm.count() != 0 {
		t.Fatalf("일 10개에 OAuth %d·FCM %d, want 1·0", r.oauth.count(), r.fcm.count())
	}
	if !strings.Contains(r.log.String(), "fcm_auth_paused") {
		t.Fatalf("쉬기 로그 없음: %s", r.log.String())
	}
	r.clk.Advance(61 * time.Second)
	fcmNotifyMany(t, r, 10, 3)
	if r.oauth.count() != 2 {
		t.Fatalf("1분 뒤 OAuth %d, want 2", r.oauth.count())
	}
	r.clk.Advance(61 * time.Second) // 2분 쉬기 중
	fcmNotifyMany(t, r, 20, 3)
	if r.oauth.count() != 2 {
		t.Fatalf("두 배 쉬기 중에 OAuth %d", r.oauth.count())
	}
	r.clk.Advance(60 * time.Second)
	mu.Lock()
	fail = false
	mu.Unlock()
	fcmNotifyMany(t, r, 30, 3)
	if r.oauth.count() != 3 || r.fcm.count() != 3 {
		t.Fatalf("고친 뒤 OAuth %d·FCM %d, want 3·3", r.oauth.count(), r.fcm.count())
	}
}

// TestFCM401DoesNotChurn: FCM 이 계속 401 이면 갓 받은 접근 토큰을 버리고 다시 받지 않고, 쉰다(S10a 넓은 검정 1번).
func TestFCM401DoesNotChurn(t *testing.T) {
	r := newRig(t, rigOpts{workers: 1, fcm: func(int, *http.Request, []byte) (int, string) {
		return 401, `{"error":{"code":401,"status":"UNAUTHENTICATED"}}`
	}})
	fcmNotifyMany(t, r, 0, 10)
	if r.oauth.count() != 1 || r.fcm.count() != 1 {
		t.Fatalf("일 10개에 OAuth %d·FCM %d, want 1·1", r.oauth.count(), r.fcm.count())
	}
	// 쉬기가 지나면 한 번 해 본다: 토큰이 1분 넘었으니 새로 받아 한 번 다시 → 실패 → 2분 쉬기.
	r.clk.Advance(61 * time.Second)
	fcmNotifyMany(t, r, 10, 5)
	if r.oauth.count() != 2 || r.fcm.count() != 3 {
		t.Fatalf("1분 뒤 OAuth %d·FCM %d, want 2·3", r.oauth.count(), r.fcm.count())
	}
	for _, id := range []byte{0, 10} {
		if r.st.get(devID(id))[1] != fcmTok {
			t.Fatal("401 로 기기 토큰을 지우면 안 됨")
		}
	}
}
