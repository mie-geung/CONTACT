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
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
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
	ConcurrentPerIP   int            // 동시에 처리 중인 요청(+ 실시간 연결) 수, IP당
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
	MaxFetch           = 100      // 가져오기 한 번
	MaxAck             = 100      // ack 한 번
	MaxPushToken       = 4_096    // 알림 토큰
	maxRegisterRequest = 1 << 10
	maxPushRequest     = 8 << 10
	maxAckRequest      = 8 << 10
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
	NonceMax       int   // 0 이면 1,000,000
	LimiterMaxKeys int   // 0 이면 100,000

	// OnEnvelope 는 봉투를 저장한 뒤 불린다(S1b: 실시간 알림·푸시). 막히지 않게 빨리 돌아와야 한다.
	OnEnvelope func(toID []byte, expiresAt int64)
	// OnDeviceDeleted 는 기기를 지운 뒤(커밋 뒤) 불린다(S1b: ws 닫기·blob 파일 삭제).
	OnDeviceDeleted func(id []byte, blobIDs [][]byte)
}

// Server 는 HTTP API 전체다.
type Server struct {
	cfg      Config
	clk      clock.Clock
	st       *store.Store
	log      *slog.Logger
	verifier *auth.Verifier
	keyer    *ratelimit.Keyer

	limRegister *ratelimit.Limiter
	limEnvIP    *ratelimit.Limiter
	limEnvTo    *ratelimit.Limiter
	limSigned   *ratelimit.Limiter
	conc        *ratelimit.Concurrent

	seen    seenToday
	handler http.Handler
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
	if l.ConcurrentPerIP <= 0 {
		l.ConcurrentPerIP = def.ConcurrentPerIP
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
		limEnvIP:    ratelimit.NewLimiter(l.EnvelopeIP, cfg.LimiterMaxKeys),
		limEnvTo:    ratelimit.NewLimiter(l.EnvelopeRecipient, cfg.LimiterMaxKeys),
		limSigned:   ratelimit.NewLimiter(l.Signed, cfg.LimiterMaxKeys),
		conc:        ratelimit.NewConcurrent(l.ConcurrentPerIP),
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
		// S1b 자리: /v1/blobs, /v1/blobs/{id}, /v1/invites, /v1/invites/claim, /v1/ws
	}
	// 나중에 붙일 자리: mux.Handle("/", …) — -web-dir 정적 페이지 (S5, 켰을 때만)

	// 그 밖의 모든 경로는 404.
	mux.Handle("/", http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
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

// limitConcurrent 는 IP별 동시 처리 수를 센다(넘으면 429).
// cloudflared 는 연결 하나에 여러 사람의 요청을 섞어 보내므로 TCP 연결이 아니라 IP별로 센다.
func (s *Server) limitConcurrent(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		key := s.ipKey(r)
		if !s.conc.Acquire(key) {
			writeRateLimited(w, 1)
			return
		}
		defer s.conc.Release(key)
		next.ServeHTTP(w, r)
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
// 순서: 415/413(본문) → 헤더 형식·시각(401) → 기기 찾기(401 unknown_device) → 서명·nonce(401)
// → 기기당 제한(429) → 쿼리(400) → last_seen_day → 처리 함수.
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
		hdr, err := s.verifier.Precheck(r, now)
		if err != nil {
			s.writeAuthError(w, err, now)
			return
		}
		dev, err := s.st.GetDevice(r.Context(), hdr.DeviceID[:])
		if err != nil {
			s.internalError(w, "get_device")
			return
		}
		if dev == nil {
			s.writeAuthError(w, auth.ErrUnknownDevice, now)
			return
		}
		if err := s.verifier.Verify(hdr, r, body, dev.SignPub, now); err != nil {
			s.writeAuthError(w, err, now)
			return
		}
		if ok, ra := s.limSigned.Allow(s.keyer.Key(ratelimit.KindDevice, dev.ID), now); !ok {
			writeRateLimited(w, ra)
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
