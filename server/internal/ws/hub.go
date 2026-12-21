// Package ws 는 실시간 연결(GET /v1/ws, PROTOCOL 3.4)을 관리한다.
//
// 서버 → 앱으로만 짧은 알림을 보낸다: 연결 직후 {"t":"ready","now":ms}, 새 봉투가 오면 {"t":"new"}
// (1초에 최대 한 번으로 묶음). 내용·보낸 사람 정보는 보내지 않는다. 앱이 무엇이든 보내면 닫는다.
// 30초마다 ping 을 보내고 그 ping 에 60초 안에 응답(pong)이 없으면 닫는다(조용한 연결은 최대 90초 뒤 닫힘, 코드 1000). 기기당 연결은 최대 2개
// (새 연결이 오면 가장 오래된 것을 닫음), 서버 전체는 MaxTotal 개.
package ws

import (
	"context"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"github.com/coder/websocket"

	"github.com/mie-geung/contact/server/internal/clock"
)

// Options 는 시간·개수 설정이다. 0 인 값은 기본값.
type Options struct {
	PingEvery    time.Duration // 30초
	PongWait     time.Duration // 60초
	Coalesce     time.Duration // 1초(새 봉투 알림을 묶는 간격)
	WriteTimeout time.Duration // 10초(프레임 하나 쓰기)
	MaxPerDevice int           // 2
	MaxTotal     int           // 2,000
}

// 기본값.
const (
	DefaultPingEvery    = 30 * time.Second
	DefaultPongWait     = 60 * time.Second
	DefaultCoalesce     = time.Second
	DefaultWriteTimeout = 10 * time.Second
	DefaultMaxPerDevice = 2
	DefaultMaxTotal     = 2_000
	// ReadLimit 은 받을 수 있는 프레임 최대 크기다(앱은 아무것도 보내지 않음).
	ReadLimit = 1 << 10
)

func (o *Options) fill() {
	if o.PingEvery <= 0 {
		o.PingEvery = DefaultPingEvery
	}
	if o.PongWait <= 0 {
		o.PongWait = DefaultPongWait
	}
	if o.Coalesce <= 0 {
		o.Coalesce = DefaultCoalesce
	}
	if o.WriteTimeout <= 0 {
		o.WriteTimeout = DefaultWriteTimeout
	}
	if o.MaxPerDevice <= 0 {
		o.MaxPerDevice = DefaultMaxPerDevice
	}
	if o.MaxTotal <= 0 {
		o.MaxTotal = DefaultMaxTotal
	}
}

// closeWait 는 닫는 인사의 응답을 기다리는 최대 시간이다.
const closeWait = 2 * time.Second

// 닫을 때 쓰는 코드.
const (
	closeReplaced = websocket.StatusCode(4000) // 같은 기기의 새 연결 때문에 닫음
	closeDeleted  = websocket.StatusCode(4001) // 기기가 지워짐
)

// Hub 는 열린 실시간 연결 목록이다. 여러 고루틴이 같이 써도 안전하다.
type Hub struct {
	opts Options
	clk  clock.Clock
	log  *slog.Logger

	mu     sync.Mutex
	total  int // 예약 + 열린 연결
	closed bool
	byDev  map[[16]byte][]*conn // 오래된 것이 앞
}

// NewHub 는 빈 Hub 를 만든다.
func NewHub(opts Options, clk clock.Clock, log *slog.Logger) *Hub {
	opts.fill()
	if clk == nil {
		clk = clock.Real{}
	}
	if log == nil {
		log = slog.New(slog.DiscardHandler)
	}
	return &Hub{opts: opts, clk: clk, log: log, byDev: map[[16]byte][]*conn{}}
}

// conn 은 열린 연결 하나다.
type conn struct {
	c      *websocket.Conn
	signal chan struct{} // 새 봉투(크기 1: 여러 번 와도 한 번으로 묶임)

	stopOnce sync.Once
	code     websocket.StatusCode
	cancel   context.CancelFunc
}

// stop 은 연결을 code 로 닫으라고 알린다(여러 번 불러도 처음 것만).
func (c *conn) stop(code websocket.StatusCode) {
	c.stopOnce.Do(func() {
		c.code = code
		c.cancel()
	})
}

// Reserve 는 서버 전체 연결 자리를 하나 잡는다. 자리가 없거나 닫는 중이면 false(→ 429).
// 업그레이드 전에 잡아 동시에 많이 와도 MaxTotal 을 넘지 않게 한다. Serve 또는 Unreserve 로 돌려준다.
func (h *Hub) Reserve() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed || h.total >= h.opts.MaxTotal {
		return false
	}
	h.total++
	return true
}

// Unreserve 는 업그레이드에 실패했을 때 자리를 돌려준다.
func (h *Hub) Unreserve() {
	h.mu.Lock()
	h.total--
	h.mu.Unlock()
}

// Count 는 열린 연결과 예약의 합이다(시험용).
func (h *Hub) Count() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.total
}

// DeviceCount 는 기기의 열린 연결 수다(시험용).
func (h *Hub) DeviceCount(dev []byte) int {
	k := key(dev)
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.byDev[k])
}

func key(b []byte) [16]byte {
	var k [16]byte
	copy(k[:], b)
	return k
}

// Serve 는 Reserve 로 자리를 잡고 업그레이드한 연결 c 를 닫힐 때까지 돌본다(막힘).
// 끝나면 자리를 돌려준다.
// stillExists 가 nil 이 아니면 목록에 넣은 직후 한 번 불러, false 면(그 사이 기기가 지워짐) 바로 4001 로 닫는다.
// CloseDevice 가 목록에 넣기 전에 불렸으면 이 연결을 못 찾으므로, 이 확인으로 빈틈을 메운다.
func (h *Hub) Serve(c *websocket.Conn, dev []byte, stillExists func() bool) {
	defer h.Unreserve()
	c.SetReadLimit(ReadLimit)
	ctx, cancel := context.WithCancel(context.Background())
	cn := &conn{c: c, signal: make(chan struct{}, 1), cancel: cancel, code: websocket.StatusNormalClosure}
	k := key(dev)

	h.mu.Lock()
	if h.closed {
		h.mu.Unlock()
		cancel()
		c.Close(websocket.StatusGoingAway, "")
		return
	}
	list := append(h.byDev[k], cn)
	var evict []*conn
	for len(list) > h.opts.MaxPerDevice {
		evict = append(evict, list[0])
		list = list[1:]
	}
	h.byDev[k] = list
	h.mu.Unlock()
	for _, old := range evict {
		old.stop(closeReplaced)
	}
	defer h.remove(k, cn)
	if stillExists != nil && !stillExists() {
		cn.stop(closeDeleted)
	}
	h.run(ctx, cn)
}

// remove 는 목록에서 연결을 뺀다.
func (h *Hub) remove(k [16]byte, cn *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	list := h.byDev[k]
	for i, x := range list {
		if x == cn {
			list = append(list[:i:i], list[i+1:]...)
			break
		}
	}
	if len(list) == 0 {
		delete(h.byDev, k)
	} else {
		h.byDev[k] = list
	}
}

// 서버 → 앱 메시지.
type readyMsg struct {
	T   string `json:"t"`
	Now int64  `json:"now"`
}

var newMsg = []byte(`{"t":"new"}`)

// run 은 연결 하나의 일이다: ready 보내기 → (새 봉투 알림 | ping) 반복 → 닫기.
func (h *Hub) run(ctx context.Context, cn *conn) {
	c := cn.c
	// 읽기 고루틴: 앱은 아무것도 보내지 않는다. 데이터 프레임이 오면 닫는다(policy violation).
	// ping 응답(pong)·닫기 프레임을 처리하려면 누군가 늘 읽고 있어야 한다. 1KiB 넘는 프레임은 라이브러리가 닫는다.
	// 읽기 맥락은 ctx(닫으라는 알림)와 따로 둔다: 묶으면 ctx 가 끝나자마자 닫는 인사 없이 끊긴다.
	// (라이브러리의 CloseRead 는 데이터 프레임을 받으면 자기 고루틴을 기다리다 15초 멈춰서 쓰지 않는다.)
	readCtx, readCancel := context.WithCancel(context.Background())
	readDone := make(chan struct{})
	go func() {
		defer close(readDone)
		if _, _, err := c.Read(readCtx); err == nil {
			cn.stop(websocket.StatusPolicyViolation)
		}
	}()
	defer func() {
		// 다른 이유(기기 삭제·종료·앱이 보낸 데이터)로 이미 stop 됐으면 그 코드를, 아니면 정상 닫힘을 쓴다.
		// (sync.Once 를 지나야 code 를 안전하게 읽는다.)
		cn.stop(websocket.StatusNormalClosure)
		// 닫는 인사를 보내고 응답을 기다린다. 앱이 답하지 않으면 closeWait 뒤 읽기를 끊어 연결을 닫는다
		// (라이브러리는 5초까지 기다리는데, 서버 종료가 그만큼 늦어지지 않게).
		t := time.AfterFunc(closeWait, readCancel)
		c.Close(cn.code, "")
		t.Stop()
		readCancel()
		c.CloseNow()
		<-readDone
	}()

	// 이미 닫으라는 알림을 받았으면(예: 등록 직후 기기 삭제 확인) ready 없이 닫는다.
	if ctx.Err() != nil {
		return
	}
	ready, _ := json.Marshal(readyMsg{T: "ready", Now: h.clk.Now().UnixMilli()})
	if !h.write(ctx, c, ready) {
		return
	}

	ping := time.NewTicker(h.opts.PingEvery)
	defer ping.Stop()
	pingDone := make(chan error, 1)
	pinging := false
	var coalesce <-chan time.Time
	pending := false
	for {
		select {
		case <-ctx.Done():
			return
		case <-readDone:
			return
		case <-ping.C:
			if pinging {
				continue // 앞 ping 이 아직 응답을 기다리는 중
			}
			pinging = true
			go func() {
				// ctx 와 묶지 않는다: 쓰는 도중 맥락이 끝나면 라이브러리가 닫는 인사 없이 끊는다.
				// 연결이 닫히면 Ping 도 바로 돌아온다.
				pctx, cancel := context.WithTimeout(context.Background(), h.opts.PongWait)
				defer cancel()
				pingDone <- c.Ping(pctx)
			}()
		case err := <-pingDone:
			pinging = false
			if err != nil {
				return // 60초 안에 응답 없음(또는 끊김)
			}
		case <-cn.signal:
			if coalesce != nil {
				pending = true // 1초 안에 또 왔다: 묶어서 나중에 한 번
				continue
			}
			if !h.write(ctx, c, newMsg) {
				return
			}
			coalesce = time.After(h.opts.Coalesce)
		case <-coalesce:
			coalesce = nil
			if pending {
				pending = false
				if !h.write(ctx, c, newMsg) {
					return
				}
				coalesce = time.After(h.opts.Coalesce)
			}
		}
	}
}

// write 는 텍스트 프레임 하나를 WriteTimeout 안에 쓴다. 실패하면 false.
// 맥락은 연결의 ctx 와 묶지 않는다: 쓰는 도중 끝나면 라이브러리가 연결을 바로 끊어 닫는 인사를 못 보낸다.
func (h *Hub) write(_ context.Context, c *websocket.Conn, msg []byte) bool {
	wctx, cancel := context.WithTimeout(context.Background(), h.opts.WriteTimeout)
	defer cancel()
	return c.Write(wctx, websocket.MessageText, msg) == nil
}

// Notify 는 기기의 열린 연결마다 "새 봉투" 신호를 넣는다. 연결이 하나라도 있으면 true.
func (h *Hub) Notify(dev []byte) bool {
	k := key(dev)
	h.mu.Lock()
	defer h.mu.Unlock()
	list := h.byDev[k]
	for _, cn := range list {
		select {
		case cn.signal <- struct{}{}:
		default: // 이미 신호가 있음(묶임)
		}
	}
	return len(list) > 0
}

// CloseDevice 는 기기의 모든 연결을 닫는다(기기 삭제).
func (h *Hub) CloseDevice(dev []byte) {
	k := key(dev)
	h.mu.Lock()
	list := h.byDev[k]
	delete(h.byDev, k)
	h.mu.Unlock()
	for _, cn := range list {
		cn.stop(closeDeleted)
	}
}

// CloseAll 은 새 연결을 받지 않게 하고 모든 연결을 닫는다(서버 종료 — http.Server.RegisterOnShutdown).
// 가로챈(hijack) 연결은 http.Server.Shutdown 이 기다리지도 닫지도 않으므로 꼭 이것을 불러야 한다.
func (h *Hub) CloseAll() {
	h.mu.Lock()
	h.closed = true
	var all []*conn
	for _, list := range h.byDev {
		all = append(all, list...)
	}
	h.mu.Unlock()
	for _, cn := range all {
		cn.stop(websocket.StatusGoingAway)
	}
}
