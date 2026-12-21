package api

import (
	"context"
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
// 순서: (서명 401 — signed) → Origin 헤더 있음 400 → 업그레이드 헤더 400 → IP별 실시간 연결 수 429
// → 서버 전체 한도 429 → 업그레이드.
// 업그레이드가 끝나면 IP별 동시 처리 자리(limitConcurrent)는 돌려주고, 연결이 닫힐 때까지
// IP별 실시간 연결 수(wsPerIP)만 차지한다(S1b 넓은 검정 1번: 열린 연결이 같은 IP의 가져오기를 막지 않게).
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
	ipKey := s.ipKey(r)
	if !s.wsPerIP.Acquire(ipKey) {
		writeRateLimited(w, 1)
		return
	}
	defer s.wsPerIP.Release(ipKey) // 연결이 닫히면(Serve 가 돌아오면) 돌려준다.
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
	releaseConcSlot(r)
	if s.beforeWSServe != nil {
		s.beforeWSServe()
	}
	id := req.dev.ID
	// stillExists: 서명 확인 뒤 ~ 목록에 넣기 전 사이에 기기가 지워졌으면(DELETE·90일 청소가 그 틈에
	// CloseDevice 를 불러 이 연결을 못 닫음) 목록에 넣은 직후 다시 확인해 4001 로 닫는다(S1b 넓은 검정 2번).
	// 지우기는 DB 커밋 뒤에 CloseDevice 를 부르므로, 목록에 넣은 뒤 DB 에 기기가 있으면 이후 삭제가 이 연결을 닫는다.
	// DB 오류면 닫지 않는다(오류 때문에 정상 연결을 끊지 않게).
	stillExists := func() bool {
		d, err := s.getDevice(context.Background(), id)
		return err != nil || d != nil
	}
	s.hub.Serve(c, id, stillExists)
}
