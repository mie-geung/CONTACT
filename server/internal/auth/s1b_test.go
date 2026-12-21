package auth

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"testing"
	"time"
)

func TestIsWeakEd25519PublicKey(t *testing.T) {
	weak := []string{
		"0000000000000000000000000000000000000000000000000000000000000000",
		"0100000000000000000000000000000000000000000000000000000000000000",
		"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
		"c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
		"edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
	}
	for _, h := range weak {
		b, _ := hex.DecodeString(h)
		if !IsWeakEd25519PublicKey(b) {
			t.Errorf("%s 를 약하다고 보지 않음", h)
		}
		b[31] |= 0x80
		if !IsWeakEd25519PublicKey(b) {
			t.Errorf("%s (부호 비트) 를 약하다고 보지 않음", h)
		}
	}
	if !IsWeakEd25519PublicKey(make([]byte, 31)) {
		t.Error("31바이트를 받아들임")
	}
	// 정상 열쇠 1,000개는 약하지 않다. y = p−2(정규형, 작은 위수 아님)도.
	for i := 0; i < 1000; i++ {
		pub, _, _ := ed25519.GenerateKey(rand.Reader)
		if IsWeakEd25519PublicKey(pub) {
			t.Fatalf("정상 열쇠를 거절: %x", pub)
		}
	}
	b, _ := hex.DecodeString("ebffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
	if IsWeakEd25519PublicKey(b) {
		t.Error("y = p−2 를 거절")
	}
}

// TestNonceOverflowWarnsOnce: TTL 전에 밀려난 기록이 있으면 10분에 한 번까지 개수만 알린다.
func TestNonceOverflowWarnsOnce(t *testing.T) {
	c := NewNonceCache(10)
	var calls []int
	c.OnOverflow = func(n int) { calls = append(calls, n) }
	now := time.Unix(1_800_000_000, 0)
	var dev [DeviceIDLen]byte
	add := func(k int) {
		for i := 0; i < k; i++ {
			var n [NonceLen]byte
			rand.Read(n[:])
			if !c.Add(dev, n, now) {
				t.Fatal("새 nonce 를 거절")
			}
		}
	}
	add(10)
	if len(calls) != 0 {
		t.Fatalf("넘치기 전 알림: %v", calls)
	}
	add(25) // 25개 밀려남
	if len(calls) != 1 || calls[0] != 1 {
		t.Fatalf("첫 알림 = %v (첫 넘침에서 1개)", calls)
	}
	now = now.Add(5 * time.Minute)
	add(5) // 10분이 안 지났으므로 모아 둠
	if len(calls) != 1 {
		t.Fatalf("10분 안에 또 알림: %v", calls)
	}
	now = now.Add(5 * time.Minute)
	add(1)
	if len(calls) != 2 || calls[1] != 24+5+1 {
		t.Fatalf("10분 뒤 알림 = %v", calls)
	}
	// TTL 이 지나 자연히 지워지는 것은 넘침이 아니다.
	now = now.Add(NonceTTL + time.Minute)
	add(10)
	now = now.Add(NonceTTL + 11*time.Minute)
	add(10)
	if len(calls) != 2 {
		t.Fatalf("만료는 넘침이 아님: %v", calls)
	}
	if c.Len() != 10 {
		t.Fatalf("Len = %d", c.Len())
	}
}
