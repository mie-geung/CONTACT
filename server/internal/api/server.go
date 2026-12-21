package api

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/blob"
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/push"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
	"github.com/mie-geung/contact/server/internal/web"
	"github.com/mie-geung/contact/server/internal/ws"
)

// Limits 는 요청 제한 값들이다(PROTOCOL 3.6). 0 인 값은 기본값으로 채운다.
type Limits struct {
	Register          ratelimit.Rule // POST /v1/devices, IP당
	EnvelopeIP        ratelimit.Rule // POST /v1/envelopes, IP당
	EnvelopeRecipient ratelimit.Rule // POST /v1/envelopes, 받는 사람당(토큰이 맞은 요청만)
	Blob              ratelimit.Rule // POST /v1/blobs, IP당 (S1b)
	Invite            ratelimit.Rule // POST /v1/invites, 기기당 (S1b)
	Claim             ratelimit.Rule // POST /v1/invites/claim, IP당 (S1b)
	Signed            ratelimit.Rule // 그 밖의 서명 요청, 기기당
	ConcurrentPerIP   int            // 동시에 처리 중인 요청 수, IP당(열린 실시간 연결은 업그레이드 뒤 빠짐)
	// WSPerIP 는 IP당 열린 실시간 연결 수다(S1b 넓은 검정 1번, 제안). 요청 동시 처리 수와 따로 센다.
	WSPerIP int

	// S1a 넓은 검정 2·3번에서 보탬(제안, PROTOCOL 3.6).
	RegisterIP48      ratelimit.Rule // POST /v1/devices, IPv6 /48 묶음당
	RegisterGlobal    ratelimit.Rule // POST /v1/devices, 서버 전체
	EnvelopeBytesIP   ratelimit.Rule // POST /v1/envelopes body 바이트, IP(IPv6 /64)당
	EnvelopeBytesIP48 ratelimit.Rule // POST /v1/envelopes body 바이트, IPv6 /48 묶음당

	// S1b 계획 확인에서 보탬(제안, PROTOCOL 3.6).
	AuthFailures  ratelimit.Rule // 서명 실패(401 bad_signature·unknown_device·replay), IP(/64)당
	BlobBytesIP   ratelimit.Rule // POST /v1/blobs 바이트(Content-Length), IP(/64)당
	BlobBytesIP48 ratelimit.Rule // POST /v1/blobs 바이트, IPv6 /48 묶음당
}

// DefaultLimits 는 PROTOCOL 3.6 의 기본값이다.
func DefaultLimits() Limits {
	return Limits{
		Register:          ratelimit.Rule{Count: 10, Window: time.Hour},
		EnvelopeIP:        ratelimit.Rule{Count: 120, Window: time.Minute},
		EnvelopeRecipient: ratelimit.Rule{Count: 600, Window: time.Hour},
		Blob:              ratelimit.Rule{Count: 30, Window: 10 * time.Minute},
		Invite:            ratelimit.Rule{Count: 30, Window: 24 * time.Hour},
		Claim:             ratelimit.Rule{Count: 20, Window: time.Hour},
		Signed:            ratelimit.Rule{Count: 300, Window: time.Minute},
		ConcurrentPerIP:   20,
		WSPerIP:           50,
		RegisterIP48:      ratelimit.Rule{Count: 30, Window: time.Hour},
		RegisterGlobal:    ratelimit.Rule{Count: 1_000, Window: time.Hour},
		EnvelopeBytesIP:   ratelimit.Rule{Count: 32 << 20, Window: time.Hour},
		EnvelopeBytesIP48: ratelimit.Rule{Count: 128 << 20, Window: time.Hour},
		AuthFailures:      ratelimit.Rule{Count: 60, Window: time.Minute},
		BlobBytesIP:       ratelimit.Rule{Count: 256 << 20, Window: time.Hour},
		BlobBytesIP48:     ratelimit.Rule{Count: 1 << 30, Window: time.Hour},
	}
}

func fillRule(r *ratelimit.Rule, def ratelimit.Rule) {
	if r.Count <= 0 || r.Window <= 0 {
		*r = def
	}
}

// 크기·개수 한도(PROTOCOL 3.2, 14장).
const (
	MaxEnvelopeBody    = 65_536   // 봉투 body(풀었을 때)
	MaxEnvelopeRequest = 90 << 10 // 봉투 보내기 요청 본문 전체(90KiB)
	MaxPendingDefault  = 2_000    // 받는 사람별 대기 봉투
	MaxPendingBytesDef = 64 << 20 // 받는 사람별 대기 봉투 body 합계(64MiB)
	MaxFetch           = 100      // 가져오기 한 번
	MaxFetchBytes      = 1 << 20  // 가져오기 한 번의 body 합계(1MiB, 첫 봉투 하나는 넘어도 담음)
	MaxFetchInFlight   = 32       // 서버 전체에서 동시에 처리하는 가져오기 수
	FetchWaitDefault   = 5 * time.Second
	MaxAck             = 100   // ack 한 번
	MaxPushToken       = 4_096 // 알림 토큰
	maxRegisterRequest = 1 << 10
	maxPushRequest     = 8 << 10
	maxAckRequest      = 8 << 10
	maxInviteRequest   = 1 << 10
	MaxLiveInvites     = 20             // 기기당 살아 있는 초대
	InviteTTL          = 24 * time.Hour // 초대 유효 시간
	BlobIOTimeoutDef   = 5 * time.Minute
)

// 허용하는 ttl(초).
var allowedTTL = map[int64]bool{3600: true, 86400: true, 604800: true}

// Config 는 서버가 쓰는 것들이다.
type Config struct {
	// Clock 은 모든 시각의 출처. 비어 있으면 실제 시계.
	Clock clock.Clock
	// Store 가 nil 이면 /v1/ API 없이 /healthz 만 단다(S0 시험용).
	Store *store.Store
	// Log 는 시작·종료·오류 종류만 남기는 로거. 비어 있으면 버린다.
	Log *slog.Logger

	TrustCFHeader  bool
	Limits         Limits
	MaxDevices     int   // 0 이면 100,000
	DiskLimitBytes int64 // 0 이면 8GiB
	MaxPending     int   // 0 이면 2,000
	// MaxPendingBytes 는 받는 사람별 대기 봉투 body 합계 한도다. 0 이면 64MiB.
	MaxPendingBytes int64
	// MaxFetchInFlight 는 서버 전체에서 동시에 처리하는 가져오기 수다. 0 이면 32.
	// 자리가 없으면 FetchWait(0 이면 5초)까지 기다리고, 그래도 없으면 429.
	MaxFetchInFlight int
	FetchWait        time.Duration
	NonceMax         int // 0 이면 1,000,000
	LimiterMaxKeys   int // 0 이면 100,000

	// OnEnvelope 는 봉투를 저장한 뒤 서버 자신의 배달 대기열(실시간 알림·푸시) 다음에 더 불린다(시험용 갈고리). 막히지 않게 빨리 돌아와야 한다.
	OnEnvelope func(toID []byte, expiresAt int64)
	// OnDeviceDeleted 는 기기를 지운 뒤(커밋 뒤) 서버 자신의 정리(DeviceDeleted: ws 닫기·blob 파일 삭제) 다음에
	// 더 불린다(시험용 갈고리).
	OnDeviceDeleted func(id []byte, blobIDs [][]byte)

	// --- S1b ---
	// Blobs 는 사진 blob 폴더다. nil 이면 /v1/blobs 경로를 달지 않는다.
	Blobs *blob.Store
	// MaxBlobPerRecipient 는 받는 사람별 blob 합계 한도다. 0 이면 200MiB.
	MaxBlobPerRecipient int64
	// BlobIOTimeout 은 blob 올리기·받기의 읽기·쓰기 기한이다(http.Server 의 30·60초 대신). 0 이면 5분.
	BlobIOTimeout time.Duration
	// Notifier 는 실시간 연결이 없는 기기에 알림을 보낸다. nil 이면 아무것도 안 함(S10 전).
	Notifier push.Notifier

	// --- S5 ---
	// Web 은 -web-dir 정적 처리기다(호스팅 B). nil 이면 꺼짐(그 밖 경로는 모두 JSON 404).
	// `/contact/`·`/.well-known/` 로 시작하는 경로만 넘긴다(web.Handles). /v1/·/healthz 는 위에서 먼저
	// 등록되므로 web 폴더에 같은 이름 파일이 있어도 가려지지 않는다.
	Web http.Handler
	// WS 는 실시간 연결 설정이다(MaxTotal = 설정 max_ws_total).
	WS ws.Options
	// DispatchQueue 는 OnEnvelope 배달 대기열 크기다. 0 이면 1,024.
	DispatchQueue int
}

// Server 는 HTTP API 전체다.
type Server struct {
	cfg      Config
	clk      clock.Clock
	st       *store.Store
	log      *slog.Logger
	verifier *auth.Verifier
	keyer    *ratelimit.Keyer

	limRegister    *ratelimit.Limiter
	limRegister48  *ratelimit.Limiter
	limRegisterAll *ratelimit.Limiter
	limEnvBytes    *ratelimit.Limiter
	limEnvBytes48  *ratelimit.Limiter
	limEnvIP       *ratelimit.Limiter
	limEnvTo       *ratelimit.Limiter
	limSigned      *ratelimit.Limiter
	limAuthFail    *ratelimit.Limiter
	limBlob        *ratelimit.Limiter
	limBlobBytes   *ratelimit.Limiter
	limBlobBytes48 *ratelimit.Limiter
	limInvite      *ratelimit.Limiter
	limClaim       *ratelimit.Limiter
	conc           *ratelimit.Concurrent
	// wsPerIP 는 IP별 열린 실시간 연결 수다(conc 와 따로 — 열린 연결이 요청 자리를 막지 않게).
	wsPerIP *ratelimit.Concurrent
	// fetchSlots 는 서버 전체 동시 가져오기 자리다(가득 차면 기다림 → 429).
	fetchSlots chan struct{}

	seen    seenToday
	handler http.Handler

	hub  *ws.Hub
	disp *ws.Dispatcher
	// getDevice 는 기기 찾기다(시험이 DB 조회 수를 세려고 바꿀 수 있음).
	getDevice func(ctx context.Context, id []byte) (*store.Device, error)
	// beforeWSServe 는 실시간 연결을 업그레이드한 뒤 Hub 목록에 넣기 직전에 불린다(시험용 갈고리 — 경쟁 재현).
	beforeWSServe func()
}

// New 는 서버를 만들고 모든 경로를 등록한다.
func New(cfg Config) *Server {
	if cfg.Clock == nil {
		cfg.Clock = clock.Real{}
	}
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	def := DefaultLimits()
	l := &cfg.Limits
	fillRule(&l.Register, def.Register)
	fillRule(&l.EnvelopeIP, def.EnvelopeIP)
	fillRule(&l.EnvelopeRecipient, def.EnvelopeRecipient)
	fillRule(&l.Blob, def.Blob)
	fillRule(&l.Invite, def.Invite)
	fillRule(&l.Claim, def.Claim)
	fillRule(&l.Signed, def.Signed)
	fillRule(&l.RegisterIP48, def.RegisterIP48)
	fillRule(&l.RegisterGlobal, def.RegisterGlobal)
	fillRule(&l.EnvelopeBytesIP, def.EnvelopeBytesIP)
	fillRule(&l.EnvelopeBytesIP48, def.EnvelopeBytesIP48)
	fillRule(&l.AuthFailures, def.AuthFailures)
	fillRule(&l.BlobBytesIP, def.BlobBytesIP)
	fillRule(&l.BlobBytesIP48, def.BlobBytesIP48)
	if cfg.MaxBlobPerRecipient <= 0 {
		cfg.MaxBlobPerRecipient = blob.MaxPerRecipientDef
	}
	if cfg.BlobIOTimeout <= 0 {
		cfg.BlobIOTimeout = BlobIOTimeoutDef
	}
	if l.ConcurrentPerIP <= 0 {
		l.ConcurrentPerIP = def.ConcurrentPerIP
	}
	if l.WSPerIP <= 0 {
		l.WSPerIP = def.WSPerIP
	}
	if cfg.MaxPendingBytes <= 0 {
		cfg.MaxPendingBytes = MaxPendingBytesDef
	}
	if cfg.MaxFetchInFlight <= 0 {
		cfg.MaxFetchInFlight = MaxFetchInFlight
	}
	if cfg.FetchWait <= 0 {
		cfg.FetchWait = FetchWaitDefault
	}
	if cfg.MaxDevices <= 0 {
		cfg.MaxDevices = 100_000
	}
	if cfg.DiskLimitBytes <= 0 {
		cfg.DiskLimitBytes = 8 << 30
	}
	if cfg.MaxPending <= 0 {
		cfg.MaxPending = MaxPendingDefault
	}
	s := &Server{
		cfg:         cfg,
		clk:         cfg.Clock,
		st:          cfg.Store,
		log:         cfg.Log,
		verifier:    &auth.Verifier{Nonces: auth.NewNonceCache(cfg.NonceMax)},
		keyer:       ratelimit.NewKeyer(),
		limRegister: ratelimit.NewLimiter(l.Register, cfg.LimiterMaxKeys),
		// 서버 전체 한도는 열쇠가 하나뿐이다.
		limRegisterAll: ratelimit.NewLimiter(l.RegisterGlobal, 1),
		limRegister48:  ratelimit.NewLimiter(l.RegisterIP48, cfg.LimiterMaxKeys),
		limEnvBytes:    ratelimit.NewLimiter(l.EnvelopeBytesIP, cfg.LimiterMaxKeys),
		limEnvBytes48:  ratelimit.NewLimiter(l.EnvelopeBytesIP48, cfg.LimiterMaxKeys),
		fetchSlots:     make(chan struct{}, cfg.MaxFetchInFlight),
		limEnvIP:       ratelimit.NewLimiter(l.EnvelopeIP, cfg.LimiterMaxKeys),
		limEnvTo:       ratelimit.NewLimiter(l.EnvelopeRecipient, cfg.LimiterMaxKeys),
		limSigned:      ratelimit.NewLimiter(l.Signed, cfg.LimiterMaxKeys),
		conc:           ratelimit.NewConcurrent(l.ConcurrentPerIP),
		wsPerIP:        ratelimit.NewConcurrent(l.WSPerIP),
		limAuthFail:    ratelimit.NewLimiter(l.AuthFailures, cfg.LimiterMaxKeys),
		limBlob:        ratelimit.NewLimiter(l.Blob, cfg.LimiterMaxKeys),
		limBlobBytes:   ratelimit.NewLimiter(l.BlobBytesIP, cfg.LimiterMaxKeys),
		limBlobBytes48: ratelimit.NewLimiter(l.BlobBytesIP48, cfg.LimiterMaxKeys),
		limInvite:      ratelimit.NewLimiter(l.Invite, cfg.LimiterMaxKeys),
		limClaim:       ratelimit.NewLimiter(l.Claim, cfg.LimiterMaxKeys),
	}
	// nonce 캐시가 넘쳐 11분이 되기 전에 기록이 밀려나면 개수만 경고한다(10분에 한 번까지, PROTOCOL 4.2).
	s.verifier.Nonces.OnOverflow = func(n int) { s.log.Warn("nonce 캐시 넘침", "버린수", n) }
	if s.st != nil {
		s.getDevice = s.st.GetDevice
		s.hub = ws.NewHub(cfg.WS, s.clk, s.log)
		s.disp = ws.NewDispatcher(s.hub, cfg.Notifier, cfg.DispatchQueue, s.log)
	}

	mux := http.NewServeMux()
	// 살아 있는지 확인(Cloudflare Tunnel·사람이 확인용).
	mux.Handle("/healthz", allowMethods(healthHandler(), http.MethodGet, http.MethodHead))

	if s.st != nil {
		// 경로는 메서드 없이 등록하고 메서드는 byMethod 가 고른다
		// (ServeMux 의 메서드 패턴은 405 를 text/plain 으로 보내기 때문).
		mux.Handle("/v1/devices", byMethod(map[string]http.Handler{
			http.MethodPost: http.HandlerFunc(s.handleRegister),
		}))
		mux.Handle("/v1/devices/me", byMethod(map[string]http.Handler{
			http.MethodDelete: s.signed(0, false, nil, s.handleDeleteDevice),
		}))
		mux.Handle("/v1/devices/me/push", byMethod(map[string]http.Handler{
			http.MethodPut:    s.signed(maxPushRequest, true, nil, s.handlePutPush),
			http.MethodDelete: s.signed(0, false, nil, s.handleDeletePush),
		}))
		mux.Handle("/v1/envelopes", byMethod(map[string]http.Handler{
			http.MethodPost: http.HandlerFunc(s.handleSendEnvelope),
			http.MethodGet:  s.signed(0, false, []string{"after", "limit"}, s.handleFetch),
		}))
		mux.Handle("/v1/envelopes/ack", byMethod(map[string]http.Handler{
			http.MethodPost: s.signed(maxAckRequest, true, nil, s.handleAck),
		}))
		if cfg.Blobs != nil {
			mux.Handle("/v1/blobs", byMethod(map[string]http.Handler{
				http.MethodPost: http.HandlerFunc(s.handleBlobUpload),
			}))
			mux.Handle("/v1/blobs/{id}", byMethod(map[string]http.Handler{
				http.MethodGet:    s.signed(0, false, nil, s.handleBlobGet),
				http.MethodDelete: s.signed(0, false, nil, s.handleBlobDelete),
			}))
		}
		mux.Handle("/v1/invites", byMethod(map[string]http.Handler{
			http.MethodPost: s.signed(maxInviteRequest, true, nil, s.handleCreateInvite),
		}))
		mux.Handle("/v1/invites/claim", byMethod(map[string]http.Handler{
			http.MethodPost: http.HandlerFunc(s.handleClaimInvite),
		}))
		mux.Handle("/v1/ws", byMethod(map[string]http.Handler{
			http.MethodGet: s.signed(0, false, nil, s.handleWS),
		}))
	}
	// 그 밖의 모든 경로는 404. 단 -web-dir 을 켰으면 `/contact/…`·`/.well-known/…` 은 정적 처리기로(S5).
	// 정적 처리기도 바깥 미들웨어(절대 주소·정리 안 된 경로 거절, 동시 처리 수, 공통 헤더, panic 받기)를
	// 그대로 거친다.
	webH := cfg.Web
	mux.Handle("/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if webH != nil && web.Handles(r.URL.Path) {
			webH.ServeHTTP(w, r)
			return
		}
		WriteError(w, http.StatusNotFound, "not_found")
	}))

	s.handler = commonHeaders(s.clk, recoverPanicLog(s.log, rejectAbsoluteForm(rejectUncleanPath(s.limitConcurrent(mux)))))
	return s
}

// ServeHTTP 는 http.Handler 를 채운다.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.handler.ServeHTTP(w, r) }

// ---------------------------------------------------------------------------
// 공통 처리

// rejectAbsoluteForm 은 요청 줄의 대상이 "/"로 시작하지 않으면(절대 주소 형식 등) 400 으로 끝낸다(PROTOCOL 3.1).
func rejectAbsoluteForm(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := strict.RequestTarget(r); err != nil {
			WriteError(w, http.StatusBadRequest, "bad_request")
			return
		}
		next.ServeHTTP(w, r)
	})
}

// ipKey 는 요청한 쪽 IP 의 HMAC 열쇠다.
func (s *Server) ipKey(r *http.Request) string {
	return s.keyer.IPKey(ratelimit.ClientIP(r, s.cfg.TrustCFHeader))
}

// allowIPTiers 는 IP 한도를 차례로 본다: IPv6 /48 묶음(lim48, IPv4 는 건너뜀) → IP(/64) → 서버 전체(limAll).
// 뒤 단계가 거절하면 앞 단계에서 쓴 몫을 돌려준다(거절된 요청이 다른 한도를 깎지 않게 —
// 특히 IP 한도에 걸린 요청이 서버 전체 몫이나 같은 /48 이웃의 몫을 쓰지 못하게).
// lim48·limAll 은 nil 이면 건너뛴다. n 은 쓸 토큰 수(횟수면 1, 바이트면 바이트 수).
func (s *Server) allowIPTiers(r *http.Request, now time.Time, n int64, lim48, limIP, limAll *ratelimit.Limiter) (bool, int) {
	ip := ratelimit.ClientIP(r, s.cfg.TrustCFHeader)
	type used struct {
		lim *ratelimit.Limiter
		key string
	}
	var tiers []used
	if lim48 != nil {
		if k, ok := s.keyer.IPKey48(ip); ok {
			tiers = append(tiers, used{lim48, k})
		}
	}
	tiers = append(tiers, used{limIP, s.keyer.IPKey(ip)})
	if limAll != nil {
		tiers = append(tiers, used{limAll, ratelimit.GlobalKey})
	}
	for i, t := range tiers {
		if ok, ra := t.lim.AllowN(t.key, n, now); !ok {
			for _, done := range tiers[:i] {
				done.lim.Refund(done.key, n)
			}
			return false, ra
		}
	}
	return true, 0
}

// concSlotKey 는 요청 맥락에 동시 처리 자리(concSlot)를 넣어 두는 열쇠다.
type concSlotKey struct{}

// concSlot 은 요청 하나가 차지한 IP별 동시 처리 자리다. 여러 번 돌려줘도 한 번만 돌려준다.
type concSlot struct {
	once    sync.Once
	release func()
}

func (c *concSlot) Release() { c.once.Do(c.release) }

// releaseConcSlot 은 이 요청의 동시 처리 자리를 지금 돌려준다(실시간 연결이 업그레이드된 뒤 부름).
// 열린 실시간 연결은 닫힐 때까지 이 함수가 돌아오지 않으므로, 돌려주지 않으면 같은 IP의
// 다른 요청(가져오기 등)이 모두 429 가 된다(S1b 넓은 검정 1번). 실시간 연결은 wsPerIP 로 따로 센다.
func releaseConcSlot(r *http.Request) {
	if slot, ok := r.Context().Value(concSlotKey{}).(*concSlot); ok {
		slot.Release()
	}
}

// limitConcurrent 는 IP별 동시 처리 수를 센다(넘으면 429).
// cloudflared 는 연결 하나에 여러 사람의 요청을 섞어 보내므로 TCP 연결이 아니라 IP별로 센다.
func (s *Server) limitConcurrent(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		key := s.ipKey(r)
		if !s.conc.Acquire(key) {
			writeRateLimited(w, 1)
			return
		}
		slot := &concSlot{release: func() { s.conc.Release(key) }}
		defer slot.Release()
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), concSlotKey{}, slot)))
	})
}

// byMethod 는 메서드마다 처리 함수를 고르고, 없는 메서드는 405 JSON 으로 끝낸다.
func byMethod(handlers map[string]http.Handler) http.Handler {
	allowed := make([]string, 0, len(handlers))
	for m := range handlers {
		allowed = append(allowed, m)
	}
	sort.Strings(allowed)
	allow := strings.Join(allowed, ", ")
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if h, ok := handlers[r.Method]; ok {
			h.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Allow", allow)
		WriteError(w, http.StatusMethodNotAllowed, "method_not_allowed")
	})
}

// writeJSON 은 v 를 JSON 으로 쓴다(encoding/json 으로만 만든다).
func writeJSON(w http.ResponseWriter, status int, v any) {
	body, err := json.Marshal(v)
	if err != nil {
		WriteError(w, http.StatusInternalServerError, "internal")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(append(body, '\n'))
}

// writeJSONHeader 는 응답 머리(Content-Type)와 상태를 쓴다. 본문은 부르는 쪽이 조금씩 쓴다(가져오기).
func writeJSONHeader(w http.ResponseWriter, status int) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
}

// writeRateLimited 는 429 rate_limited 와 Retry-After(정수 초, 1 이상)를 쓴다.
func writeRateLimited(w http.ResponseWriter, retryAfter int) {
	if retryAfter < 1 {
		retryAfter = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(retryAfter))
	WriteError(w, http.StatusTooManyRequests, "rate_limited")
}

// writeStrictError 는 strict 패키지 오류를 상태 코드로 바꾼다.
func writeStrictError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, strict.ErrTooLarge):
		WriteError(w, http.StatusRequestEntityTooLarge, "too_large")
	case errors.Is(err, strict.ErrMediaType):
		WriteError(w, http.StatusUnsupportedMediaType, "unsupported_media_type")
	default:
		WriteError(w, http.StatusBadRequest, "bad_request")
	}
}

// writeAuthError 는 서명 오류를 401 과 코드로 바꾼다. clock_skew 에는 서버 시각을 붙인다.
func (s *Server) writeAuthError(w http.ResponseWriter, err error, now time.Time) {
	switch {
	case errors.Is(err, auth.ErrClockSkew):
		writeJSON(w, http.StatusUnauthorized, struct {
			Error string `json:"error"`
			Now   int64  `json:"now"`
		}{"clock_skew", now.UnixMilli()})
	case errors.Is(err, auth.ErrReplay):
		WriteError(w, http.StatusUnauthorized, "replay")
	case errors.Is(err, auth.ErrUnknownDevice):
		WriteError(w, http.StatusUnauthorized, "unknown_device")
	default:
		WriteError(w, http.StatusUnauthorized, "bad_signature")
	}
}

// internalError 는 500 을 쓰고 로그에는 어느 단계인지(op)만 남긴다(오류 내용·ID 는 남기지 않음).
func (s *Server) internalError(w http.ResponseWriter, op string) {
	s.log.Error("내부 오류", "op", op)
	WriteError(w, http.StatusInternalServerError, "internal")
}

// randomID 는 서버가 만드는 무작위 16바이트 ID 다.
func randomID() []byte {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		panic("api: 난수를 만들 수 없음")
	}
	return b
}

// ---------------------------------------------------------------------------
// 서명 요청

// signedReq 는 서명 확인을 통과한 요청의 정보다.
type signedReq struct {
	dev   *store.Device
	body  []byte
	query map[string]string
	now   time.Time
}

type signedHandler func(w http.ResponseWriter, r *http.Request, req signedReq)

// signed 는 서명 요청 공통 처리다(PROTOCOL 4장).
// 순서: 415/413(본문) → 헤더 형식(401) → 서명 실패 한도(429, IP별) → 시각(401) → 기기 찾기(401 unknown_device)
// → 서명·nonce 재사용 확인(401)
// → 기기당 제한(429) → nonce 기록(401 replay: 동시에 온 같은 요청) → 쿼리(400) → last_seen_day → 처리 함수.
// maxBody 가 0 이면 본문이 없어야 한다(1바이트라도 있으면 413).
func (s *Server) signed(maxBody int64, jsonBody bool, query []string, h signedHandler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if jsonBody {
			if err := strict.ContentType(r.Header, "application/json"); err != nil {
				writeStrictError(w, err)
				return
			}
		}
		body, err := strict.ReadBody(w, r, maxBody)
		if err != nil {
			writeStrictError(w, err)
			return
		}
		now := s.clk.Now()
		hdr, ok := s.authPrecheck(w, r, now)
		if !ok {
			return
		}
		dev, err := s.getDevice(r.Context(), hdr.DeviceID[:])
		if err != nil {
			s.internalError(w, "get_device")
			return
		}
		if dev == nil {
			s.authFailed(w, r, auth.ErrUnknownDevice, now)
			return
		}
		if err := s.verifier.VerifySignature(hdr, r, body, dev.SignPub, now); err != nil {
			s.authFailed(w, r, err, now)
			return
		}
		// 기기당 제한은 nonce 기록 앞: 429 로 거절한 요청이 nonce 캐시를 채우지 않게(S1a 넓은 검정 5번).
		// 재전송은 위에서 이미 401 이라 남의 한도를 쓰지 못한다.
		if ok, ra := s.limSigned.Allow(s.keyer.Key(ratelimit.KindDevice, dev.ID), now); !ok {
			writeRateLimited(w, ra)
			return
		}
		if err := s.verifier.RecordNonce(hdr, now); err != nil {
			s.authFailed(w, r, err, now)
			return
		}
		q, err := strict.Query(r.URL.RawQuery, query...)
		if err != nil {
			writeStrictError(w, err)
			return
		}
		s.touch(r.Context(), dev.ID, now)
		h(w, r, signedReq{dev: dev, body: body, query: q, now: now})
	})
}

// authPrecheck 는 서명 헤더 형식(401, 서명 실패로 셈) → 서명 실패 한도(429) → 시각 차이(401 clock_skew, 세지 않음)를 본다.
// 실패 한도는 헤더 형식 검사 바로 뒤, 기기 찾기(DB)·Ed25519 검증 전에 본다(S1b 계획 확인, PROTOCOL 3.6).
// 통과하면 ok=true. 아니면 응답을 이미 썼다.
func (s *Server) authPrecheck(w http.ResponseWriter, r *http.Request, now time.Time) (auth.Headers, bool) {
	hdr, err := auth.ParseHeaders(r.Header)
	if err != nil {
		s.authFailed(w, r, err, now)
		return hdr, false
	}
	if ok, ra := s.limAuthFail.Peek(s.ipKey(r), now); !ok {
		writeRateLimited(w, ra)
		return hdr, false
	}
	if err := auth.CheckSkew(hdr.TS, now); err != nil {
		// 시계가 틀린 정상 앱일 수 있어 세지 않는다.
		s.writeAuthError(w, err, now)
		return hdr, false
	}
	return hdr, true
}

// authFailed 는 401 을 쓰고, bad_signature·unknown_device·replay 면 요청한 IP 의 서명 실패 몫을 하나 쓴다.
func (s *Server) authFailed(w http.ResponseWriter, r *http.Request, err error, now time.Time) {
	if !errors.Is(err, auth.ErrClockSkew) {
		s.limAuthFail.Charge(s.ipKey(r), now)
	}
	s.writeAuthError(w, err, now)
}

// ---------------------------------------------------------------------------
// 실시간·blob 정리 (run.go 가 부름)

// DeviceDeleted 는 기기를 지운 뒤(커밋 뒤) 실시간 연결을 닫고 blob 파일을 지운다.
// DELETE /v1/devices/me 와 90일 청소(store.Cleaner.OnDeviceDeleted) 둘 다 이것을 부른다.
func (s *Server) DeviceDeleted(id []byte, blobIDs [][]byte) {
	if s.hub != nil {
		s.hub.CloseDevice(id)
	}
	if s.cfg.Blobs != nil && len(blobIDs) > 0 {
		s.cfg.Blobs.Remove(blobIDs)
	}
}

// CloseRealtime 은 새 실시간 연결을 받지 않고 열린 것을 모두 닫는다.
// http.Server.RegisterOnShutdown 에 건다(가로챈 연결은 Shutdown 이 닫지 않음).
func (s *Server) CloseRealtime() {
	if s.hub != nil {
		s.hub.CloseAll()
	}
}

// StopDispatcher 는 OnEnvelope 배달 고루틴을 멈추고 기다린다(DB 를 닫기 전에).
func (s *Server) StopDispatcher() {
	if s.disp != nil {
		s.disp.Stop()
	}
}

// Hub 는 실시간 연결 목록이다(시험용).
func (s *Server) Hub() *ws.Hub { return s.hub }

// Dispatcher 는 배달 고루틴이다(시험용).
func (s *Server) Dispatcher() *ws.Dispatcher { return s.disp }

// envelopeStored 는 봉투를 저장한 뒤 알림을 대기열에 넣는다(막히지 않음).
func (s *Server) envelopeStored(to []byte, expiresAt int64) {
	if s.disp != nil {
		s.disp.Enqueue(to, expiresAt)
	}
	if s.cfg.OnEnvelope != nil {
		s.cfg.OnEnvelope(to, expiresAt)
	}
}

// seenToday 는 "오늘 last_seen_day 를 이미 씀"을 메모리에 기억해 DB 쓰기를 하루 한 번으로 줄인다.
type seenToday struct {
	mu  sync.Mutex
	day int64
	ids map[[16]byte]struct{}
}

// mark 는 오늘 처음이면 true 를 돌려주고 기억한다.
func (t *seenToday) mark(id []byte, day int64) bool {
	var k [16]byte
	copy(k[:], id)
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.ids == nil || t.day != day {
		t.ids = map[[16]byte]struct{}{}
		t.day = day
	}
	if _, ok := t.ids[k]; ok {
		return false
	}
	t.ids[k] = struct{}{}
	return true
}

// forget 은 기기를 지웠을 때 기억을 지운다(다시 등록하면 새로 씀).
func (t *seenToday) forget(id []byte) {
	var k [16]byte
	copy(k[:], id)
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.ids, k)
}

// touch 는 오늘 처음 본 기기면 last_seen_day 를 덮어쓴다.
func (s *Server) touch(ctx context.Context, id []byte, now time.Time) {
	day := store.Day(now)
	if !s.seen.mark(id, day) {
		return
	}
	if err := s.st.TouchLastSeen(ctx, id, day); err != nil {
		s.seen.forget(id) // 다음 요청에서 다시 해 본다.
		s.log.Error("내부 오류", "op", "touch_last_seen")
	}
}
