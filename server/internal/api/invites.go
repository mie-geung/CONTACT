package api

import (
	"errors"
	"net/http"

	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// maxClaimRequest 는 claim 요청 본문 최대 크기다.
const maxClaimRequest = 1 << 10

// inviteIn 은 초대 요청 본문 {"id": b64u16} 이다(만들기·claim 같음).
type inviteIn struct {
	ID string `json:"id"`
}

// handleCreateInvite 는 POST /v1/invites {"id"} (서명, PROTOCOL 3.2).
// 새로: 201 {"expires_at"} (= 지금 + 24시간). 같은 기기·같은 ID 다시: 200 + 처음 expires_at(멱등).
// 다른 기기의 ID: 409 conflict. 살아 있는 초대 20개 초과: 429 too_many_invites. 기기당 30회/일: 429 rate_limited.
func (s *Server) handleCreateInvite(w http.ResponseWriter, r *http.Request, req signedReq) {
	var in inviteIn
	if err := strict.DecodeJSON(req.body, &in); err != nil {
		writeStrictError(w, err)
		return
	}
	id, err := strict.B64u(in.ID, 16)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	if ok, ra := s.limInvite.Allow(s.keyer.Key(ratelimit.KindInvite, req.dev.ID), req.now); !ok {
		writeRateLimited(w, ra)
		return
	}
	now := req.now.UnixMilli()
	exp, created, err := s.st.CreateInvite(r.Context(), id, req.dev.ID, now, now+InviteTTL.Milliseconds(), MaxLiveInvites)
	switch {
	case errors.Is(err, store.ErrConflict):
		WriteError(w, http.StatusConflict, "conflict")
		return
	case errors.Is(err, store.ErrTooManyInvites):
		WriteError(w, http.StatusTooManyRequests, "too_many_invites")
		return
	case err != nil:
		s.internalError(w, "create_invite")
		return
	}
	status := http.StatusOK
	if created {
		status = http.StatusCreated
	}
	writeJSON(w, status, struct {
		ExpiresAt int64 `json:"expires_at"`
	}{exp})
}

// handleClaimInvite 는 POST /v1/invites/claim {"id"} (인증 없음).
// 살아 있는 초대를 한 문장으로 지운다: 동시에 여럿이 와도 한 명만 200 {}, 나머지·없음·만료는 404 invite_unavailable.
// 순서: IP 제한(429) → 415/413 → 해석(400) → 처리.
func (s *Server) handleClaimInvite(w http.ResponseWriter, r *http.Request) {
	now := s.clk.Now()
	if ok, ra := s.limClaim.Allow(s.ipKey(r), now); !ok {
		writeRateLimited(w, ra)
		return
	}
	if err := strict.ContentType(r.Header, "application/json"); err != nil {
		writeStrictError(w, err)
		return
	}
	raw, err := strict.ReadBody(w, r, maxClaimRequest)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	var in inviteIn
	if err := strict.DecodeJSON(raw, &in); err != nil {
		writeStrictError(w, err)
		return
	}
	if _, err := strict.Query(r.URL.RawQuery); err != nil {
		writeStrictError(w, err)
		return
	}
	id, err := strict.B64u(in.ID, 16)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	ok, err := s.st.ClaimInvite(r.Context(), id, now.UnixMilli())
	if err != nil {
		s.internalError(w, "claim_invite")
		return
	}
	if !ok {
		WriteError(w, http.StatusNotFound, "invite_unavailable")
		return
	}
	writeJSON(w, http.StatusOK, struct{}{})
}
