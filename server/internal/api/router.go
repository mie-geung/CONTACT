// Package api 는 서버의 HTTP 주소(경로)와 공통 처리를 모아 둔다.
//
// 모든 경로는 NewRouter 한 곳에서 등록한다. 지금은 /healthz 뿐이고,
// 나중에 /v1/(API, S2 이후)과 정적 웹 페이지(-web-dir, S5)를 여기에 나눠 단다.
//
// 접속 로그 미들웨어는 일부러 만들지 않는다: 서버는 누가 언제 어디서 접속했는지
// (IP·경로·시각)를 남기지 않는다는 약속이 있다(CLAUDE.md, PLAN). 요청 내용도 찍지 않는다.
package api

import (
	"encoding/json"
	"net/http"
	"path"
	"strconv"
	"strings"

	"github.com/mie-geung/contact/server/internal/clock"
)

// Config 는 라우터가 쓰는 것들이다.
type Config struct {
	// Clock 은 X-Contact-Now 헤더 값을 읽는 시계. 비어 있으면 실제 시계.
	Clock clock.Clock
}

// NewRouter 는 모든 경로를 등록한 http.Handler 를 만든다.
// 돌려주는 핸들러는 모든 응답(404·405·서버 내부 오류 포함)에 공통 헤더를 붙인다.
func NewRouter(cfg Config) http.Handler {
	clk := cfg.Clock
	if clk == nil {
		clk = clock.Real{}
	}

	mux := http.NewServeMux()

	// 살아 있는지 확인(Cloudflare Tunnel·사람이 확인용).
	mux.Handle("/healthz", allowMethods(healthHandler(), http.MethodGet, http.MethodHead))

	// 나중에 붙일 자리:
	//   mux.Handle("/v1/", …)  — 서버 API (S2 이후)
	//   mux.Handle("/", …)     — -web-dir 정적 페이지 (S5, 켰을 때만)

	// 그 밖의 모든 경로는 404.
	mux.Handle("/", http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		WriteError(w, http.StatusNotFound, "not_found")
	}))

	return commonHeaders(clk, recoverPanic(rejectUncleanPath(mux)))
}

// rejectUncleanPath 는 정리되지 않은 경로(//healthz, /./healthz, /a/../healthz 등)를
// 404 JSON 으로 끝낸다. 그대로 두면 Go ServeMux 가 HTML 본문을 담은 307 리디렉트를
// 보내는데, 서버는 HTML 을 내보내지 않고 오류는 {"error":...} 로만 준다는 약속(PROTOCOL 3.1)과 다르다.
// 끝의 "/" 하나는 허용한다(나중에 /v1/ 같은 경로를 위해).
func rejectUncleanPath(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !isCleanPath(r.URL.Path) {
			WriteError(w, http.StatusNotFound, "not_found")
			return
		}
		next.ServeHTTP(w, r)
	})
}

// isCleanPath 는 경로가 "/"로 시작하고 path.Clean 으로 정리해도 같은지 본다.
func isCleanPath(p string) bool {
	if p == "" || p[0] != '/' {
		return false
	}
	cleaned := path.Clean(p)
	if cleaned != "/" && strings.HasSuffix(p, "/") {
		cleaned += "/"
	}
	return cleaned == p
}

// commonHeaders 는 모든 응답에 붙는 헤더를 넣는다(PROTOCOL 3.1).
//   - X-Contact-Now: 서버 현재 시각(밀리초). 앱이 시계 차이를 잰다.
//   - Cache-Control: no-store — 중간 서버·브라우저가 응답을 저장하지 않게.
//   - X-Content-Type-Options: nosniff — 내용 종류를 추측하지 않게.
//   - Referrer-Policy: no-referrer — 다른 곳으로 주소가 새지 않게.
func commonHeaders(clk clock.Clock, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Contact-Now", strconv.FormatInt(clk.Now().UnixMilli(), 10))
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		next.ServeHTTP(w, r)
	})
}

// recoverPanic 은 처리 중 panic 이 나도 서버가 죽지 않고 500 을 돌려주게 한다.
// Go 기본 처리는 panic 을 상대 IP 와 함께 로그에 찍으므로, 여기서 먼저 받아
// 아무것도 찍지 않는다(요청 내용·IP 를 남기지 않는 약속).
func recoverPanic(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if v := recover(); v != nil {
				if v == http.ErrAbortHandler {
					panic(v)
				}
				WriteError(w, http.StatusInternalServerError, "internal")
			}
		}()
		next.ServeHTTP(w, r)
	})
}

// allowMethods 는 정한 방법(GET 등)만 받고 나머지는 405 로 거절한다.
func allowMethods(next http.Handler, methods ...string) http.Handler {
	allow := strings.Join(methods, ", ")
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		for _, m := range methods {
			if r.Method == m {
				next.ServeHTTP(w, r)
				return
			}
		}
		w.Header().Set("Allow", allow)
		WriteError(w, http.StatusMethodNotAllowed, "method_not_allowed")
	})
}

// WriteError 는 오류 응답 {"error":"<코드>"} 를 쓴다(PROTOCOL 3.1).
// code 는 코드 안에서 정한 고정 문자열만 넣는다(사용자 입력을 넣지 않음).
func WriteError(w http.ResponseWriter, status int, code string) {
	body, err := json.Marshal(struct {
		Error string `json:"error"`
	}{code})
	if err != nil {
		// 문자열 하나라 실패할 일이 없지만, 만약을 위해 빈 본문으로 상태만 보낸다.
		w.WriteHeader(status)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(append(body, '\n'))
}
