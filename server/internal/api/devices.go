package api

import (
	"errors"
	"net/http"
	"strings"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// handleRegister 는 POST /v1/devices (기기 등록, PROTOCOL 3.2·4.3).
// 기기가 아직 없으므로 본문의 sign_pub 으로 서명을 검증한다.
// 순서: IP 제한(429: IPv6 /48 묶음 → IP(/64) → 서버 전체) → 415/413 → 헤더 형식(401) → 서명 실패 한도(429) → 시각(401)
// → 본문·쿼리 해석(400, 약한 sign_pub 포함) → X-Contact-Device == SHA-256(sign_pub)[0:16] (401) → 서명·nonce(401)
// → 저장(507/201/200).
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
	hdr, ok := s.authPrecheck(w, r, now)
	if !ok {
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
	// 약한 열쇠(작은 위수 점·정규형 아닌 y)는 서명을 보기 전에 400(PROTOCOL 4.3·6.1).
	// Go ed25519.Verify 는 이런 열쇠를 받아들여 "아무나 서명할 수 있는 기기"가 생긴다.
	if auth.IsWeakEd25519PublicKey(pub) {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	if auth.DeviceIDFromPub(pub) != hdr.DeviceID {
		s.authFailed(w, r, auth.ErrBadSignature, now)
		return
	}
	if err := s.verifier.Verify(hdr, r, body, pub, now); err != nil {
		s.authFailed(w, r, err, now)
		return
	}
	day := store.Day(now)
	created, err := s.st.RegisterDevice(r.Context(), hdr.DeviceID[:], pub, hash, day, s.cfg.MaxDevices)
	switch {
	case errors.Is(err, store.ErrServerFull):
		WriteError(w, http.StatusInsufficientStorage, "server_full")
		return
	case errors.Is(err, store.ErrKeyMismatch):
		s.authFailed(w, r, auth.ErrBadSignature, now)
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
	// 커밋 뒤에 부른다: 실시간 연결 닫기·blob 파일 삭제.
	s.DeviceDeleted(req.dev.ID, blobIDs)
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

// handlePutPush 는 PUT /v1/devices/me/push: 알림 토큰을 넣는다(같은 토큰을 가진 다른 기기 것은 지움, 발송은 push 패키지).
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
	if in.Kind == "apns" || in.Kind == "apns_sandbox" {
		// APNs 토큰은 16진이라 대소문자만 다른 같은 토큰이 있을 수 있다. 소문자로 맞춰 저장해야
		// "같은 토큰을 가진 다른 기기 것 지우기"가 대소문자와 상관없이 걸린다(S10a 넓은 검정 7번).
		in.Token = strings.ToLower(in.Token)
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
