package ratelimit

import (
	"bytes"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"sync"
	"testing"
	"time"
)

var t0 = time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC)

func TestIPv6GroupedBy64(t *testing.T) {
	a := netip.MustParseAddr("2001:db8:1:2:aaaa::1")
	b := netip.MustParseAddr("2001:db8:1:2:ffff:ffff:ffff:ffff")
	c := netip.MustParseAddr("2001:db8:1:3::1")
	if !bytes.Equal(IPGroup(a), IPGroup(b)) {
		t.Error("같은 /64 가 다르게 묶임")
	}
	if bytes.Equal(IPGroup(a), IPGroup(c)) {
		t.Error("다른 /64 가 같게 묶임")
	}
	v4 := netip.MustParseAddr("192.0.2.1")
	mapped := netip.MustParseAddr("::ffff:192.0.2.1")
	if !bytes.Equal(IPGroup(v4), IPGroup(mapped)) {
		t.Error("IPv4-mapped 가 IPv4 와 다름")
	}
	if bytes.Equal(IPGroup(v4), IPGroup(netip.MustParseAddr("192.0.2.2"))) {
		t.Error("IPv4 는 주소마다 따로여야 함")
	}
	// 실제 제한에서도 같은 /64 의 두 주소는 버킷 하나를 같이 쓴다.
	k := NewKeyer()
	l := NewLimiter(Rule{Count: 1, Window: time.Minute}, 0)
	if ok, _ := l.Allow(k.IPKey(a), t0); !ok {
		t.Fatal("첫 요청 거절")
	}
	if ok, _ := l.Allow(k.IPKey(b), t0); ok {
		t.Fatal("같은 /64 의 다른 주소로 한도를 피함")
	}
	if ok, _ := l.Allow(k.IPKey(c), t0); !ok {
		t.Fatal("다른 /64 가 막힘")
	}
	// 열쇠는 IP 그대로가 아니다(HMAC).
	if bytes.Contains([]byte(k.IPKey(v4)), []byte{192, 0, 2, 1}) || len(k.IPKey(v4)) != 32 {
		t.Error("열쇠에 IP 가 그대로 보임")
	}
}

func TestCFHeaderTrustedOnlyWhenEnabled(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.RemoteAddr = "127.0.0.1:5555"
	r.Header.Set("CF-Connecting-IP", "203.0.113.9")
	if got := ClientIP(r, false); got != netip.MustParseAddr("127.0.0.1") {
		t.Errorf("꺼졌을 때 = %v", got)
	}
	if got := ClientIP(r, true); got != netip.MustParseAddr("203.0.113.9") {
		t.Errorf("켜졌을 때 = %v", got)
	}
	// 켜졌는데 헤더가 없거나 잘못됐으면 TCP 주소.
	for _, v := range []string{"", "not-an-ip", "203.0.113.9, 198.51.100.1", "fe80::1%eth0", " 203.0.113.9"} {
		r.Header.Set("CF-Connecting-IP", v)
		if got := ClientIP(r, true); got != netip.MustParseAddr("127.0.0.1") {
			t.Errorf("헤더 %q → %v, want TCP 주소", v, got)
		}
	}
	r.Header.Del("CF-Connecting-IP")
	if got := ClientIP(r, true); got != netip.MustParseAddr("127.0.0.1") {
		t.Errorf("헤더 없음 → %v", got)
	}
	// 헤더가 두 개면 믿지 않는다.
	r.Header.Add("CF-Connecting-IP", "203.0.113.9")
	r.Header.Add("CF-Connecting-IP", "203.0.113.10")
	if got := ClientIP(r, true); got != netip.MustParseAddr("127.0.0.1") {
		t.Errorf("헤더 두 개 → %v", got)
	}
	// IPv6 TCP 주소
	r.Header.Del("CF-Connecting-IP")
	r.RemoteAddr = "[2001:db8::1]:443"
	if got := ClientIP(r, false); got != netip.MustParseAddr("2001:db8::1") {
		t.Errorf("IPv6 = %v", got)
	}
}

func TestRetryAfter(t *testing.T) {
	l := NewLimiter(Rule{Count: 120, Window: time.Minute}, 0) // 0.5초에 하나
	for i := 0; i < 120; i++ {
		if ok, _ := l.Allow("k", t0); !ok {
			t.Fatalf("%d번째 거절", i)
		}
	}
	ok, ra := l.Allow("k", t0)
	if ok || ra != 1 {
		t.Fatalf("121번째 = %v, Retry-After %d (1 이상, 올림)", ok, ra)
	}
	// 0.5초 뒤 하나 생김
	if ok, _ := l.Allow("k", t0.Add(500*time.Millisecond)); !ok {
		t.Fatal("채워지지 않음")
	}
	l2 := NewLimiter(Rule{Count: 10, Window: time.Hour}, 0) // 6분에 하나
	for i := 0; i < 10; i++ {
		l2.Allow("k", t0)
	}
	if ok, ra := l2.Allow("k", t0); ok || ra != 360 {
		t.Fatalf("10회/시간 Retry-After = %d, want 360", ra)
	}
	if ok, ra := l2.Allow("k", t0.Add(359*time.Second+500*time.Millisecond)); ok || ra != 1 {
		t.Fatalf("거의 다 찼을 때 Retry-After = %d, want 1", ra)
	}
}

func TestLimiterTableBounded(t *testing.T) {
	l := NewLimiter(Rule{Count: 2, Window: time.Minute}, 100)
	for i := 0; i < 100; i++ {
		if ok, _ := l.Allow(strconv.Itoa(i), t0); !ok {
			t.Fatal("거절")
		}
	}
	if ok, _ := l.Allow("new", t0); ok {
		t.Fatal("표가 찼는데 새 열쇠를 받음")
	}
	if l.Len() != 100 {
		t.Fatalf("Len = %d", l.Len())
	}
	// 시간이 지나 다 찬 칸은 비워지고 새 열쇠를 받는다.
	if ok, _ := l.Allow("new", t0.Add(time.Minute)); !ok {
		t.Fatal("비운 뒤에도 거절")
	}
	if l.Len() != 1 {
		t.Fatalf("비운 뒤 Len = %d", l.Len())
	}
	// 5분마다 저절로 비운다.
	l.Allow("x", t0.Add(7*time.Minute))
	if l.Len() != 1 {
		t.Fatalf("주기적 비우기 뒤 Len = %d", l.Len())
	}
}

func TestConcurrentCounter(t *testing.T) {
	c := NewConcurrent(20)
	for i := 0; i < 20; i++ {
		if !c.Acquire("ip") {
			t.Fatal("거절")
		}
	}
	if c.Acquire("ip") {
		t.Fatal("21번째 허용")
	}
	if !c.Acquire("other") {
		t.Fatal("다른 IP 막힘")
	}
	c.Release("ip")
	if !c.Acquire("ip") {
		t.Fatal("돌려준 뒤 거절")
	}
	var wg sync.WaitGroup
	for i := 0; i < 21; i++ {
		wg.Add(1)
		go func() { defer wg.Done(); c.Release("ip") }()
	}
	c.Release("other")
	wg.Wait()
	if c.Len() != 0 {
		t.Fatalf("다 돌려줬는데 남음: %d", c.Len())
	}
}

func TestPeekCharge(t *testing.T) {
	l := NewLimiter(Rule{Count: 3, Window: time.Minute}, 10)
	now := time.Unix(1_800_000_000, 0)
	if ok, _ := l.Peek("a", now); !ok || l.Len() != 0 {
		t.Fatal("없는 열쇠 Peek 이 거절하거나 칸을 만듦")
	}
	for i := 0; i < 3; i++ {
		l.Charge("a", now)
	}
	ok, ra := l.Peek("a", now)
	if ok || ra < 1 {
		t.Fatalf("다 쓴 뒤 Peek = %v %d", ok, ra)
	}
	l.Charge("a", now) // 0 에서 멈춤(음수로 가지 않음)
	now = now.Add(20 * time.Second)
	if ok, _ := l.Peek("a", now); !ok {
		t.Fatal("20초 뒤 하나가 다시 차지 않음")
	}
}
