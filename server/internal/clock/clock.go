// Package clock 는 서버가 쓰는 "지금 시각" 공급자다.
//
// 코드 곳곳에서 time.Now() 를 바로 부르면 테스트에서 시간을 마음대로 움직일 수 없다.
// 그래서 서버 코드는 모두 Clock 을 받아 쓰고, 테스트는 Fake 를 넣는다.
// 예: 모든 응답의 X-Contact-Now 헤더 값은 Clock 에서 읽는다.
package clock

import (
	"sync"
	"time"
)

// Clock 은 지금 시각을 알려 준다.
type Clock interface {
	Now() time.Time
}

// Real 은 컴퓨터의 실제 시계다.
type Real struct{}

// Now 는 지금 시각(UTC)을 돌려준다.
func (Real) Now() time.Time { return time.Now().UTC() }

// Fake 는 테스트용 가짜 시계다. 여러 고루틴에서 동시에 써도 안전하다.
type Fake struct {
	mu  sync.Mutex
	now time.Time
}

// NewFake 는 start 시각에서 멈춰 있는 가짜 시계를 만든다.
func NewFake(start time.Time) *Fake {
	return &Fake{now: start.UTC()}
}

// Now 는 가짜 시계의 현재 시각을 돌려준다.
func (f *Fake) Now() time.Time {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.now
}

// Advance 는 시계를 d 만큼 앞으로 보낸다. 음수면 panic(테스트 실수를 바로 알리려고).
func (f *Fake) Advance(d time.Duration) {
	if d < 0 {
		panic("clock: Fake.Advance 에 음수를 넣을 수 없습니다")
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	f.now = f.now.Add(d)
}

// Set 은 시계를 t 로 맞춘다(되감기 상황을 일부러 만들 때도 쓴다).
func (f *Fake) Set(t time.Time) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.now = t.UTC()
}
