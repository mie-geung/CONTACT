// Package push 는 알림(APNs/FCM) 보내기다(PROTOCOL 3.5, S10a).
//
// 서버는 받는 기기에 실시간 연결이 없을 때만 Notify 를 부른다(ws.Dispatcher). 알림에는 내용·보낸 사람·ID 가
// 없다: iPhone 에는 고정 문구 키 "NEW_MESSAGE", Android 에는 데이터 {"k":"n"} 만 간다.
//
// 설정에 APNs·FCM 값이 하나도 없으면 New 가 nil 을 돌려주고 서버는 NoopNotifier 를 쓴다(알림 꺼짐).
// 켜져 있으면 Service 가 자기 대기열과 일꾼 4개로 보낸다: Notify 는 넣기만 하고 바로 돌아온다
// (Notify 가 Apple·Google 응답을 기다리면 다른 기기의 실시간 "new" 신호까지 늦어지므로).
package push

import (
	"container/list"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// Notifier 는 "새 봉투가 왔다"는 알림을 기기에 보낸다.
// deviceID 는 받는 기기(16바이트), expiresAt 은 그 봉투의 만료 시각(ms, 알림 만료에 씀).
// 오류는 종류만 로그에 남는다(ID·토큰은 남기지 않음).
type Notifier interface {
	Notify(ctx context.Context, deviceID []byte, expiresAt int64) error
}

// NoopNotifier 는 아무것도 보내지 않는다(알림 설정이 없을 때).
type NoopNotifier struct{}

// Notify 는 아무것도 하지 않고 nil 을 돌려준다.
func (NoopNotifier) Notify(context.Context, []byte, int64) error { return nil }

// ErrConfig 는 알림 설정(비밀 파일 권한·형식 등)이 잘못돼 시작할 수 없다는 뜻이다.
var ErrConfig = errors.New("알림 설정 오류")

// 기본값.
const (
	DefaultQueue   = 1_024            // 대기열 크기
	DefaultWorkers = 4                // 일꾼 고루틴 수
	CoalesceWindow = 30 * time.Second // 기기당 이 시간 안의 알림은 하나만
	RequestTimeout = 10 * time.Second // 요청 하나(다시 보내기 포함 아님)
	// maxCoalescePrune 은 Notify 한 번에 지우는 묶기 지도의 오래된 항목 최대 수다(한 번에 오래 잡지 않게).
	maxCoalescePrune = 64
	// logEvery 는 같은 종류의 오류 로그를 다시 찍기까지의 최소 간격이다.
	logEvery = time.Minute
)

// Store 는 알림이 쓰는 DB 기능이다(store.Store 가 채움).
type Store interface {
	// Push 는 기기의 알림 토큰을 읽는다. 없으면 빈 문자열.
	Push(ctx context.Context, id []byte) (kind, token string, err error)
	// ClearPushIf 는 토큰이 지금도 (kind, token) 일 때만 지운다.
	ClearPushIf(ctx context.Context, id []byte, kind, token string) (bool, error)
}

// Settings 는 설정 파일의 알림 값이다(config 의 같은 이름 필드. 경로는 ${CREDENTIALS_DIRECTORY} 를 바꾼 뒤).
type Settings struct {
	APNSKeyPath        string
	APNSKeyID          string
	APNSTeamID         string
	APNSTopic          string
	FCMProjectID       string
	FCMCredentialsPath string
}

// Options 는 Service 를 만드는 데 필요한 것이다.
type Options struct {
	Settings Settings
	Store    Store
	Clock    clock.Clock  // 비면 실제 시계
	Log      *slog.Logger // 비면 버림
	// MaxDevices 는 30초 묶기 지도의 최대 크기다(설정 max_devices). 0 이하면 100,000.
	MaxDevices int
	QueueSize  int // 0 이하면 DefaultQueue
	Workers    int // 0 이하면 DefaultWorkers
}

// RecommendedTopic 은 이 앱의 iOS 번들 ID 다. apns_topic 이 다르면 경고만 한다.
const RecommendedTopic = "app.mie.connect"

// Service 는 APNs·FCM 으로 알림을 보내는 Notifier 다. Stop 으로 멈춘다.
type Service struct {
	st   Store
	clk  clock.Clock
	log  *slog.Logger
	apns *apnsClient // nil 이면 APNs 꺼짐
	fcm  *fcmClient  // nil 이면 FCM 꺼짐
	hc   *httpClient

	jobs    chan job
	dropped atomic.Int64 // 버린 수(대기열이 꽉 참 + 멈춘 뒤)
	full    atomic.Int64 // 그중 대기열이 꽉 차 버린 수(종료 로그용)
	queued  atomic.Int64 // 대기열에 넣은 수(시험용)
	handled atomic.Int64 // 일꾼이 끝낸 일 수(시험용)

	// 30초 묶기: 기기 ID → 마지막으로 넣은 시각. order 는 넣은 순서(오래된 것이 앞).
	mu         sync.Mutex
	recent     map[string]*list.Element
	order      *list.List
	maxRecent  int
	stopped    bool
	logMu      sync.Mutex
	lastLogged map[string]time.Time

	ctx      context.Context
	cancel   context.CancelFunc
	wg       sync.WaitGroup
	stopOnce sync.Once
}

// recentEntry 는 묶기 지도의 항목이다.
type recentEntry struct {
	key string
	at  time.Time
}

// job 은 대기열의 일 하나다.
type job struct {
	id        []byte
	expiresAt int64
}

// New 는 설정에 알림 값이 있으면 비밀 파일을 읽어 Service 를 만들고 일꾼을 시작한다.
// APNs·FCM 둘 다 꺼져 있으면 (nil, nil) — 부르는 쪽은 NoopNotifier 를 쓴다.
// 비밀 파일이 없거나 권한·형식이 틀리면 ErrConfig 로 감싼 오류(필드 이름만, 경로·내용 없음).
func New(o Options) (*Service, error) {
	return newService(o, defaultEndpoints)
}

func newService(o Options, ep endpoints) (*Service, error) {
	s := o.Settings
	if s.APNSKeyPath == "" && s.FCMCredentialsPath == "" {
		return nil, nil
	}
	if o.Store == nil {
		return nil, fmt.Errorf("%w: Store 가 없습니다", ErrConfig)
	}
	clk := o.Clock
	if clk == nil {
		clk = clock.Real{}
	}
	log := o.Log
	if log == nil {
		log = slog.New(slog.DiscardHandler)
	}
	warn := func(msg string) { log.Warn(msg) }
	hc := newHTTPClient(ep)
	svc := &Service{
		st: o.Store, clk: clk, log: log, hc: hc,
		recent: map[string]*list.Element{}, order: list.New(), maxRecent: o.MaxDevices,
		lastLogged: map[string]time.Time{},
	}
	if svc.maxRecent <= 0 {
		svc.maxRecent = 100_000
	}
	if s.APNSKeyPath != "" {
		raw, err := readSecretFile(s.APNSKeyPath, "apns_key_path", warn)
		if err != nil {
			return nil, err
		}
		key, err := parseAPNsKey(raw)
		if err != nil {
			return nil, err
		}
		if s.APNSTopic != RecommendedTopic {
			// 값은 찍지 않는다.
			log.Warn("경고: apns_topic 이 이 앱의 번들 ID(app.mie.connect)와 다릅니다. 알림이 가지 않을 수 있습니다")
		}
		svc.apns = &apnsClient{
			key: key, keyID: s.APNSKeyID, teamID: s.APNSTeamID, topic: s.APNSTopic,
			clk: clk, hc: hc, prodURL: ep.apnsProd, sandboxURL: ep.apnsSandbox,
		}
	}
	if s.FCMCredentialsPath != "" {
		raw, err := readSecretFile(s.FCMCredentialsPath, "fcm_credentials_path", warn)
		if err != nil {
			return nil, err
		}
		sa, err := parseServiceAccount(raw)
		if err != nil {
			return nil, err
		}
		project := sa.projectID
		if s.FCMProjectID != "" && s.FCMProjectID != project {
			return nil, fmt.Errorf("%w: fcm_project_id 가 서비스 계정 JSON 의 project_id 와 다릅니다", ErrConfig)
		}
		svc.fcm = &fcmClient{
			email: sa.clientEmail, key: sa.key, project: project,
			clk: clk, hc: hc, oauthURL: ep.oauth,
			sendURL: ep.fcmSend + "/v1/projects/" + project + "/messages:send",
			sem:     make(chan struct{}, 1),
		}
	}

	size := o.QueueSize
	if size <= 0 {
		size = DefaultQueue
	}
	workers := o.Workers
	if workers <= 0 {
		workers = DefaultWorkers
	}
	svc.jobs = make(chan job, size)
	svc.ctx, svc.cancel = context.WithCancel(context.Background())
	for range workers {
		svc.wg.Add(1)
		go svc.work()
	}
	return svc, nil
}

// APNsEnabled·FCMEnabled 는 켜졌는지 알려 준다(시작 로그·시험용).
func (s *Service) APNsEnabled() bool { return s != nil && s.apns != nil }

// FCMEnabled 는 FCM 이 켜졌는지다.
func (s *Service) FCMEnabled() bool { return s != nil && s.fcm != nil }

// Dropped 는 대기열이 꽉 차서(또는 멈춘 뒤) 버린 알림 수다.
func (s *Service) Dropped() int64 { return s.dropped.Load() }

// Notify 는 알림 하나를 대기열에 넣는다. 막히지 않는다.
// 같은 기기에 30초 안에 넣은 것이 있으면 버린다(앞쪽 하나만 보냄 — 알림은 collapse 로 하나라 늦춰 보낼 필요 없음).
// 봉투가 이미 만료됐으면 넣지 않는다. 꽉 찼거나 멈췄으면 버리고 센다. 늘 nil.
func (s *Service) Notify(_ context.Context, deviceID []byte, expiresAt int64) error {
	now := s.clk.Now()
	if expiresAt <= now.UnixMilli() {
		return nil
	}
	k := string(deviceID)
	s.mu.Lock()
	if s.stopped {
		s.mu.Unlock()
		s.dropped.Add(1)
		return nil
	}
	s.pruneLocked(now)
	if el, ok := s.recent[k]; ok {
		e := el.Value.(*recentEntry)
		if d := now.Sub(e.at); d >= 0 && d < CoalesceWindow {
			s.mu.Unlock()
			return nil
		}
	}
	select {
	case s.jobs <- job{id: append([]byte(nil), deviceID...), expiresAt: expiresAt}:
		s.queued.Add(1)
	default:
		s.mu.Unlock()
		s.dropped.Add(1)
		s.full.Add(1)
		// 돌아가는 동안에도 운영자가 알 수 있게(같은 종류 1분에 한 번, 잠금 밖·짧음).
		s.logFailure(result{kind: "queue_full"})
		return nil
	}
	if el, ok := s.recent[k]; ok {
		el.Value.(*recentEntry).at = now
		s.order.MoveToBack(el)
	} else {
		s.recent[k] = s.order.PushBack(&recentEntry{key: k, at: now})
	}
	for s.order.Len() > s.maxRecent {
		s.removeLocked(s.order.Front())
	}
	s.mu.Unlock()
	return nil
}

// pruneLocked 는 묶기 지도의 앞(오래된 쪽)에서 30초 지난 항목을 조금씩 지운다.
// 시각이 지금보다 미래인 항목(벽시계가 뒤로 감 — 라즈베리파이는 RTC 가 없어 NTP 가 시각을 밀 수 있음)도
// 지난 것으로 보고 지운다. 그러지 않으면 그 시각까지 정리가 멈춰 지도가 한도까지 자란다.
func (s *Service) pruneLocked(now time.Time) {
	for i := 0; i < maxCoalescePrune; i++ {
		front := s.order.Front()
		if front == nil {
			return
		}
		at := front.Value.(*recentEntry).at
		if !now.Before(at) && now.Sub(at) < CoalesceWindow {
			return
		}
		s.removeLocked(front)
	}
}

func (s *Service) removeLocked(el *list.Element) {
	delete(s.recent, el.Value.(*recentEntry).key)
	s.order.Remove(el)
}

// coalesceLen 은 묶기 지도 크기다(시험용).
func (s *Service) coalesceLen() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.recent)
}

// Stop 은 새 알림을 받지 않고, 일꾼을 멈추고(보내는 중인 요청도 취소) 끝날 때까지 기다린다.
// 서버 종료 순서: 배달 고루틴 Stop → 이것 → 청소 → DB 닫기. 여러 번 불러도 된다.
func (s *Service) Stop() {
	if s == nil {
		return
	}
	s.stopOnce.Do(func() {
		s.mu.Lock()
		s.stopped = true
		s.mu.Unlock()
		s.cancel()
		s.wg.Wait()
		s.hc.closeIdle()
		if n := s.full.Load(); n > 0 {
			s.log.Warn("알림 대기열이 꽉 차 버린 알림", "개수", n)
		}
	})
}

// work 는 일꾼 고루틴 하나다.
func (s *Service) work() {
	defer s.wg.Done()
	for {
		select {
		case <-s.ctx.Done():
			return
		case j := <-s.jobs:
			s.handle(j)
			s.handled.Add(1)
		}
	}
}

// handle 은 알림 하나를 보낸다. 다시 보내기는 하지 않는다(앱은 열 때 가져오므로 잃는 것은 알림 하나).
func (s *Service) handle(j job) {
	if s.ctx.Err() != nil {
		return
	}
	ctx, cancel := context.WithTimeout(s.ctx, RequestTimeout)
	defer cancel()
	now := s.clk.Now()
	left := j.expiresAt - now.UnixMilli()
	if left <= 0 {
		return
	}
	kind, token, err := s.st.Push(ctx, j.id)
	if err != nil {
		if s.ctx.Err() == nil {
			s.logFailure(result{kind: "db_error"})
		}
		return
	}
	if token == "" {
		return
	}
	var r result
	switch kind {
	case "apns", "apns_sandbox":
		if s.apns == nil {
			s.logFailure(result{kind: "apns_off"})
			return
		}
		if !validAPNsToken(token) {
			// 16진이 아닌 토큰은 Apple 에 보내지 않고 지운다.
			r = result{kind: "apns_bad_token", clear: true}
		} else {
			r = s.apns.send(ctx, kind == "apns_sandbox", token, j.expiresAt)
		}
	case "fcm":
		if s.fcm == nil {
			s.logFailure(result{kind: "fcm_off"})
			return
		}
		r = s.fcm.send(ctx, token, left)
	default:
		return
	}
	if r.clear {
		cctx, ccancel := context.WithTimeout(s.ctx, 5*time.Second)
		_, err := s.st.ClearPushIf(cctx, j.id, kind, token)
		ccancel()
		if err != nil && s.ctx.Err() == nil {
			s.logFailure(result{kind: "db_error"})
		}
	}
	if r.kind != "" && s.ctx.Err() == nil {
		s.logFailure(r)
	}
}

// logFailure 는 오류 종류·상태 코드·이유 낱말만 찍는다(토큰·ID·본문·JWT 없음). 같은 종류는 1분에 한 번.
func (s *Service) logFailure(r result) {
	now := s.clk.Now()
	s.logMu.Lock()
	last, ok := s.lastLogged[r.kind]
	if ok && now.Sub(last) >= 0 && now.Sub(last) < logEvery {
		s.logMu.Unlock()
		return
	}
	s.lastLogged[r.kind] = now
	s.logMu.Unlock()
	attrs := []any{"종류", r.kind}
	if r.status != 0 {
		attrs = append(attrs, "상태", r.status)
	}
	if r.reason != "" {
		attrs = append(attrs, "이유", r.reason)
	}
	s.log.Warn("알림 보내기 실패", attrs...)
}

// validAPNsToken 은 APNs 기기 토큰이 16진 문자열(짝수 길이, 최대 400자)인지 본다.
func validAPNsToken(t string) bool {
	if len(t) == 0 || len(t)%2 != 0 || len(t) > 400 {
		return false
	}
	return strings.Trim(t, "0123456789abcdefABCDEF") == ""
}
