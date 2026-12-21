// Package auth 는 요청 서명(PROTOCOL 4장)과 배달 토큰(2·3.2장)을 확인한다.
//
// 서명 확인 순서(4.2): 헤더 형식 → 시각 차이 ≤ 5분 → 기기 찾기(등록 요청 제외) → 서명 검증
// → (기기, nonce) 재사용 검사 → (서버가 기기당 제한) → nonce 기록. 서명을 확인하기 전에는 nonce 를 기록하지 않는다
// (아무나 쓰레기 nonce 로 캐시를 채우지 못하게).
package auth

import (
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"net/http"
	"time"

	"github.com/mie-geung/contact/server/internal/strict"
)

// 서명 관련 오류. api 가 401 과 오류 코드로 바꾼다.
var (
	ErrBadSignature  = errors.New("auth: bad_signature")
	ErrClockSkew     = errors.New("auth: clock_skew")
	ErrReplay        = errors.New("auth: replay")
	ErrUnknownDevice = errors.New("auth: unknown_device")
)

// 헤더 이름(PROTOCOL 4.1).
const (
	HeaderDevice   = "X-Contact-Device"
	HeaderTs       = "X-Contact-Ts"
	HeaderNonce    = "X-Contact-Nonce"
	HeaderSig      = "X-Contact-Sig"
	HeaderDelivery = "X-Contact-Delivery"
)

// MaxSkew 는 서버 시각과 요청 시각의 최대 차이다.
const MaxSkew = 5 * time.Minute

// 크기(바이트).
const (
	DeviceIDLen = 16
	NonceLen    = 16
	SigLen      = ed25519.SignatureSize // 64
	TokenLen    = 32
)

// Headers 는 형식 검사를 통과한 서명 헤더 값이다.
type Headers struct {
	DeviceID [DeviceIDLen]byte
	Nonce    [NonceLen]byte
	TS       int64
	Sig      []byte
	// 서명할 바이트에는 헤더에 쓴 글자 그대로 들어간다.
	tsRaw, nonceRaw string
}

// one 은 헤더가 정확히 한 번 있을 때 그 값을 돌려준다.
func one(h http.Header, name string) (string, bool) {
	v := h.Values(name)
	if len(v) != 1 {
		return "", false
	}
	return v[0], true
}

// ParseHeaders 는 서명 헤더 네 개의 형식을 확인한다. 하나라도 틀리면 ErrBadSignature.
func ParseHeaders(h http.Header) (Headers, error) {
	var out Headers
	dev, ok1 := one(h, HeaderDevice)
	ts, ok2 := one(h, HeaderTs)
	nonce, ok3 := one(h, HeaderNonce)
	sig, ok4 := one(h, HeaderSig)
	if !ok1 || !ok2 || !ok3 || !ok4 {
		return out, ErrBadSignature
	}
	id, err := strict.B64u(dev, DeviceIDLen)
	if err != nil {
		return out, ErrBadSignature
	}
	n, err := strict.B64u(nonce, NonceLen)
	if err != nil {
		return out, ErrBadSignature
	}
	s, err := strict.B64u(sig, SigLen)
	if err != nil {
		return out, ErrBadSignature
	}
	t, err := strict.Uint(ts)
	if err != nil {
		return out, ErrBadSignature
	}
	copy(out.DeviceID[:], id)
	copy(out.Nonce[:], n)
	out.Sig = s
	out.TS = t
	out.tsRaw = ts
	out.nonceRaw = nonce
	return out, nil
}

// SigningBytes 는 서명할 바이트를 만든다(PROTOCOL 4.2, 줄바꿈은 0x0A 하나).
func SigningBytes(method, requestURI, ts, nonce string, body []byte) []byte {
	sum := sha256.Sum256(body)
	out := make([]byte, 0, 16+len(method)+len(requestURI)+len(ts)+len(nonce)+64+5)
	out = append(out, "CONTACT-v1-auth\n"...)
	out = append(out, method...)
	out = append(out, '\n')
	out = append(out, requestURI...)
	out = append(out, '\n')
	out = append(out, ts...)
	out = append(out, '\n')
	out = append(out, nonce...)
	out = append(out, '\n')
	out = append(out, hex.EncodeToString(sum[:])...)
	return out
}

// CheckSkew 는 |now − ts| ≤ 5분인지 본다(경계 포함).
func CheckSkew(ts int64, now time.Time) error {
	d := now.UnixMilli() - ts
	if d < 0 {
		d = -d
	}
	if d < 0 || d > MaxSkew.Milliseconds() { // d < 0: 넘침(아주 큰 ts)
		return ErrClockSkew
	}
	return nil
}

// DeviceIDFromPub 은 device_id = SHA-256(sign_pub)[0:16] 을 만든다.
func DeviceIDFromPub(pub []byte) [DeviceIDLen]byte {
	sum := sha256.Sum256(pub)
	var id [DeviceIDLen]byte
	copy(id[:], sum[:DeviceIDLen])
	return id
}

// Verifier 는 서명과 nonce 를 확인한다.
type Verifier struct {
	Nonces *NonceCache
}

// Precheck 는 헤더 형식과 시각 차이를 본다(기기 찾기·서명 검증 전 단계).
func (v *Verifier) Precheck(r *http.Request, now time.Time) (Headers, error) {
	h, err := ParseHeaders(r.Header)
	if err != nil {
		return h, err
	}
	if err := CheckSkew(h.TS, now); err != nil {
		return h, err
	}
	return h, nil
}

// Verify 는 VerifySignature 와 RecordNonce 를 이어서 한다(사이에 할 일이 없는 등록 요청용).
func (v *Verifier) Verify(h Headers, r *http.Request, body []byte, pub []byte, now time.Time) error {
	if err := v.VerifySignature(h, r, body, pub, now); err != nil {
		return err
	}
	return v.RecordNonce(h, now)
}

// VerifySignature 는 서명을 pub 으로 검증하고, (기기, nonce)가 이미 쓰였는지 본다(기록은 하지 않음).
// 이미 쓰였으면 ErrReplay.
func (v *Verifier) VerifySignature(h Headers, r *http.Request, body []byte, pub []byte, now time.Time) error {
	if len(pub) != ed25519.PublicKeySize {
		return ErrBadSignature
	}
	msg := SigningBytes(r.Method, r.RequestURI, h.tsRaw, h.nonceRaw, body)
	if !ed25519.Verify(ed25519.PublicKey(pub), msg, h.Sig) {
		return ErrBadSignature
	}
	if v.Nonces.Seen(h.DeviceID, h.Nonce, now) {
		return ErrReplay
	}
	return nil
}

// RecordNonce 는 (기기, nonce)를 기록한다. VerifySignature 가 통과한 뒤에만 부른다.
// 그 사이 같은 nonce 가 먼저 기록됐으면(동시에 온 재전송) ErrReplay.
// 서버는 기기당 요청 제한(429)을 VerifySignature 와 이것 사이에 둔다: 429 로 거절한 요청은
// nonce 를 기록하지 않아 캐시가 부풀지 않는다(S1a 넓은 검정 5번).
func (v *Verifier) RecordNonce(h Headers, now time.Time) error {
	if !v.Nonces.Add(h.DeviceID, h.Nonce, now) {
		return ErrReplay
	}
	return nil
}

// ---------------------------------------------------------------------------
// 배달 토큰

// fakeHash 는 받는 기기가 없을 때 비교에 쓰는 고정 값이다(있을 때와 걸리는 시간을 비슷하게).
var fakeHash = sha256.Sum256([]byte("CONTACT-v1 fake delivery hash"))

// ParseDeliveryToken 은 X-Contact-Delivery 헤더(정확히 하나, b64u 32바이트)를 읽는다.
// 형식이 틀리면 strict.ErrBadRequest(400). 기기 존재와 무관하므로 숨길 필요가 없다.
func ParseDeliveryToken(h http.Header) ([]byte, error) {
	v, ok := one(h, HeaderDelivery)
	if !ok {
		return nil, strict.ErrBadRequest
	}
	return strict.B64u(v, TokenLen)
}

// DeliveryMatches 는 SHA-256(token) 과 저장된 hash 를 일정 시간에 비교한다.
// hash 가 nil(기기 없음)이면 가짜 해시와 비교하고 항상 false.
func DeliveryMatches(token, hash []byte) bool {
	sum := sha256.Sum256(token)
	if hash == nil {
		subtle.ConstantTimeCompare(sum[:], fakeHash[:])
		return false
	}
	return subtle.ConstantTimeCompare(sum[:], hash) == 1
}
