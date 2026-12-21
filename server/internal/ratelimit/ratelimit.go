// Package ratelimit 는 요청 제한(PROTOCOL 3.6)을 메모리에서만 센다.
//
// IP 는 그대로 저장하지 않는다: 프로세스를 켤 때 만든 무작위 비밀로 HMAC 을 씌운 값만 열쇠로 쓴다.
// 껐다 켜면 비밀이 바뀌어 예전 값과 이어지지 않는다.
package ratelimit

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"math"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"time"
)

// Rule 은 "Window 동안 Count 번"이다(예: 120회/분).
type Rule struct {
	Count  int
	Window time.Duration
}

// DefaultMaxKeys 는 제한 표 하나가 기억하는 열쇠의 최대 개수다.
const DefaultMaxKeys = 100_000

// SweepEvery 는 다 찬(=쓴 적 없는 것과 같은) 칸을 비우는 주기다.
const SweepEvery = 5 * time.Minute

// ---------------------------------------------------------------------------
// 열쇠 만들기

// Keyer 는 IP·기기 ID 를 HMAC 으로 감싼 열쇠로 바꾼다.
type Keyer struct {
	secret []byte
}

// NewKeyer 는 무작위 32바이트 비밀로 Keyer 를 만든다.
func NewKeyer() *Keyer {
	s := make([]byte, 32)
	if _, err := rand.Read(s); err != nil {
		panic("ratelimit: 난수를 만들 수 없음")
	}
	return &Keyer{secret: s}
}

// Key 는 HMAC-SHA256(비밀, 종류 || 값) 을 열쇠로 쓴다.
func (k *Keyer) Key(kind byte, value []byte) string {
	m := hmac.New(sha256.New, k.secret)
	m.Write([]byte{kind})
	m.Write(value)
	return string(m.Sum(nil))
}

// 열쇠 종류.
const (
	KindIP     byte = 'i'
	KindDevice byte = 'd'
	KindTo     byte = 't'
	KindIP48   byte = 'w' // IPv6 /48 묶음
	KindInvite byte = 'v' // 초대 만들기(기기당)
)

// GlobalKey 는 서버 전체를 한 열쇠로 셀 때 쓰는 열쇠다.
const GlobalKey = "*"

// IPKey 는 IP 를 HMAC 열쇠로 바꾼다.
func (k *Keyer) IPKey(ip netip.Addr) string { return k.Key(KindIP, IPGroup(ip)) }

// IPKey48 은 IPv6 의 앞 48비트(/48) 묶음 열쇠다. 한 사람(한 회선)이 /48 을 통째로 받는 일이 흔해서
// /64 를 바꿔 가며 한도를 피하지 못하게 두 번째 한도에 쓴다(S1a 넓은 검정 2·3번).
// IPv4(와 IPv4-mapped)는 /48 묶음이 없으므로 ok=false.
func (k *Keyer) IPKey48(ip netip.Addr) (key string, ok bool) {
	ip = ip.Unmap().WithZone("")
	if !ip.Is6() {
		return "", false
	}
	b := ip.As16()
	return k.Key(KindIP48, append([]byte{6}, b[:6]...)), true
}

// IPGroup 은 한 사람으로 셀 IP 묶음이다: IPv4 는 4바이트 그대로, IPv6 는 앞 64비트(/64).
// IPv4-mapped IPv6(::ffff:1.2.3.4)는 IPv4 로 본다.
func IPGroup(ip netip.Addr) []byte {
	ip = ip.Unmap().WithZone("")
	if ip.Is4() {
		b := ip.As4()
		return b[:]
	}
	if ip.Is6() {
		b := ip.As16()
		return append([]byte{6}, b[:8]...)
	}
	return []byte{0}
}

// ClientIP 는 요청한 쪽의 IP 를 고른다.
// trustCF 가 켜져 있고 CF-Connecting-IP 가 정확히 하나의 올바른 IP 면 그것을, 아니면 TCP 주소를 쓴다.
func ClientIP(r *http.Request, trustCF bool) netip.Addr {
	if trustCF {
		if v := r.Header.Values("CF-Connecting-IP"); len(v) == 1 {
			if ip, err := netip.ParseAddr(v[0]); err == nil && ip.Zone() == "" {
				return ip.Unmap()
			}
		}
	}
	if ap, err := netip.ParseAddrPort(r.RemoteAddr); err == nil {
		return ap.Addr().Unmap()
	}
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		if ip, err := netip.ParseAddr(host); err == nil {
			return ip.Unmap()
		}
	}
	return netip.Addr{} // 알 수 없음: 모두 한 묶음으로 센다.
}

// ---------------------------------------------------------------------------
// 토큰 버킷

type bucket struct {
	tokens float64
	last   int64 // 마지막으로 채운 시각(ns)
}

// Limiter 는 열쇠마다 토큰 버킷 하나를 둔다. 여러 고루틴이 같이 써도 안전하다.
type Limiter struct {
	mu        sync.Mutex
	capacity  float64
	perNs     float64 // 1ns 에 채워지는 토큰 수
	maxKeys   int
	buckets   map[string]*bucket
	lastSweep int64
}

// NewLimiter 는 rule 대로 세는 제한 표를 만든다. maxKeys ≤ 0 이면 DefaultMaxKeys.
func NewLimiter(rule Rule, maxKeys int) *Limiter {
	if maxKeys <= 0 {
		maxKeys = DefaultMaxKeys
	}
	count := rule.Count
	if count < 1 {
		count = 1
	}
	w := rule.Window
	if w <= 0 {
		w = time.Second
	}
	return &Limiter{
		capacity: float64(count),
		perNs:    float64(count) / float64(w.Nanoseconds()),
		maxKeys:  maxKeys,
		buckets:  map[string]*bucket{},
	}
}

// Allow 는 열쇠 key 로 한 번 쓸 수 있으면 true. 안 되면 false 와 다시 해 볼 때까지 기다릴 초(1 이상).
func (l *Limiter) Allow(key string, now time.Time) (bool, int) { return l.AllowN(key, 1, now) }

// AllowN 은 토큰 n 개(예: 바이트 수)를 한꺼번에 쓴다. n 이 한도보다 크면 한도만큼으로 본다
// (가득 찬 버킷이면 언제나 한 번은 통과).
func (l *Limiter) AllowN(key string, n int64, now time.Time) (bool, int) {
	need := float64(n)
	if need < 1 {
		need = 1
	}
	ns := now.UnixNano()
	l.mu.Lock()
	defer l.mu.Unlock()
	if ns-l.lastSweep >= SweepEvery.Nanoseconds() || ns < l.lastSweep {
		l.sweep(ns)
	}
	b, ok := l.buckets[key]
	if !ok {
		if len(l.buckets) >= l.maxKeys {
			// 표가 찼다: 다 찬 칸을 먼저 비워 본다(1초에 한 번까지 — 매번 전체를 훑으면 느려짐).
			// 그래도 차 있으면 거절한다(메모리를 지키려고).
			if ns-l.lastSweep >= time.Second.Nanoseconds() || ns < l.lastSweep {
				l.sweep(ns)
			}
			if len(l.buckets) >= l.maxKeys {
				return false, l.retryAfter(0)
			}
		}
		b = &bucket{tokens: l.capacity, last: ns}
		l.buckets[key] = b
	}
	need = math.Min(need, l.capacity)
	l.refill(b, ns)
	if b.tokens >= need {
		b.tokens -= need
		return true, 0
	}
	return false, l.retryAfterN(b.tokens, need)
}

// Peek 은 열쇠 key 에 토큰이 하나라도 남았는지 보기만 한다(쓰지 않고, 표에 새 칸도 만들지 않음).
// 실패할 때만 세는 한도(서명 실패)에서 "다 썼으면 비싼 일을 하기 전에 거절"하는 데 쓴다.
// 남았으면 (true, 0), 다 썼으면 (false, 다시 해 볼 때까지의 초).
func (l *Limiter) Peek(key string, now time.Time) (bool, int) {
	ns := now.UnixNano()
	l.mu.Lock()
	defer l.mu.Unlock()
	b, ok := l.buckets[key]
	if !ok {
		return true, 0
	}
	l.refill(b, ns)
	if b.tokens >= 1 {
		return true, 0
	}
	return false, l.retryAfter(b.tokens)
}

// Charge 는 토큰 하나를 쓴다. 남은 것이 없어도 거절하지 않고 0 에서 멈춘다(이미 일어난 실패를 세기만 함).
// 표가 차서 새 칸을 만들 수 없으면 세지 않는다.
func (l *Limiter) Charge(key string, now time.Time) {
	if ok, _ := l.AllowN(key, 1, now); ok {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if b, ok := l.buckets[key]; ok {
		b.tokens = 0
	}
}

// Refund 는 AllowN 으로 쓴 토큰 n 개를 돌려준다(한도까지만). 여러 단계 한도 중 뒤 단계가 거절했을 때
// 앞 단계에서 쓴 몫을 되돌리는 데 쓴다. 열쇠가 표에 없으면(그 사이 비워짐) 아무것도 하지 않는다.
func (l *Limiter) Refund(key string, n int64) {
	need := math.Min(math.Max(float64(n), 1), l.capacity)
	l.mu.Lock()
	defer l.mu.Unlock()
	if b, ok := l.buckets[key]; ok {
		b.tokens = math.Min(l.capacity, b.tokens+need)
	}
}

// Len 은 지금 기억하는 열쇠 수다(테스트용).
func (l *Limiter) Len() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return len(l.buckets)
}

func (l *Limiter) refill(b *bucket, ns int64) {
	if ns > b.last {
		b.tokens = math.Min(l.capacity, b.tokens+float64(ns-b.last)*l.perNs)
	}
	b.last = ns
}

// sweep 은 다시 가득 찬 칸(쓴 적 없는 것과 같음)을 지운다.
func (l *Limiter) sweep(ns int64) {
	l.lastSweep = ns
	for k, b := range l.buckets {
		l.refill(b, ns)
		if b.tokens >= l.capacity {
			delete(l.buckets, k)
		}
	}
}

// retryAfter 는 토큰 하나가 찰 때까지의 초(올림, 최소 1)다.
func (l *Limiter) retryAfter(tokens float64) int { return l.retryAfterN(tokens, 1) }

// retryAfterN 은 토큰 want 개가 찰 때까지의 초(올림, 최소 1, 최대 하루)다.
func (l *Limiter) retryAfterN(tokens, want float64) int {
	need := want - tokens
	if need < 0 {
		need = 0
	}
	secs := math.Ceil(need / l.perNs / float64(time.Second))
	if secs < 1 || math.IsNaN(secs) {
		return 1
	}
	if secs > 86400 {
		return 86400
	}
	return int(secs)
}

// ---------------------------------------------------------------------------
// 동시 처리 수

// Concurrent 는 열쇠(IP)마다 지금 처리 중인 것의 수를 센다(요청 동시 처리 수, 열린 실시간 연결 수에 따로 씀).
type Concurrent struct {
	mu    sync.Mutex
	max   int
	count map[string]int
}

// NewConcurrent 는 열쇠마다 최대 max 개까지 허용하는 계수기를 만든다.
func NewConcurrent(max int) *Concurrent {
	if max < 1 {
		max = 1
	}
	return &Concurrent{max: max, count: map[string]int{}}
}

// Acquire 는 하나를 차지한다. 이미 max 개면 false.
func (c *Concurrent) Acquire(key string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.count[key] >= c.max {
		return false
	}
	c.count[key]++
	return true
}

// Release 는 Acquire 로 차지한 것을 돌려준다.
func (c *Concurrent) Release(key string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if n := c.count[key]; n <= 1 {
		delete(c.count, key) // 0 이 된 열쇠는 지워 표가 자라지 않게.
	} else {
		c.count[key] = n - 1
	}
}

// Len 은 지금 처리 중인 요청이 있는 열쇠 수다(테스트용).
func (c *Concurrent) Len() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.count)
}
