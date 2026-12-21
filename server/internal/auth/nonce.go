package auth

import (
	"crypto/sha256"
	"sync"
	"time"
)

// NonceTTL 은 (기기, nonce)를 기억하는 시간이다.
// 같은 서명 요청이 시각 검사(±5분)를 통과할 수 있는 기간은 최대 10분(ts−5분 ~ ts+5분)이므로
// 그보다 1분 더 기억한다. 10분 정각이면 경계(정확히 10분 뒤 재전송)에서 nonce 가 막 지워져
// 재전송이 통과했다(S1a 넓은 검정 4번).
const NonceTTL = 2*MaxSkew + time.Minute

// DefaultNonceMax 는 기억하는 nonce 최대 개수다. 넘치면 가장 오래된 것부터 버린다.
const DefaultNonceMax = 1_000_000

// OverflowWarnEvery 는 넘침 경고를 남기는 최소 간격이다(로그가 넘치지 않게).
const OverflowWarnEvery = 10 * time.Minute

// nonceKey 는 SHA-256(device_id || nonce) 앞 16바이트다(메모리를 아끼려고 줄임. 일부러 겹치게 만들려면 2^64 번 계산이 필요).
type nonceKey [16]byte

type nonceEntry struct {
	key nonceKey
	at  int64 // 기록한 시각(ms)
}

// NonceCache 는 최근에 쓴 (기기, nonce)를 메모리에만 기억한다. 여러 고루틴이 같이 써도 안전하다.
type NonceCache struct {
	mu    sync.Mutex
	max   int
	ttlMs int64
	seen  map[nonceKey]int64
	queue []nonceEntry // 기록한 순서(오래된 것이 앞)
	head  int

	// OnOverflow 는 TTL(11분)이 지나기 전에 밀려난 기록이 있을 때 버린 수와 함께 불린다
	// (OverflowWarnEvery 에 한 번까지, 그 사이 버린 수는 모아 다음에 알림). 잠금 밖에서 불린다.
	// 넘침은 받아들인 한계(PROTOCOL 4.2): 운영자가 알 수 있게 개수만 경고한다(ID·nonce 없음).
	OnOverflow    func(dropped int)
	overflowCount int
	lastWarnMs    int64
	warnedOnce    bool
}

// NewNonceCache 는 최대 max 개를 기억하는 캐시를 만든다.
func NewNonceCache(max int) *NonceCache {
	if max <= 0 {
		max = DefaultNonceMax
	}
	return &NonceCache{max: max, ttlMs: NonceTTL.Milliseconds(), seen: map[nonceKey]int64{}}
}

func makeNonceKey(dev [DeviceIDLen]byte, nonce [NonceLen]byte) nonceKey {
	var buf [DeviceIDLen + NonceLen]byte
	copy(buf[:], dev[:])
	copy(buf[DeviceIDLen:], nonce[:])
	sum := sha256.Sum256(buf[:])
	var k nonceKey
	copy(k[:], sum[:16])
	return k
}

// Add 는 (기기, nonce)를 기록한다. 10분 안에 이미 기록된 값이면 false(재전송).
func (c *NonceCache) Add(dev [DeviceIDLen]byte, nonce [NonceLen]byte, now time.Time) bool {
	k := makeNonceKey(dev, nonce)
	ms := now.UnixMilli()
	c.mu.Lock()
	c.expire(ms)
	if at, ok := c.seen[k]; ok && ms-at < c.ttlMs {
		c.mu.Unlock()
		return false
	}
	c.seen[k] = ms
	c.queue = append(c.queue, nonceEntry{k, ms})
	for len(c.seen) > c.max {
		// expire 뒤라 밀려나는 것은 모두 TTL 이 지나지 않은 기록이다(재전송 틈).
		if c.popFront() {
			c.overflowCount++
		}
	}
	warn := 0
	if c.overflowCount > 0 && c.OnOverflow != nil &&
		(!c.warnedOnce || ms-c.lastWarnMs >= OverflowWarnEvery.Milliseconds() || ms < c.lastWarnMs) {
		warn = c.overflowCount
		c.overflowCount = 0
		c.lastWarnMs = ms
		c.warnedOnce = true
	}
	cb := c.OnOverflow
	c.mu.Unlock()
	if warn > 0 {
		cb(warn)
	}
	return true
}

// Seen 은 (기기, nonce)가 이미 기록돼 있는지만 본다(기록하지 않음).
// 기기당 요청 제한보다 먼저 재전송을 거르려고 쓴다(재전송이 남의 한도를 쓰지 못하게).
func (c *NonceCache) Seen(dev [DeviceIDLen]byte, nonce [NonceLen]byte, now time.Time) bool {
	k := makeNonceKey(dev, nonce)
	ms := now.UnixMilli()
	c.mu.Lock()
	defer c.mu.Unlock()
	at, ok := c.seen[k]
	return ok && ms-at < c.ttlMs
}

// Len 은 지금 기억하는 개수다(테스트용).
func (c *NonceCache) Len() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.seen)
}

// expire 는 10분 지난 것을 앞에서부터 지운다.
func (c *NonceCache) expire(ms int64) {
	for c.head < len(c.queue) && ms-c.queue[c.head].at >= c.ttlMs {
		c.popFront()
	}
}

// popFront 는 가장 오래된 기록 하나를 버린다. 지도에서 실제로 지웠으면 true.
func (c *NonceCache) popFront() bool {
	if c.head >= len(c.queue) {
		return false
	}
	e := c.queue[c.head]
	c.queue[c.head] = nonceEntry{}
	c.head++
	// 같은 열쇠가 나중에 다시 기록됐으면(만료 뒤 재기록) 지도에서는 지우지 않는다.
	removed := false
	if at, ok := c.seen[e.key]; ok && at == e.at {
		delete(c.seen, e.key)
		removed = true
	}
	// 앞쪽 빈자리가 절반을 넘으면 당겨서 메모리를 돌려준다.
	if c.head > 1024 && c.head*2 > len(c.queue) {
		n := copy(c.queue, c.queue[c.head:])
		clear(c.queue[n:])
		c.queue = c.queue[:n]
		c.head = 0
	}
	return removed
}
