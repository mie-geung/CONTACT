package push

import (
	"crypto/ecdsa"
	"crypto/sha256"
	"encoding/json"
	"math/big"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// verifyES256 은 가짜 APNs 쪽에서 JWT 를 공개 열쇠로 확인하고 머리·내용을 돌려준다.
func verifyES256(t testing.TB, pub *ecdsa.PublicKey, jwt string) (hdr, claims map[string]any) {
	t.Helper()
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		t.Fatalf("JWT 조각 수 = %d", len(parts))
	}
	sig, err := b64.DecodeString(parts[2])
	if err != nil || len(sig) != 64 {
		t.Fatalf("서명 길이 = %d %v", len(sig), err)
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(pub, sum[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Fatal("ES256 서명 확인 실패")
	}
	for i, dst := range []*map[string]any{&hdr, &claims} {
		raw, err := b64.DecodeString(parts[i])
		if err != nil || json.Unmarshal(raw, dst) != nil {
			t.Fatalf("JWT 조각 %d 해석 실패", i)
		}
	}
	return hdr, claims
}

func bearer(t testing.TB, h http.Header) string {
	t.Helper()
	v, ok := strings.CutPrefix(h.Get("authorization"), "bearer ")
	if !ok {
		t.Fatalf("authorization = %q", h.Get("authorization"))
	}
	return v
}

func TestAPNsRequestShape(t *testing.T) {
	r := newRig(t, rigOpts{})
	id := devID(1)
	r.st.set(id, "apns", apnsTok)
	expMs := r.exp(time.Hour) + 999 // 초로 내림 확인
	if !r.notifyAndWait(id, expMs) {
		t.Fatal("대기열에 들어가지 않음")
	}
	sid := devID(2)
	r.st.set(sid, "apns_sandbox", apnsTok)
	r.notifyAndWait(sid, expMs)

	reqs := r.apns.requests()
	if len(reqs) != 2 {
		t.Fatalf("요청 수 = %d", len(reqs))
	}
	for i, want := range []string{"/3/device/" + apnsTok, "/sandbox/3/device/" + apnsTok} {
		q := reqs[i]
		if q.path != want {
			t.Errorf("경로 = %q, want %q", q.path, want)
		}
		if q.proto != "HTTP/2.0" {
			t.Errorf("proto = %q (HTTP/2 이어야 함)", q.proto)
		}
		if string(q.body) != `{"aps":{"alert":{"loc-key":"NEW_MESSAGE"},"sound":"default"}}` {
			t.Errorf("본문 = %s", q.body)
		}
		wantH := map[string]string{
			"apns-topic":       testTopic,
			"apns-push-type":   "alert",
			"apns-priority":    "10",
			"apns-collapse-id": "new",
			"apns-expiration":  strconv.FormatInt(expMs/1000, 10),
			"content-type":     "application/json",
		}
		for k, v := range wantH {
			if got := q.header.Get(k); got != v {
				t.Errorf("%s = %q, want %q", k, got, v)
			}
		}
		if !strings.HasPrefix(q.header.Get("authorization"), "bearer ") {
			t.Errorf("authorization = %q", q.header.Get("authorization"))
		}
		if q.header.Get("apns-id") != "" {
			t.Error("apns-id 를 보내면 안 됨")
		}
	}
	if r.st.get(id)[1] != apnsTok {
		t.Fatal("성공했는데 토큰이 지워짐")
	}
}

func TestAPNsJWTValid(t *testing.T) {
	r := newRig(t, rigOpts{})
	id := devID(1)
	r.st.set(id, "apns", apnsTok)
	r.notifyAndWait(id, r.exp(time.Hour))
	q := r.apns.requests()[0]
	hdr, claims := verifyES256(t, &testEC(t).PublicKey, bearer(t, q.header))
	if hdr["alg"] != "ES256" || hdr["kid"] != testKeyID || len(hdr) != 2 {
		t.Fatalf("머리 = %v", hdr)
	}
	if claims["iss"] != testTeamID || claims["iat"] != float64(t0.Unix()) || len(claims) != 2 {
		t.Fatalf("내용 = %v", claims)
	}
}

func TestAPNsJWTRefresh(t *testing.T) {
	r := newRig(t, rigOpts{})
	a := r.svc.apns
	first, _ := a.token()
	r.clk.Advance(49 * time.Minute)
	if same, _ := a.token(); same != first {
		t.Fatal("49분에 JWT 가 바뀜")
	}
	r.clk.Advance(2 * time.Minute)
	second, _ := a.token()
	if second == first {
		t.Fatal("51분에도 같은 JWT")
	}
	_, claims := verifyES256(t, &testEC(t).PublicKey, second)
	if claims["iat"] != float64(t0.Add(51*time.Minute).Unix()) {
		t.Fatalf("새 iat = %v", claims["iat"])
	}
	// 시계가 거꾸로 가면(iat 이 미래) 새로 만든다.
	r.clk.Set(t0)
	if third, _ := a.token(); third == second {
		t.Fatal("시계가 거꾸로 갔는데 같은 JWT")
	}
}

func TestAPNsExpiredProviderTokenRetriesOnce(t *testing.T) {
	for _, reason := range []string{"ExpiredProviderToken", "InvalidProviderToken"} {
		t.Run(reason, func(t *testing.T) {
			// 늘 403 을 줘도 두 번(처음 + 새 JWT 로 한 번)만 보낸다.
			r := newRig(t, rigOpts{apns: func(int, *http.Request, []byte) (int, string) {
				return 403, `{"reason":"` + reason + `"}`
			}})
			id := devID(1)
			r.st.set(id, "apns", apnsTok)
			// 다시 만들기는 JWT 가 20분 넘었을 때만(Apple: 20분보다 자주 바꾸지 말 것).
			if _, err := r.svc.apns.token(); err != nil {
				t.Fatal(err)
			}
			r.clk.Advance(21 * time.Minute)
			r.notifyAndWait(id, r.exp(time.Hour))
			reqs := r.apns.requests()
			if len(reqs) != 2 {
				t.Fatalf("요청 수 = %d, want 2", len(reqs))
			}
			if bearer(t, reqs[0].header) == bearer(t, reqs[1].header) {
				t.Fatal("다시 보낼 때 JWT 를 새로 만들지 않음")
			}
			if r.st.get(id)[1] != apnsTok {
				t.Fatal("인증 오류로 기기 토큰을 지우면 안 됨")
			}
		})
	}
	// 두 번째에 성공하면 끝.
	r := newRig(t, rigOpts{apns: func(n int, _ *http.Request, _ []byte) (int, string) {
		if n == 0 {
			return 403, `{"reason":"ExpiredProviderToken"}`
		}
		return 200, ""
	}})
	r.st.set(devID(1), "apns", apnsTok)
	r.svc.apns.token()
	r.clk.Advance(21 * time.Minute)
	r.notifyAndWait(devID(1), r.exp(time.Hour))
	if r.apns.count() != 2 {
		t.Fatalf("요청 수 = %d", r.apns.count())
	}
	// 20분이 안 된 JWT 가 거절되면 새로 만들지 않고 다시 보내지도 않는다(키·ID·시계 문제라 새로 만들어도 소용없음).
	r = newRig(t, rigOpts{apns: func(int, *http.Request, []byte) (int, string) {
		return 403, `{"reason":"InvalidProviderToken"}`
	}})
	r.st.set(devID(1), "apns", apnsTok)
	r.notifyAndWait(devID(1), r.exp(time.Hour))
	if r.apns.count() != 1 {
		t.Fatalf("젊은 JWT 거절에 요청 수 = %d, want 1", r.apns.count())
	}
}

// TestAPNsInvalidProviderTokenDoesNotChurn: 인증 오류가 계속되면 알림마다 JWT 를 새로 만들어 다시 보내지 않는다
// (S10a 넓은 검정 1번). 쉬는 동안(1분, 이어지면 두 배·최대 20분)은 요청 없이 끝내고, 지나면 다시 해 본다.
func TestAPNsInvalidProviderTokenDoesNotChurn(t *testing.T) {
	var mu sync.Mutex
	fail := true
	r := newRig(t, rigOpts{workers: 1, apns: func(int, *http.Request, []byte) (int, string) {
		mu.Lock()
		defer mu.Unlock()
		if fail {
			return 403, `{"reason":"InvalidProviderToken"}`
		}
		return 200, ""
	}})
	notifyMany := func(from, n int) {
		t.Helper()
		for i := from; i < from+n; i++ {
			id := devID(byte(i))
			r.st.set(id, "apns", apnsTok)
			if !r.notifyAndWait(id, r.exp(time.Hour)) {
				t.Fatalf("기기 %d 가 대기열에 들어가지 않음", i)
			}
		}
	}
	jwts := func() int {
		seen := map[string]bool{}
		for _, q := range r.apns.requests() {
			seen[bearer(t, q.header)] = true
		}
		return len(seen)
	}
	notifyMany(0, 10)
	if r.apns.count() != 1 || jwts() != 1 {
		t.Fatalf("일 10개에 요청 %d·JWT %d, want 1·1", r.apns.count(), jwts())
	}
	if !strings.Contains(r.log.String(), "apns_auth_paused") {
		t.Fatalf("쉬기 로그 없음: %s", r.log.String())
	}
	// 1분 쉬기가 지나면 한 번 해 본다(JWT 는 아직 20분이 안 돼 그대로). 실패 → 2분 쉬기.
	r.clk.Advance(61 * time.Second)
	notifyMany(10, 5)
	if r.apns.count() != 2 || jwts() != 1 {
		t.Fatalf("1분 뒤 요청 %d·JWT %d, want 2·1", r.apns.count(), jwts())
	}
	r.clk.Advance(61 * time.Second)
	notifyMany(20, 3)
	if r.apns.count() != 2 {
		t.Fatalf("두 배(2분) 쉬기 중에 보냄: %d", r.apns.count())
	}
	// JWT 가 20분 넘으면 새로 만들어 한 번 다시(요청 2번) → 그래도 실패 → 4분 쉬기.
	r.clk.Advance(20 * time.Minute)
	notifyMany(30, 3)
	if r.apns.count() != 4 || jwts() != 2 {
		t.Fatalf("20분 뒤 요청 %d·JWT %d, want 4·2", r.apns.count(), jwts())
	}
	// 고쳐진 뒤 쉬기가 지나면 다시 가고, 성공하면 쉬기가 풀려 모두 보낸다.
	mu.Lock()
	fail = false
	mu.Unlock()
	r.clk.Advance(5 * time.Minute)
	notifyMany(40, 3)
	if r.apns.count() != 7 || jwts() != 2 {
		t.Fatalf("고친 뒤 요청 %d·JWT %d, want 7·2", r.apns.count(), jwts())
	}
}

// apnsRejectCase 는 APNs 가 status·reason 으로 답할 때 토큰이 지워지는지(wantClear) 본다.
func apnsRejectCase(t *testing.T, status int, reason string, wantClear bool) {
	t.Helper()
	r := newRig(t, rigOpts{apns: func(int, *http.Request, []byte) (int, string) {
		return status, `{"reason":"` + reason + `"}`
	}})
	id := devID(1)
	r.st.set(id, "apns", apnsTok)
	r.notifyAndWait(id, r.exp(time.Hour))
	if r.apns.count() != 1 {
		t.Fatalf("요청 수 = %d (다시 보내면 안 됨)", r.apns.count())
	}
	got := r.st.get(id)[1] == ""
	if got != wantClear {
		t.Fatalf("%d %s: 토큰 지움 = %v, want %v", status, reason, got, wantClear)
	}
}

func TestAPNs410RemovesToken(t *testing.T) {
	apnsRejectCase(t, 410, "Unregistered", true)
	apnsRejectCase(t, 410, "ExpiredToken", true)
}

func TestAPNsBadDeviceTokenRemovesToken(t *testing.T) {
	apnsRejectCase(t, 400, "BadDeviceToken", true)
	apnsRejectCase(t, 400, "DeviceTokenNotForTopic", true)
	apnsRejectCase(t, 400, "BadTopic", false)
	// 16진이 아닌 토큰은 Apple 에 보내지 않고 지운다.
	r := newRig(t, rigOpts{})
	id := devID(1)
	r.st.set(id, "apns", "not-hex/../x")
	r.notifyAndWait(id, r.exp(time.Hour))
	if r.apns.count() != 0 || r.st.get(id)[1] != "" {
		t.Fatalf("요청 %d, 토큰 %q", r.apns.count(), r.st.get(id)[1])
	}
}

func TestAPNs500KeepsToken(t *testing.T) {
	apnsRejectCase(t, 500, "InternalServerError", false)
	apnsRejectCase(t, 503, "ServiceUnavailable", false)
	apnsRejectCase(t, 429, "TooManyRequests", false)
	apnsRejectCase(t, 403, "BadCertificate", false)
}
