package ws

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"
)

// blockNotifier 는 release 가 닫힐 때까지(또는 ctx 가 끝날 때까지) Notify 에서 멈춘다.
type blockNotifier struct {
	release chan struct{}
	calls   atomic.Int64
	ended   atomic.Bool
}

func (b *blockNotifier) Notify(ctx context.Context, _ []byte, _ int64) error {
	b.calls.Add(1)
	select {
	case <-b.release:
	case <-ctx.Done():
		time.Sleep(50 * time.Millisecond) // 끝내는 데 시간이 조금 걸리는 Notifier
		b.ended.Store(true)
		return ctx.Err()
	}
	return nil
}

func TestOnEnvelopeQueueFullDrops(t *testing.T) {
	n := &blockNotifier{release: make(chan struct{})}
	d := NewDispatcher(NewHub(Options{}, nil, nil), n, 4, nil)
	defer d.Stop()
	start := time.Now()
	for i := 0; i < 100; i++ {
		d.Enqueue([]byte{byte(i)}, 1) // 막히지 않아야 한다
	}
	if time.Since(start) > time.Second {
		t.Fatal("Enqueue 가 막힘")
	}
	// 고루틴이 1개를 꺼내 Notify 에서 멈춤 + 대기열 4개 → 나머지 95개 이상은 버림.
	if d.Dropped() < 95 {
		t.Fatalf("버린 수 = %d", d.Dropped())
	}
	close(n.release)
	deadline := time.Now().Add(5 * time.Second)
	for n.calls.Load() < 100-d.Dropped() && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if got := n.calls.Load(); got != 100-d.Dropped() {
		t.Fatalf("Notify 수 = %d, 버림 %d", got, d.Dropped())
	}
}

func TestDispatcherStopWaitsForNotify(t *testing.T) {
	n := &blockNotifier{release: make(chan struct{})}
	d := NewDispatcher(nil, n, 0, nil)
	d.Enqueue([]byte("a"), 1)
	for n.calls.Load() == 0 {
		time.Sleep(time.Millisecond)
	}
	d.Stop()
	if !n.ended.Load() {
		t.Fatal("Stop 이 Notify 가 끝나기 전에 돌아옴")
	}
	d.Stop() // 두 번 불러도 됨
	d.Enqueue([]byte("b"), 1)
	if d.Dropped() != 1 {
		t.Fatalf("멈춘 뒤 Enqueue 는 버려야 함: %d", d.Dropped())
	}
}

type errNotifier struct{}

func (e *errNotifier) Notify(context.Context, []byte, int64) error { return errors.New("x") }

func TestDispatcherNotifierErrorKeepsGoing(t *testing.T) {
	d := NewDispatcher(nil, &errNotifier{}, 0, nil)
	defer d.Stop()
	for i := 0; i < 3; i++ {
		d.Enqueue([]byte("a"), 1)
	}
}
