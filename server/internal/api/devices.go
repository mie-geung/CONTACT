package api

import (
	"errors"
	"net/http"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// handleRegister 는 POST /v1/devices (기기 등록, PROTOCOL 3.2·4.3).
// 기기가 아직 없으므로 본문의 sign_pub 으로 서명을 검증한다.
// 순서: IP 제한(429: IPv6 /48 묶음 → IP(/64) → 서버 전체) → 415/413 → 헤더 형식·시각(401) → 본문·쿼리 해석(400)
// → X-Contact-Device == SHA-256(sign_pub)[0:16] (401) → 서명·nonce(401) → 저장(507/201/200).
func (s *Server) handleRegister(w http.ResponseWriter, r *http.Request) {
	now := s.clk.Now()
	if ok, ra := s.allowIPTiers(r, now, 1, s.limRegister48, s.limRegister, s.limRegisterAll); !ok {
		writeRateLimited(w, ra)
		return
	}
	if err := strict.ContentType(r.Header, "application/json"); err != nil {
		writeStrictError(w, err)
		return
	}
	body, err := strict.ReadBody(w, r, maxRegisterRequest)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	hdr, err := s.verifier.Precheck(r, now)
	if err != nil {
		s.writeAuthError(w, err, now)
		return
	}
	var req struct {
		SignPub      string `json:"sign_pub"`
		DeliveryHash string `json:"delivery_hash"`
	}
	if err := strict.DecodeJSON(body, &req); err != nil {
		writeStrictError(w, err)
		return
	}
	if _, err := strict.Query(r.URL.RawQuery); err != nil {
		writeStrictError(w, err)
		return
	}
	pub, err := strict.B64u(req.SignPub, 32)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	hash, err := strict.B64u(req.DeliveryHash, 32)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	if auth.DeviceIDFromPub(pub) != hdr.DeviceID {
		s.writeAuthError(w, auth.ErrBadSignature, now)
		return
	}
	if err := s.verifier.Verify(hdr, r, body, pub, now); err != nil {
		s.writeAuthError(w, err, now)
		return
	}
	day := store.Day(now)
	created, err := s.st.RegisterDevice(r.Context(), hdr.DeviceID[:], pub, hash, day, s.cfg.MaxDevices)
	switch {
	case errors.Is(err, store.ErrServerFull):
		WriteError(w, http.StatusInsufficientStorage, "server_full")
		return
	case errors.Is(err, store.ErrKeyMismatch):
		s.writeAuthError(w, auth.ErrBadSignature, now)
		return
	case err != nil:
		s.internalError(w, "register")
		return
	}
	s.seen.mark(hdr.DeviceID[:], day)
	status := http.StatusOK
	if created {
		status = http.StatusCreated
	}
	writeJSON(w, status, struct {
		DeviceID string `json:"device_id"`
	}{strict.B64uEncode(hdr.DeviceID[:])})
}

// handleDeleteDevice 는 DELETE /v1/devices/me: 기기와 관련된 모든 것을 지운다.
func (s *Server) handleDeleteDevice(w http.ResponseWriter, r *http.Request, req signedReq) {
	_, blobIDs, err := s.st.DeleteDevice(r.Context(), req.dev.ID)
	if err != nil {
		s.internalError(w, "delete_device")
		return
	}
	s.seen.forget(req.dev.ID)
	// 커밋 뒤에 부른다(S1b: blob 파일 삭제·ws 닫기).
	if s.cfg.OnDeviceDeleted != nil {
		s.cfg.OnDeviceDeleted(req.dev.ID, blobIDs)
	}
	w.WriteHeader(http.StatusNoContent)
}

// 알림 종류(PROTOCOL 3.2).
var pushKinds = map[string]bool{"apns": true, "apns_sandbox": true, "fcm": true}

// validPushToken 은 1~4,096바이트, 출력 가능한 ASCII(0x20~0x7E)만인지 본다.
func validPushToken(t string) bool {
	if len(t) < 1 || len(t) > MaxPushToken {
		return false
	}
	for i := 0; i < len(t); i++ {
		if t[i] < 0x20 || t[i] > 0x7e {
			return false
		}
	}
	return true
}

// handlePutPush 는 PUT /v1/devices/me/push: 알림 토큰을 넣는다(실제 발송은 S10).
func (s *Server) handlePutPush(w http.ResponseWriter, r *http.Request, req signedReq) {
	var in struct {
		Kind  string `json:"kind"`
		Token string `json:"token"`
	}
	if err := strict.DecodeJSON(req.body, &in); err != nil {
		writeStrictError(w, err)
		return
	}
	if !pushKinds[in.Kind] || !validPushToken(in.Token) {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	if err := s.st.SetPush(r.Context(), req.dev.ID, in.Kind, in.Token); err != nil {
		s.internalError(w, "set_push")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// handleDeletePush 는 DELETE /v1/devices/me/push: 알림 토큰을 지운다.
func (s *Server) handleDeletePush(w http.ResponseWriter, r *http.Request, req signedReq) {
	if err := s.st.ClearPush(r.Context(), req.dev.ID); err != nil {
		s.internalError(w, "clear_push")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
