package api

import (
	"errors"
	"net/http"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// handleSendEnvelope 는 POST /v1/envelopes (배달 토큰 인증, 서명 없음 — PLAN 2.2).
// 순서(PROTOCOL 3.2): IP 제한(429) → 415/413 → 해석(400) → 토큰(404) → 받는 사람 제한(429, 토큰이 맞을 때만 셈)
// → 대기 수(507 mailbox_full) → 디스크(507 server_full) → 저장 → OnEnvelope.
func (s *Server) handleSendEnvelope(w http.ResponseWriter, r *http.Request) {
	now := s.clk.Now()
	if ok, ra := s.limEnvIP.Allow(s.ipKey(r), now); !ok {
		writeRateLimited(w, ra)
		return
	}
	if err := strict.ContentType(r.Header, "application/json"); err != nil {
		writeStrictError(w, err)
		return
	}
	raw, err := strict.ReadBody(w, r, MaxEnvelopeRequest)
	if err != nil {
		writeStrictError(w, err)
		return
	}

	// 해석(400). body 가 65,536바이트를 넘으면 413.
	var in struct {
		To   string `json:"to"`
		TTL  int64  `json:"ttl"`
		Body string `json:"body"`
	}
	if err := strict.DecodeJSON(raw, &in); err != nil {
		writeStrictError(w, err)
		return
	}
	if _, err := strict.Query(r.URL.RawQuery); err != nil {
		writeStrictError(w, err)
		return
	}
	token, err := auth.ParseDeliveryToken(r.Header)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	to, err := strict.B64u(in.To, 16)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	if !allowedTTL[in.TTL] {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	body, err := strict.B64uRange(in.Body, 1, MaxEnvelopeBody)
	if err != nil {
		writeStrictError(w, err)
		return
	}

	// 배달 토큰(404). 기기가 없어도 가짜 해시와 비교해 걸리는 시간을 비슷하게 한다.
	dev, err := s.st.GetDevice(r.Context(), to)
	if err != nil {
		s.internalError(w, "get_device")
		return
	}
	var hash []byte
	if dev != nil {
		hash = dev.DeliveryHash
	}
	if !auth.DeliveryMatches(token, hash) {
		WriteError(w, http.StatusNotFound, "unknown_recipient")
		return
	}

	// 받는 사람 제한(토큰이 맞은 요청만 센다 — 토큰 없는 사람이 남의 한도를 써 버리지 못하게).
	if ok, ra := s.limEnvTo.Allow(s.keyer.Key(ratelimit.KindTo, to), now); !ok {
		writeRateLimited(w, ra)
		return
	}

	// 디스크 사용량은 트랜잭션 밖에서 미리 잰다(트랜잭션 안에서 파일 입출력을 하지 않음).
	used, err := s.st.UsedBytes(r.Context())
	if err != nil {
		s.internalError(w, "disk_usage")
		return
	}
	diskFull := used+int64(len(body)) > s.cfg.DiskLimitBytes

	serverTS := now.UnixMilli()
	expiresAt := serverTS + in.TTL*1000
	id := randomID()
	_, err = s.st.InsertEnvelope(r.Context(), to, id, body, serverTS, expiresAt, s.cfg.MaxPending, diskFull)
	switch {
	case errors.Is(err, store.ErrUnknownRecipient): // 그 사이 지워진 기기
		WriteError(w, http.StatusNotFound, "unknown_recipient")
		return
	case errors.Is(err, store.ErrMailboxFull):
		WriteError(w, http.StatusInsufficientStorage, "mailbox_full")
		return
	case errors.Is(err, store.ErrServerFull):
		WriteError(w, http.StatusInsufficientStorage, "server_full")
		return
	case err != nil:
		s.internalError(w, "insert_envelope")
		return
	}
	if s.cfg.OnEnvelope != nil {
		s.cfg.OnEnvelope(to, expiresAt)
	}
	writeJSON(w, http.StatusCreated, struct {
		ID        string `json:"id"`
		ServerTS  int64  `json:"server_ts"`
		ExpiresAt int64  `json:"expires_at"`
	}{strict.B64uEncode(id), serverTS, expiresAt})
}

// envelopeOut 은 가져오기 응답의 봉투 하나다.
type envelopeOut struct {
	Seq       int64  `json:"seq"`
	ID        string `json:"id"`
	ServerTS  int64  `json:"server_ts"`
	ExpiresAt int64  `json:"expires_at"`
	Body      string `json:"body"`
}

// handleFetch 는 GET /v1/envelopes?after=<seq>&limit=<n> (서명).
// 내 봉투 중 살아 있는 것(expires_at > 지금)을 seq 순으로. after 기본 0, limit 1~100 기본 100.
func (s *Server) handleFetch(w http.ResponseWriter, r *http.Request, req signedReq) {
	after := int64(0)
	limit := int64(MaxFetch)
	if v, ok := req.query["after"]; ok {
		n, err := strict.Uint(v)
		if err != nil {
			writeStrictError(w, err)
			return
		}
		after = n
	}
	if v, ok := req.query["limit"]; ok {
		n, err := strict.Uint(v)
		if err != nil || n < 1 || n > MaxFetch {
			WriteError(w, http.StatusBadRequest, "bad_request")
			return
		}
		limit = n
	}
	nowMs := req.now.UnixMilli()
	envs, more, err := s.st.FetchEnvelopes(r.Context(), req.dev.ID, after, int(limit), nowMs)
	if err != nil {
		s.internalError(w, "fetch")
		return
	}
	out := make([]envelopeOut, 0, len(envs))
	for _, e := range envs {
		out = append(out, envelopeOut{e.Seq, strict.B64uEncode(e.ID), e.ServerTS, e.ExpiresAt, strict.B64uEncode(e.Body)})
	}
	writeJSON(w, http.StatusOK, struct {
		Now       int64         `json:"now"`
		Envelopes []envelopeOut `json:"envelopes"`
		More      bool          `json:"more"`
	}{nowMs, out, more})
}

// handleAck 는 POST /v1/envelopes/ack {"ids":[…]} (서명). 1~100개, 내 것만 지우고 남의 것은 조용히 무시.
func (s *Server) handleAck(w http.ResponseWriter, r *http.Request, req signedReq) {
	var in struct {
		IDs []string `json:"ids"`
	}
	if err := strict.DecodeJSON(req.body, &in); err != nil {
		writeStrictError(w, err)
		return
	}
	if len(in.IDs) < 1 || len(in.IDs) > MaxAck {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	ids := make([][]byte, 0, len(in.IDs))
	for _, v := range in.IDs {
		id, err := strict.B64u(v, 16)
		if err != nil {
			writeStrictError(w, err)
			return
		}
		ids = append(ids, id)
	}
	n, err := s.st.AckEnvelopes(r.Context(), req.dev.ID, ids)
	if err != nil {
		s.internalError(w, "ack")
		return
	}
	writeJSON(w, http.StatusOK, struct {
		Deleted int64 `json:"deleted"`
	}{n})
}
