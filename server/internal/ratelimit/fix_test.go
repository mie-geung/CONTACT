package ratelimit

import (
	"net/netip"
	"testing"
	"time"
)

var tNow = t0

func mustAddr(s string) netip.Addr { return netip.MustParseAddr(s) }

// S1a 넓은 검정 2번: 바이트 버킷(AllowN).
func TestAllowNBytes(t *testing.T) {
	l := NewLimiter(Rule{Count: 1000, Window: time.Hour}, 0)
	if ok, _ := l.AllowN("a", 600, tNow); !ok {
		t.Fatal("600 거절")
	}
	if ok, _ := l.AllowN("a", 400, tNow); !ok {
		t.Fatal("400 거절(합계 1000)")
	}
	ok, ra := l.AllowN("a", 100, tNow)
	if ok {
		t.Fatal("한도 넘음 허용")
	}
	// 100 토큰이 차는 데 3600×100/1000 = 360초.
	if ra != 360 {
		t.Fatalf("Retry-After = %d, want 360", ra)
	}
	if ok, _ := l.AllowN("a", 100, tNow.Add(360*time.Second)); !ok {
		t.Fatal("360초 뒤 거절")
	}
	// 한도보다 큰 요청은 가득 찬 버킷이면 한 번은 통과(영영 못 보내는 일 없게).
	if ok, _ := l.AllowN("b", 5000, tNow); !ok {
		t.Fatal("가득 찬 버킷에서 큰 요청 거절")
	}
	if ok, _ := l.AllowN("b", 1, tNow); ok {
		t.Fatal("큰 요청 뒤 버킷이 비지 않음")
	}
	// Allow 는 AllowN(1).
	l2 := NewLimiter(Rule{Count: 2, Window: time.Minute}, 0)
	l2.Allow("x", tNow)
	l2.Allow("x", tNow)
	if ok, _ := l2.Allow("x", tNow); ok {
		t.Fatal("Allow 가 한도를 넘음")
	}
}

// S1a 넓은 검정 2·3번: IPv6 /48 묶음 열쇠.
func TestIPKey48(t *testing.T) {
	k := NewKeyer()
	a, okA := k.IPKey48(mustAddr("2001:db8:1:1::1"))
	b, okB := k.IPKey48(mustAddr("2001:db8:1:ffff:aaaa::9"))
	c, okC := k.IPKey48(mustAddr("2001:db8:2:1::1"))
	if !okA || !okB || !okC {
		t.Fatal("IPv6 인데 ok=false")
	}
	if a != b {
		t.Error("같은 /48 이 다른 열쇠")
	}
	if a == c {
		t.Error("다른 /48 이 같은 열쇠")
	}
	// /64 열쇠와도 다르다(종류 바이트가 다름).
	if a == k.IPKey(mustAddr("2001:db8:1:1::1")) {
		t.Error("/48 열쇠가 /64 열쇠와 같음")
	}
	for _, v4 := range []string{"192.0.2.1", "::ffff:192.0.2.1"} {
		if _, ok := k.IPKey48(mustAddr(v4)); ok {
			t.Errorf("%s 에 /48 열쇠가 생김", v4)
		}
	}
}

func TestRefund(t *testing.T) {
	l := NewLimiter(Rule{Count: 3, Window: time.Hour}, 0)
	for i := 0; i < 3; i++ {
		l.Allow("a", tNow)
	}
	if ok, _ := l.Allow("a", tNow); ok {
		t.Fatal("한도 넘음")
	}
	l.Refund("a", 1)
	if ok, _ := l.Allow("a", tNow); !ok {
		t.Fatal("돌려받은 뒤 거절")
	}
	// 한도보다 많이 돌려받지 않는다.
	l.Refund("a", 100)
	for i := 0; i < 3; i++ {
		if ok, _ := l.Allow("a", tNow); !ok {
			t.Fatalf("%d 거절", i)
		}
	}
	if ok, _ := l.Allow("a", tNow); ok {
		t.Fatal("돌려받기가 한도를 넘김")
	}
	// 없는 열쇠는 아무것도 하지 않는다(표가 자라지 않음).
	l.Refund("없음", 1)
	if l.Len() != 1 {
		t.Fatalf("표 크기 = %d", l.Len())
	}
}
