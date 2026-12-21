package ws

import (
	"context"
	"log/slog"
	"sync"
	"sync/atomic"

	"github.com/mie-geung/contact/server/internal/push"
)

// DefaultQueue 는 배달 대기열 크기다.
const DefaultQueue = 1_024

// Dispatcher 는 봉투 저장 뒤 알림(OnEnvelope)을 따로 도는 고루틴 하나로 넘긴다.
// 봉투 저장 응답이 알림을 기다리지 않게: Enqueue 는 넣기만 하고, 꽉 차면 버리고 버린 수만 센다
// (앱은 열 때·ready 때 가져오므로 잃는 것은 즉시 알림뿐이다).
// 고루틴은 받는 기기에 실시간 연결이 있으면 "new"(1초 묶음), 없으면 push.Notifier.Notify 를 부른다.
type Dispatcher struct {
	hub      *Hub
	notifier push.Notifier
	log      *slog.Logger

	ch      chan item
	dropped atomic.Int64

	ctx      context.Context
	cancel   context.CancelFunc
	done     chan struct{}
	stopOnce sync.Once
}

type item struct {
	to        []byte
	expiresAt int64
}

// NewDispatcher 는 대기열 size(0 이면 1,024)의 배달 고루틴을 시작한다. 끝낼 때 Stop 을 부른다.
func NewDispatcher(hub *Hub, notifier push.Notifier, size int, log *slog.Logger) *Dispatcher {
	if size <= 0 {
		size = DefaultQueue
	}
	if notifier == nil {
		notifier = push.NoopNotifier{}
	}
	if log == nil {
		log = slog.New(slog.DiscardHandler)
	}
	ctx, cancel := context.WithCancel(context.Background())
	d := &Dispatcher{
		hub: hub, notifier: notifier, log: log,
		ch: make(chan item, size), ctx: ctx, cancel: cancel, done: make(chan struct{}),
	}
	go d.loop()
	return d
}

// Enqueue 는 알림 하나를 대기열에 넣는다. 막히지 않는다(꽉 찼거나 멈췄으면 버림).
func (d *Dispatcher) Enqueue(to []byte, expiresAt int64) {
	if d.ctx.Err() != nil {
		d.dropped.Add(1)
		return
	}
	select {
	case d.ch <- item{append([]byte(nil), to...), expiresAt}:
	default:
		d.dropped.Add(1)
	}
}

// Dropped 는 대기열이 꽉 차서 버린 수다.
func (d *Dispatcher) Dropped() int64 { return d.dropped.Load() }

// Stop 은 배달 고루틴을 멈추고 끝날 때까지 기다린다(지금 보내는 중인 Notify 도 끝날 때까지).
// 서버 종료 때 DB 를 닫기 전에 부른다(Notifier 가 닫힌 DB 를 읽지 않게). 여러 번 불러도 된다.
func (d *Dispatcher) Stop() {
	d.stopOnce.Do(func() {
		d.cancel()
		<-d.done
		if n := d.dropped.Load(); n > 0 {
			d.log.Warn("배달 대기열이 꽉 차 버린 알림", "개수", n)
		}
	})
}

func (d *Dispatcher) loop() {
	defer close(d.done)
	for {
		select {
		case <-d.ctx.Done():
			return
		case it := <-d.ch:
			if d.hub != nil && d.hub.Notify(it.to) {
				continue
			}
			if err := d.notifier.Notify(d.ctx, it.to, it.expiresAt); err != nil && d.ctx.Err() == nil {
				// 오류 종류만(ID·토큰은 남기지 않음).
				d.log.Warn("알림 보내기 오류")
			}
		}
	}
}
