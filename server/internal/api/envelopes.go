package api

import (
	"bufio"
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// handleSendEnvelope 는 POST /v1/envelopes (배달 토큰 인증, 서명 없음 — PLAN 2.2).
// 순서(PROTOCOL 3.2): IP 제한(429) → 415/413 → 해석(400) → IP 바이트 제한(429) → 토큰(404) → 받는 사람 제한(429, 토큰이 맞을 때만 셈)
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

	// IP 바이트 제한(429): 보내는 사람은 익명이므로 IP(/64)·IPv6 /48 묶음별로 body 바이트를 센다
	// (IP 하나로 서버 디스크를 채우지 못하게 — S1a 넓은 검정 2번). 토큰이 틀린 요청도 센다(내 IP 의 몫).
	if ok, ra := s.allowIPTiers(r, now, int64(len(body)), s.limEnvBytes48, s.limEnvBytes, nil); !ok {
		writeRateLimited(w, ra)
		return
	}

	// 배달 토큰(404). 기기가 없어도 가짜 해시와 비교해 걸리는 시간을 비슷하게 한다.
	dev, err := s.getDevice(r.Context(), to)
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
	// blob 파일 합계 + 올리는 중인 예약도 더한다(PROTOCOL 3.2 디스크 한도).
	if s.cfg.Blobs != nil {
		used += s.cfg.Blobs.Used()
	}
	diskFull := used+int64(len(body)) > s.cfg.DiskLimitBytes

	serverTS := now.UnixMilli()
	expiresAt := serverTS + in.TTL*1000
	id := randomID()
	_, err = s.st.InsertEnvelope(r.Context(), to, id, body, serverTS, expiresAt, s.cfg.MaxPending, s.cfg.MaxPendingBytes, diskFull)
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
	s.envelopeStored(to, expiresAt)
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
	// 서버 전체 동시 가져오기 수를 제한한다(IP 를 바꿔 가며 동시에 가져와도 메모리가 한없이 늘지 않게).
	if !s.acquireFetchSlot(r.Context()) {
		writeRateLimited(w, 1)
		return
	}
	defer func() { <-s.fetchSlots }()

	nowMs := req.now.UnixMilli()
	envs, more, err := s.st.FetchEnvelopes(r.Context(), req.dev.ID, after, int(limit), nowMs, MaxFetchBytes)
	if err != nil {
		s.internalError(w, "fetch")
		return
	}
	writeFetchResponse(w, nowMs, envs, more)
}

// acquireFetchSlot 은 가져오기 자리 하나를 얻는다. 가득 차 있으면 FetchWait 까지 기다리고, 그래도 없으면 false.
func (s *Server) acquireFetchSlot(ctx context.Context) bool {
	select {
	case s.fetchSlots <- struct{}{}:
		return true
	default:
	}
	t := time.NewTimer(s.cfg.FetchWait)
	defer t.Stop()
	select {
	case s.fetchSlots <- struct{}{}:
		return true
	case <-t.C:
		return false
	case <-ctx.Done():
		return false
	}
}

// writeFetchResponse 는 가져오기 응답을 봉투 하나씩 바로 써 나간다.
// 응답 전체를 한 번에 만들면(json.Marshal + 복사) 원본 크기의 몇 배를 한꺼번에 잡으므로
// 봉투마다 b64u 로 바꾸며 바로 쓴다(S1a 넓은 검정 1번). 결과 바이트는 json.Marshal 로 만든 것과 같다
// (TestFetchResponseBytesExact 가 확인):
// {"now":ms,"envelopes":[…],"more":bool} + 줄바꿈.
func writeFetchResponse(w http.ResponseWriter, nowMs int64, envs []store.Envelope, more bool) {
	writeJSONHeader(w, http.StatusOK)
	bw := bufio.NewWriterSize(w, 32<<10)
	bw.WriteString(`{"now":`)
	bw.WriteString(strconv.FormatInt(nowMs, 10))
	bw.WriteString(`,"envelopes":[`)
	for i := range envs {
		e := &envs[i]
		if i > 0 {
			bw.WriteByte(',')
		}
		// envelopeOut 과 같은 순서·이름. 값은 정수와 b64u 글자(A-Z a-z 0-9 - _)뿐이라 JSON 이스케이프가 필요 없다.
		bw.WriteString(`{"seq":`)
		bw.WriteString(strconv.FormatInt(e.Seq, 10))
		bw.WriteString(`,"id":"`)
		bw.WriteString(strict.B64uEncode(e.ID))
		bw.WriteString(`","server_ts":`)
		bw.WriteString(strconv.FormatInt(e.ServerTS, 10))
		bw.WriteString(`,"expires_at":`)
		bw.WriteString(strconv.FormatInt(e.ExpiresAt, 10))
		bw.WriteString(`,"body":"`)
		// body 는 b64u 로 바꾸면서 바로 쓴다(문자열을 따로 만들지 않음).
		enc := base64.NewEncoder(base64.RawURLEncoding, bw)
		enc.Write(e.Body)
		enc.Close()
		bw.WriteString(`"}`)
		e.Body = nil // 다 쓴 원본은 바로 놓아 준다.
	}
	bw.WriteString(`],"more":`)
	bw.WriteString(strconv.FormatBool(more))
	bw.WriteString("}\n")
	_ = bw.Flush() // 상대가 끊었으면 더 할 일이 없다.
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
