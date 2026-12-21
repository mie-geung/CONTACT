package api

import (
	"encoding/base64"
	"net/http"
	"strings"
	"time"

	"github.com/coder/websocket"
)

// headerHasToken 은 쉼표로 나뉜 헤더 값들 중에 token 이 있는지 본다(대소문자 무시).
func headerHasToken(h http.Header, name, token string) bool {
	for _, v := range h.Values(name) {
		for _, t := range strings.Split(v, ",") {
			if strings.EqualFold(strings.TrimSpace(t), token) {
				return true
			}
		}
	}
	return false
}

// validUpgrade 는 WebSocket 업그레이드 헤더를 미리 본다. websocket.Accept 가 직접 쓰는 오류는
// text/plain 이라, 여기서 먼저 걸러 3.1 JSON 형식(400 bad_request)으로 답한다.
func validUpgrade(r *http.Request) bool {
	if !r.ProtoAtLeast(1, 1) {
		return false
	}
	if !headerHasToken(r.Header, "Connection", "upgrade") || !headerHasToken(r.Header, "Upgrade", "websocket") {
		return false
	}
	if v := r.Header.Values("Sec-WebSocket-Version"); len(v) != 1 || v[0] != "13" {
		return false
	}
	keys := r.Header.Values("Sec-WebSocket-Key")
	if len(keys) != 1 {
		return false
	}
	k, err := base64.StdEncoding.DecodeString(strings.TrimSpace(keys[0]))
	return err == nil && len(k) == 16
}

// handleWS 는 GET /v1/ws (업그레이드 요청 자체를 서명, PROTOCOL 3.4).
// 순서: (서명 401 — signed) → Origin 헤더 있음 400 → 업그레이드 헤더 400 → 서버 전체 한도 429 → 업그레이드.
// 연결이 닫힐 때까지 이 함수가 돌아오지 않으므로, 열린 연결은 IP별 동시 처리 수(limitConcurrent)에 계속 들어간다.
func (s *Server) handleWS(w http.ResponseWriter, r *http.Request, req signedReq) {
	// 브라우저에서의 연결을 받지 않는다(앱은 Origin 을 보내지 않음).
	if len(r.Header.Values("Origin")) > 0 {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	if !validUpgrade(r) {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	if !s.hub.Reserve() {
		writeRateLimited(w, 1)
		return
	}
	// http.Server 의 ReadTimeout·WriteTimeout 이 걸어 둔 소켓 기한을 지운다.
	// coder/websocket 은 가로챈 연결의 기한을 지우지 않아, 그대로 두면 30~60초 뒤 연결이 끊긴다.
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Time{})
	_ = rc.SetWriteDeadline(time.Time{})
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		// 압축(permessage-deflate) 없음. OriginPatterns 는 쓰지 않는다(Origin 이 있으면 위에서 이미 400).
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		s.hub.Unreserve()
		return // Accept 가 이미 답했다(가로채기 실패 등 — 위 검사 뒤라 드묾).
	}
	s.hub.Serve(c, req.dev.ID)
}
