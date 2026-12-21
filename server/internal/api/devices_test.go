package api

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
)

func TestRegisterNewAndIdempotent(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	res := e.do(e.registerReq(d))
	if res.StatusCode != http.StatusCreated {
		t.Fatalf("처음 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	var out map[string]string
	decodeJSON(t, res, &out)
	if out["device_id"] != d.idStr || len(out) != 1 {
		t.Fatalf("본문 = %v", out)
	}
	res = e.do(e.registerReq(d)) // 새 nonce, 같은 열쇠
	if res.StatusCode != http.StatusOK {
		t.Fatalf("두 번째 = %d", res.StatusCode)
	}
	decodeJSON(t, res, &out)
	if out["device_id"] != d.idStr {
		t.Fatalf("본문 = %v", out)
	}
	// 같은 요청을 그대로 다시 보내면 재전송(401 replay).
	r := e.registerReq(d)
	body, _ := json.Marshal(map[string]string{"sign_pub": b64(d.pub), "delivery_hash": b64(d.hash())})
	if res := e.do(cloneWithBody(r, body)); res.StatusCode != 200 {
		t.Fatalf("세 번째 = %d", res.StatusCode)
	}
	expectError(t, e.do(cloneWithBody(r, body)), 401, "replay")
}

func TestRegisterUpdatesDeliveryHash(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	oldToken := d.token
	d.token = bytes.Repeat([]byte{7}, 32)
	e.register(d)
	dev, _ := e.st.GetDevice(context.Background(), d.id)
	if !bytes.Equal(dev.DeliveryHash, d.hash()) {
		t.Fatal("delivery_hash 가 바뀌지 않음")
	}
	// 옛 토큰으로는 보낼 수 없다.
	res := e.do(sendReq(oldToken, sendBody(d, 3600, []byte("x"))))
	expectError(t, res, 404, "unknown_recipient")
	if res := e.send(d, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatalf("새 토큰 = %d", res.StatusCode)
	}
}

func TestRegisterMaxDevices(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxDevices = 2 })
	a, b, c := newDevice(t), newDevice(t), newDevice(t)
	e.register(a)
	e.register(b)
	expectError(t, e.do(e.registerReq(c)), 507, "server_full")
	// 이미 있는 기기는 다시 등록할 수 있다.
	if res := e.do(e.registerReq(a)); res.StatusCode != 200 {
		t.Fatalf("기존 기기 = %d", res.StatusCode)
	}
}

func TestRegisterIDMismatch(t *testing.T) {
	e := newEnv(t, nil)
	d, other := newDevice(t), newDevice(t)
	// 본문은 d 의 열쇠, 헤더 기기 ID 는 other 의 것(서명은 d 가 함).
	body, _ := json.Marshal(map[string]string{"sign_pub": b64(d.pub), "delivery_hash": b64(d.hash())})
	signer := *d
	signer.idStr = other.idStr
	expectError(t, e.do(e.signedRequest(&signer, "POST", "/v1/devices", body)), 401, "bad_signature")
	// 남의 공개 열쇠로 등록하려 해도(서명을 못 하므로) 거절.
	body, _ = json.Marshal(map[string]string{"sign_pub": b64(other.pub), "delivery_hash": b64(d.hash())})
	signer = *d
	signer.idStr = other.idStr
	expectError(t, e.do(e.signedRequest(&signer, "POST", "/v1/devices", body)), 401, "bad_signature")
	if dev, _ := e.st.GetDevice(context.Background(), other.id); dev != nil {
		t.Fatal("남의 열쇠로 등록됨")
	}
}

func TestRegisterBadBody(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Register = ratelimit.Rule{Count: 1000, Window: time.Hour} })
	d := newDevice(t)
	cases := map[string]string{
		"모르는 필드":  `{"sign_pub":"` + b64(d.pub) + `","delivery_hash":"` + b64(d.hash()) + `","x":1}`,
		"패딩":      `{"sign_pub":"` + b64(d.pub) + `=","delivery_hash":"` + b64(d.hash()) + `"}`,
		"짧은 열쇠":   `{"sign_pub":"` + b64(d.pub[:31]) + `","delivery_hash":"` + b64(d.hash()) + `"}`,
		"해시 없음":   `{"sign_pub":"` + b64(d.pub) + `"}`,
		"대소문자 키":  `{"Sign_pub":"` + b64(d.pub) + `","delivery_hash":"` + b64(d.hash()) + `"}`,
		"JSON 아님": `x`,
		"뒤에 데이터":  `{"sign_pub":"` + b64(d.pub) + `","delivery_hash":"` + b64(d.hash()) + `"}{}`,
		"배열":      `[]`,
		"중복 키":    `{"sign_pub":"` + b64(d.pub) + `","sign_pub":"` + b64(d.pub) + `","delivery_hash":"` + b64(d.hash()) + `"}`,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			expectError(t, e.do(e.signedRequest(d, "POST", "/v1/devices", []byte(body))), 400, "bad_request")
		})
	}
	// Content-Type 틀림 415, 너무 큼 413
	r := e.registerReq(d)
	r.Header.Set("Content-Type", "text/plain")
	expectError(t, e.do(r), 415, "unsupported_media_type")
	big := []byte(`{"sign_pub":"` + strings.Repeat("A", 2000) + `"}`)
	expectError(t, e.do(e.signedRequest(d, "POST", "/v1/devices", big)), 413, "too_large")
	// 모르는 쿼리
	body, _ := json.Marshal(map[string]string{"sign_pub": b64(d.pub), "delivery_hash": b64(d.hash())})
	expectError(t, e.do(e.signedRequest(d, "POST", "/v1/devices?x=1", body)), 400, "bad_request")
}

func TestUnknownDevice(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t) // 등록하지 않음
	expectError(t, e.do(e.signedRequest(d, "GET", "/v1/envelopes", nil)), 401, "unknown_device")
	expectError(t, e.do(e.signedRequest(d, "DELETE", "/v1/devices/me", nil)), 401, "unknown_device")
}

func TestSignedRequestErrors(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	// 서명 헤더 없음
	r := e.signedRequest(d, "GET", "/v1/envelopes", nil)
	r.Header.Del(auth.HeaderSig)
	expectError(t, e.do(r), 401, "bad_signature")
	// 다른 열쇠로 서명
	other := newDevice(t)
	fake := *other
	fake.idStr = d.idStr
	expectError(t, e.do(e.signedRequest(&fake, "GET", "/v1/envelopes", nil)), 401, "bad_signature")
	// 시각 차이: 본문에 now
	res := e.do(e.signedRequestAt(d, "GET", "/v1/envelopes", nil, fakeNow.UnixMilli()-300_001))
	if res.StatusCode != 401 {
		t.Fatalf("상태 = %d", res.StatusCode)
	}
	var v map[string]any
	decodeJSON(t, res, &v)
	if v["error"] != "clock_skew" || int64(v["now"].(float64)) != fakeNow.UnixMilli() || len(v) != 2 {
		t.Fatalf("본문 = %v", v)
	}
	// 재전송
	r = e.signedRequest(d, "GET", "/v1/envelopes", nil)
	if res := e.do(r.Clone(r.Context())); res.StatusCode != 200 {
		t.Fatalf("첫 요청 = %d", res.StatusCode)
	}
	expectError(t, e.do(r.Clone(r.Context())), 401, "replay")
	// 본문이 있으면 안 되는 요청에 본문 → 413
	r = e.signedRequest(d, "DELETE", "/v1/devices/me/push", []byte("x"))
	expectError(t, e.do(r), 413, "too_large")
	// 모르는 쿼리
	expectError(t, e.do(e.signedRequest(d, "DELETE", "/v1/devices/me/push?a=1", nil)), 400, "bad_request")
}

func TestDeleteDeviceRemovesEverything(t *testing.T) {
	e := newEnv(t, nil)
	me, friend := newDevice(t), newDevice(t)
	e.register(me)
	e.register(friend)
	e.send(me, 3600, []byte("to me"))
	e.send(friend, 3600, []byte("to friend"))
	put, _ := json.Marshal(map[string]string{"kind": "fcm", "token": "abc"})
	if res := e.do(e.signedRequest(me, "PUT", "/v1/devices/me/push", put)); res.StatusCode != 204 {
		t.Fatalf("push = %d", res.StatusCode)
	}
	// 초대·blob 은 실제 API 로 만든다(S1b). 친구에게 온 blob 은 남아야 한다.
	if res := e.createInvite(me, b64(randomID())); res.StatusCode != 201 {
		t.Fatalf("초대 = %d", res.StatusCode)
	}
	e.upload(me, []byte("photo to me"))
	friendBlob := e.upload(friend, []byte("photo to friend"))
	// 실시간 연결도 열어 둔다.
	ts := e.startHTTP(t, nil)
	conn := dialRawWS(t, ts, e.wsHeaders(me))

	if res := e.do(e.signedRequest(me, "DELETE", "/v1/devices/me", nil)); res.StatusCode != 204 {
		t.Fatalf("삭제 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	dv, ev, bl, iv, err := e.st.CountRows(context.Background(), me.id)
	if err != nil || dv+ev+bl+iv != 0 {
		t.Fatalf("남은 행: 기기 %d 봉투 %d blob %d 초대 %d (%v)", dv, ev, bl, iv, err)
	}
	if _, ev, bl, _, _ := e.st.CountRows(context.Background(), friend.id); ev != 1 || bl != 1 {
		t.Fatal("친구의 봉투·blob 이 지워짐")
	}
	// blob 파일은 친구 것만 남고, 실시간 연결은 닫힌다.
	if files := e.blobFiles(); len(files) != 1 || files[0] != friendBlob.ID {
		t.Fatalf("blob 파일 = %v", files)
	}
	conn.expectCloseCode(4001, 5*time.Second)
	e.mu.Lock()
	called := len(e.deleted) == 1 && bytes.Equal(e.deleted[0], me.id)
	e.mu.Unlock()
	if !called {
		t.Fatal("OnDeviceDeleted 가 불리지 않음")
	}
}

func TestDeletedDeviceCannotFetch(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	e.do(e.signedRequest(d, "DELETE", "/v1/devices/me", nil))
	expectError(t, e.do(e.signedRequest(d, "GET", "/v1/envelopes", nil)), 401, "unknown_device")
	// 토큰으로 보내기도 404.
	expectError(t, e.send(d, 3600, []byte("x")), 404, "unknown_recipient")
	// 같은 열쇠로 다시 등록하면(앱의 401 unknown_device 처리, PROTOCOL 3.2) 다시 쓸 수 있다.
	e.register(d)
	if code, _ := e.fetch(d, "/v1/envelopes"); code != 200 {
		t.Fatalf("다시 등록 뒤 가져오기 = %d", code)
	}
}

func TestPushTokenValidation(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	put := func(v any) *http.Response {
		b, _ := json.Marshal(v)
		return e.do(e.signedRequest(d, "PUT", "/v1/devices/me/push", b))
	}
	for _, kind := range []string{"apns", "apns_sandbox", "fcm"} {
		if res := put(map[string]string{"kind": kind, "token": "tok:EN-_" + kind}); res.StatusCode != 204 {
			t.Fatalf("%s = %d", kind, res.StatusCode)
		}
	}
	if res := put(map[string]string{"kind": "fcm", "token": strings.Repeat("a", 4096)}); res.StatusCode != 204 {
		t.Fatalf("4096바이트 = %d", res.StatusCode)
	}
	k, tok, _ := e.st.Push(context.Background(), d.id)
	if k != "fcm" || len(tok) != 4096 {
		t.Fatalf("저장된 값 %q %d", k, len(tok))
	}
	bad := []any{
		map[string]string{"kind": "gcm", "token": "x"},
		map[string]string{"kind": "APNS", "token": "x"},
		map[string]string{"kind": "fcm", "token": ""},
		map[string]string{"kind": "fcm", "token": strings.Repeat("a", 4097)},
		map[string]string{"kind": "fcm", "token": "a\nb"},
		map[string]string{"kind": "fcm", "token": "a\x7fb"},
		map[string]string{"kind": "fcm", "token": "한글"},
		map[string]string{"kind": "fcm"},
		map[string]any{"kind": "fcm", "token": 1},
		map[string]string{"kind": "fcm", "token": "x", "extra": "y"},
	}
	for _, v := range bad {
		res := put(v)
		if res.StatusCode != 400 {
			t.Errorf("%v = %d", v, res.StatusCode)
		}
	}
	if res := e.do(e.signedRequest(d, "DELETE", "/v1/devices/me/push", nil)); res.StatusCode != 204 {
		t.Fatalf("지우기 = %d", res.StatusCode)
	}
	if k, tok, _ := e.st.Push(context.Background(), d.id); k != "" || tok != "" {
		t.Fatal("토큰이 남음")
	}
	// 지운 뒤 또 지워도 204(멱등).
	if res := e.do(e.signedRequest(d, "DELETE", "/v1/devices/me/push", nil)); res.StatusCode != 204 {
		t.Fatalf("다시 지우기 = %d", res.StatusCode)
	}
}

func TestInactiveDevicePurgedAfter90Days(t *testing.T) {
	e := newEnv(t, nil)
	old, active := newDevice(t), newDevice(t)
	e.register(old)
	e.register(active)
	e.send(old, 604800, []byte("x"))
	cl := &store.Cleaner{Store: e.st, Clock: e.clk, OnDeviceDeleted: e.srv.cfg.OnDeviceDeleted}
	for i := 0; i < 91; i++ {
		advance(e, 24*time.Hour)
		if code, _ := e.fetch(active, "/v1/envelopes"); code != 200 {
			t.Fatal("활성 기기 가져오기 실패")
		}
		if _, err := cl.CleanupOnce(context.Background(), e.clk.Now()); err != nil {
			t.Fatal(err)
		}
	}
	expectError(t, e.do(e.signedRequest(old, "GET", "/v1/envelopes", nil)), 401, "unknown_device")
	if code, _ := e.fetch(active, "/v1/envelopes"); code != 200 {
		t.Fatal("쓰던 기기가 지워짐")
	}
}

func TestLastSeenWrittenOncePerDay(t *testing.T) {
	e := newEnv(t, nil)
	d := newDevice(t)
	e.register(d)
	ctx := context.Background()
	today := store.Day(fakeNow)
	if day, _ := e.st.LastSeenDay(ctx, d.id); day != today {
		t.Fatalf("등록 때 last_seen_day = %d, want %d", day, today)
	}
	// DB 값을 일부러 바꿔 두면, 같은 날의 서명 요청은 다시 쓰지 않는다(메모리에 "오늘 씀").
	db, _ := sql.Open("sqlite", e.st.Path())
	defer db.Close()
	db.Exec(`UPDATE devices SET last_seen_day = 1`)
	e.fetch(d, "/v1/envelopes")
	if day, _ := e.st.LastSeenDay(ctx, d.id); day != 1 {
		t.Fatalf("같은 날 다시 씀: %d", day)
	}
	// 다음 날 첫 요청은 쓴다. 그다음 요청은 안 씀.
	advance(e, 24*time.Hour)
	e.fetch(d, "/v1/envelopes")
	if day, _ := e.st.LastSeenDay(ctx, d.id); day != today+1 {
		t.Fatalf("다음 날 = %d", day)
	}
	db.Exec(`UPDATE devices SET last_seen_day = 1`)
	e.fetch(d, "/v1/envelopes")
	if day, _ := e.st.LastSeenDay(ctx, d.id); day != 1 {
		t.Fatalf("다음 날 두 번째 요청이 다시 씀: %d", day)
	}
}

// TestAPNsTokenLowercased: APNs 토큰은 소문자로 맞춰 저장한다. 대소문자만 다른 같은 토큰을
// 다시 깐 iPhone 이 보내도 옛 기기의 토큰이 지워진다(S10a 넓은 검정 7번). FCM 토큰은 그대로.
func TestAPNsTokenLowercased(t *testing.T) {
	e := newEnv(t, nil)
	old, fresh, f := newDevice(t), newDevice(t), newDevice(t)
	for _, d := range []*device{old, fresh, f} {
		e.register(d)
	}
	put := func(d *device, kind, tok string) {
		t.Helper()
		b, _ := json.Marshal(map[string]string{"kind": kind, "token": tok})
		if res := e.do(e.signedRequest(d, "PUT", "/v1/devices/me/push", b)); res.StatusCode != 204 {
			t.Fatalf("PUT = %d", res.StatusCode)
		}
	}
	ctx := context.Background()
	put(old, "apns", "AB12CD")
	if _, tok, _ := e.st.Push(ctx, old.id); tok != "ab12cd" {
		t.Fatalf("저장된 APNs 토큰 = %q", tok)
	}
	put(fresh, "apns_sandbox", "ab12cD")
	if _, tok, _ := e.st.Push(ctx, old.id); tok != "" {
		t.Fatalf("대소문자만 다른 같은 토큰인데 옛 기기 것이 남음: %q", tok)
	}
	if k, tok, _ := e.st.Push(ctx, fresh.id); k != "apns_sandbox" || tok != "ab12cd" {
		t.Fatalf("새 기기 = %q %q", k, tok)
	}
	put(f, "fcm", "Fcm:Token_AB")
	if _, tok, _ := e.st.Push(ctx, f.id); tok != "Fcm:Token_AB" {
		t.Fatalf("FCM 토큰이 바뀜: %q", tok)
	}
}
