package auth

import (
	"errors"
	"testing"
	"time"
)

// S1a 넓은 검정 4번: ts = 지금+5분으로 서명한 요청을 기록 뒤 정확히 10분에 다시 보내도
// (시각 검사는 경계 포함이라 통과) nonce 가 아직 기억돼 있어 replay 여야 한다.
func TestReplayAtNonceExpiryBoundary(t *testing.T) {
	if NonceTTL <= 2*MaxSkew {
		t.Fatalf("NonceTTL(%v)은 시각 허용 폭 2×MaxSkew(%v)보다 길어야 함", NonceTTL, 2*MaxSkew)
	}
	k := newKey(t)
	v := newVerifier()
	ts := now.Add(MaxSkew).UnixMilli()
	r := signed(t, k, "GET", "/v1/envelopes", nil, ts)
	check := func(at time.Time) error {
		h, err := v.Precheck(r, at)
		if err != nil {
			return err
		}
		return v.Verify(h, r, nil, k.pub, at)
	}
	if err := check(now); err != nil {
		t.Fatalf("처음 = %v", err)
	}
	for _, d := range []time.Duration{2 * MaxSkew, 2*MaxSkew - time.Millisecond, time.Minute} {
		if err := check(now.Add(d)); !errors.Is(err, ErrReplay) {
			t.Fatalf("+%v 재전송 = %v, want replay", d, err)
		}
	}
	// 10분 + 1ms 뒤에는 시각 검사에서 먼저 막힌다.
	if err := check(now.Add(2*MaxSkew + time.Millisecond)); !errors.Is(err, ErrClockSkew) {
		t.Fatalf("+10분+1ms = %v, want clock_skew", err)
	}
}

// S1a 넓은 검정 5번: VerifySignature 는 nonce 를 기록하지 않고, RecordNonce 가 기록한다.
func TestVerifySignatureDoesNotRecord(t *testing.T) {
	k := newKey(t)
	v := newVerifier()
	r := signed(t, k, "GET", "/v1/envelopes", nil, now.UnixMilli())
	h, err := v.Precheck(r, now)
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		if err := v.VerifySignature(h, r, nil, k.pub, now); err != nil {
			t.Fatalf("%d = %v", i, err)
		}
	}
	if v.Nonces.Len() != 0 {
		t.Fatalf("VerifySignature 가 nonce 를 기록함: %d", v.Nonces.Len())
	}
	if err := v.RecordNonce(h, now); err != nil {
		t.Fatal(err)
	}
	if err := v.VerifySignature(h, r, nil, k.pub, now); !errors.Is(err, ErrReplay) {
		t.Fatalf("기록 뒤 VerifySignature = %v, want replay", err)
	}
	// 동시에 두 번 통과한 경우: 두 번째 기록이 replay.
	if err := v.RecordNonce(h, now); !errors.Is(err, ErrReplay) {
		t.Fatalf("두 번째 기록 = %v, want replay", err)
	}
	// 틀린 서명은 replay 보다 먼저 bad_signature.
	other := newKey(t)
	if err := v.VerifySignature(h, r, nil, other.pub, now); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("다른 열쇠 = %v", err)
	}
}

func TestNonceSeen(t *testing.T) {
	c := NewNonceCache(0)
	var d [DeviceIDLen]byte
	var n [NonceLen]byte
	if c.Seen(d, n, now) {
		t.Fatal("기록 전 Seen")
	}
	c.Add(d, n, now)
	if !c.Seen(d, n, now.Add(NonceTTL-time.Millisecond)) || c.Seen(d, n, now.Add(NonceTTL)) {
		t.Fatal("Seen 이 NonceTTL 과 맞지 않음")
	}
}
