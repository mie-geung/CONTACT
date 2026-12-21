package auth

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/strict"
)

var now = time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC)

type key struct {
	pub  ed25519.PublicKey
	priv ed25519.PrivateKey
	id   string
}

func newKey(t *testing.T) key {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	id := DeviceIDFromPub(pub)
	return key{pub, priv, strict.B64uEncode(id[:])}
}

// signed 는 서명 헤더를 단 요청을 만든다. 서명할 값과 실제 요청 값을 따로 줄 수 있게 sign 함수를 받는다.
func signed(t *testing.T, k key, method, uri string, body []byte, ts int64) *http.Request {
	t.Helper()
	r := httptest.NewRequest(method, uri, bytes.NewReader(body))
	nonce := make([]byte, 16)
	_, _ = rand.Read(nonce)
	tsStr := strconv.FormatInt(ts, 10)
	n := strict.B64uEncode(nonce)
	sig := ed25519.Sign(k.priv, SigningBytes(method, uri, tsStr, n, body))
	r.Header.Set(HeaderDevice, k.id)
	r.Header.Set(HeaderTs, tsStr)
	r.Header.Set(HeaderNonce, n)
	r.Header.Set(HeaderSig, strict.B64uEncode(sig))
	return r
}

func verify(v *Verifier, r *http.Request, body []byte, pub []byte) error {
	h, err := v.Precheck(r, now)
	if err != nil {
		return err
	}
	return v.Verify(h, r, body, pub, now)
}

func newVerifier() *Verifier { return &Verifier{Nonces: NewNonceCache(0)} }

func TestSigningBytesExact(t *testing.T) {
	got := SigningBytes("GET", "/v1/envelopes?after=12&limit=100", "1766307600000", "AAAAAAAAAAAAAAAAAAAAAA", nil)
	empty := sha256.Sum256(nil)
	want := "CONTACT-v1-auth\nGET\n/v1/envelopes?after=12&limit=100\n1766307600000\nAAAAAAAAAAAAAAAAAAAAAA\n"
	want += "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
	if string(got) != want || empty[0] != 0xe3 {
		t.Fatalf("서명할 바이트가 다름:\n%q\n%q", got, want)
	}
}

func TestSignatureValid(t *testing.T) {
	k := newKey(t)
	body := []byte(`{"ids":["x"]}`)
	r := signed(t, k, "POST", "/v1/envelopes/ack", body, now.UnixMilli())
	if err := verify(newVerifier(), r, body, k.pub); err != nil {
		t.Fatal(err)
	}
}

func TestSignatureWrongBody(t *testing.T) {
	k := newKey(t)
	r := signed(t, k, "POST", "/v1/envelopes/ack", []byte(`{"ids":["a"]}`), now.UnixMilli())
	if err := verify(newVerifier(), r, []byte(`{"ids":["b"]}`), k.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v", err)
	}
}

func TestSignatureWrongPath(t *testing.T) {
	k := newKey(t)
	r := signed(t, k, "DELETE", "/v1/devices/me", nil, now.UnixMilli())
	r.RequestURI = "/v1/devices/me/push"
	if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v", err)
	}
}

func TestSignatureWrongMethod(t *testing.T) {
	k := newKey(t)
	r := signed(t, k, "DELETE", "/v1/devices/me/push", nil, now.UnixMilli())
	r.Method = "PUT"
	if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v", err)
	}
}

func TestSignatureQueryTampered(t *testing.T) {
	k := newKey(t)
	r := signed(t, k, "GET", "/v1/envelopes?after=0&limit=100", nil, now.UnixMilli())
	r.RequestURI = "/v1/envelopes?after=0&limit=10"
	if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v", err)
	}
	// 쿼리 순서만 바꿔도 다르다.
	r = signed(t, k, "GET", "/v1/envelopes?after=0&limit=100", nil, now.UnixMilli())
	r.RequestURI = "/v1/envelopes?limit=100&after=0"
	if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v", err)
	}
}

func TestClockSkewRejected(t *testing.T) {
	k := newKey(t)
	limit := MaxSkew.Milliseconds()
	for _, d := range []int64{-limit, limit, 0} {
		r := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli()+d)
		if err := verify(newVerifier(), r, nil, k.pub); err != nil {
			t.Errorf("경계 %d 거절: %v", d, err)
		}
	}
	for _, d := range []int64{-limit - 1, limit + 1} {
		r := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli()+d)
		if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrClockSkew) {
			t.Errorf("차이 %d = %v", d, err)
		}
	}
	// 아주 큰 값도 넘침 없이 거절.
	r := signed(t, k, "GET", "/v1/envelopes", nil, 9223372036854775807)
	if err := verify(newVerifier(), r, nil, k.pub); !errors.Is(err, ErrClockSkew) {
		t.Errorf("최대 ts = %v", err)
	}
}

func TestReplayRejected(t *testing.T) {
	k := newKey(t)
	v := newVerifier()
	r := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli())
	if err := verify(v, r, nil, k.pub); err != nil {
		t.Fatal(err)
	}
	if err := verify(v, r, nil, k.pub); !errors.Is(err, ErrReplay) {
		t.Fatalf("재전송 = %v", err)
	}
	// 같은 nonce 라도 다른 기기면 별개.
	k2 := newKey(t)
	r2 := signed(t, k2, "GET", "/v1/envelopes", nil, now.UnixMilli())
	r2.Header.Set(HeaderNonce, r.Header.Get(HeaderNonce))
	ts := r2.Header.Get(HeaderTs)
	sig := ed25519.Sign(k2.priv, SigningBytes("GET", "/v1/envelopes", ts, r.Header.Get(HeaderNonce), nil))
	r2.Header.Set(HeaderSig, strict.B64uEncode(sig))
	if err := verify(v, r2, nil, k2.pub); err != nil {
		t.Fatalf("다른 기기 같은 nonce: %v", err)
	}
}

func TestNonceNotStoredBeforeVerify(t *testing.T) {
	k := newKey(t)
	v := newVerifier()
	r := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli())
	// 틀린 서명(다른 열쇠로 검증)은 nonce 를 기록하지 않는다.
	other := newKey(t)
	if err := verify(v, r, nil, other.pub); !errors.Is(err, ErrBadSignature) {
		t.Fatal(err)
	}
	if v.Nonces.Len() != 0 {
		t.Fatalf("검증 전 nonce 기록됨: %d", v.Nonces.Len())
	}
	// 그래서 진짜 요청은 그 뒤에도 통과한다.
	if err := verify(v, r, nil, k.pub); err != nil {
		t.Fatalf("진짜 요청이 막힘: %v", err)
	}
}

func TestMalformedHeaders(t *testing.T) {
	k := newKey(t)
	base := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli())
	cases := map[string]func(h http.Header){
		"기기 없음":     func(h http.Header) { h.Del(HeaderDevice) },
		"기기 패딩":     func(h http.Header) { h.Set(HeaderDevice, h.Get(HeaderDevice)[:21]+"=") },
		"기기 짧음":     func(h http.Header) { h.Set(HeaderDevice, h.Get(HeaderDevice)[:21]) },
		"기기 두 번":    func(h http.Header) { h.Add(HeaderDevice, h.Get(HeaderDevice)) },
		"nonce 길이":  func(h http.Header) { h.Set(HeaderNonce, h.Get(HeaderNonce)+"A") },
		"nonce 줄바꿈": func(h http.Header) { n := h.Get(HeaderNonce); h.Set(HeaderNonce, n[:10]+"\n"+n[10:21]) },
		"서명 길이":     func(h http.Header) { h.Set(HeaderSig, h.Get(HeaderSig)[:85]) },
		"서명 패딩":     func(h http.Header) { h.Set(HeaderSig, h.Get(HeaderSig)+"==") },
		"ts 앞자리 0":  func(h http.Header) { h.Set(HeaderTs, "0"+h.Get(HeaderTs)) },
		"ts 부호 +":   func(h http.Header) { h.Set(HeaderTs, "+"+h.Get(HeaderTs)) },
		"ts 부호 -":   func(h http.Header) { h.Set(HeaderTs, "-"+h.Get(HeaderTs)) },
		"ts 넘침":     func(h http.Header) { h.Set(HeaderTs, "99999999999999999999") },
		"ts 소수":     func(h http.Header) { h.Set(HeaderTs, h.Get(HeaderTs)+".0") },
		"ts 빈 값":    func(h http.Header) { h.Set(HeaderTs, "") },
		"ts 없음":     func(h http.Header) { h.Del(HeaderTs) },
		"서명 없음":     func(h http.Header) { h.Del(HeaderSig) },
		"nonce 없음":  func(h http.Header) { h.Del(HeaderNonce) },
	}
	for name, mutate := range cases {
		t.Run(name, func(t *testing.T) {
			r := base.Clone(base.Context())
			r.Header = base.Header.Clone()
			mutate(r.Header)
			if _, err := ParseHeaders(r.Header); !errors.Is(err, ErrBadSignature) {
				t.Fatalf("err = %v", err)
			}
		})
	}
}

func TestNonceCacheBoundedAndExpires(t *testing.T) {
	c := NewNonceCache(3)
	var dev [16]byte
	add := func(i byte, at time.Time) bool {
		var n [16]byte
		n[0] = i
		return c.Add(dev, n, at)
	}
	for i := byte(0); i < 5; i++ {
		if !add(i, now) {
			t.Fatal("처음 기록이 거절됨")
		}
	}
	if c.Len() != 3 {
		t.Fatalf("최대 3개여야 함: %d", c.Len())
	}
	// 가장 오래된 0, 1 은 버려졌으므로 다시 받아들여진다(4.2: 넘치면 오래된 것부터 버림).
	if !add(0, now) {
		t.Error("버려진 값이 기억됨")
	}
	if add(4, now) {
		t.Error("최근 값이 잊힘")
	}
	// NonceTTL(11분)이 지나면 잊는다.
	if !add(4, now.Add(NonceTTL)) {
		t.Error("NonceTTL 뒤에도 기억함")
	}
	if c.Len() != 1 {
		t.Errorf("만료 뒤 개수 = %d", c.Len())
	}
}

func TestDeliveryToken(t *testing.T) {
	tok := make([]byte, 32)
	_, _ = rand.Read(tok)
	sum := sha256.Sum256(tok)
	if !DeliveryMatches(tok, sum[:]) {
		t.Fatal("맞는 토큰 거절")
	}
	wrong := append([]byte{}, tok...)
	wrong[0] ^= 1
	if DeliveryMatches(wrong, sum[:]) || DeliveryMatches(tok, nil) {
		t.Fatal("틀린 토큰·없는 기기 허용")
	}
	h := http.Header{}
	h.Set(HeaderDelivery, strict.B64uEncode(tok))
	if got, err := ParseDeliveryToken(h); err != nil || !bytes.Equal(got, tok) {
		t.Fatal(err)
	}
	for _, v := range []string{"", strict.B64uEncode(tok) + "=", strict.B64uEncode(tok[:31]), "x"} {
		h.Set(HeaderDelivery, v)
		if _, err := ParseDeliveryToken(h); !errors.Is(err, strict.ErrBadRequest) {
			t.Errorf("%q = %v", v, err)
		}
	}
	h.Del(HeaderDelivery)
	if _, err := ParseDeliveryToken(h); err == nil {
		t.Error("헤더 없음 허용")
	}
}
