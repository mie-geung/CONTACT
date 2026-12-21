package api

import "net/http"

// healthHandler 는 서버가 살아 있으면 "ok" 를 돌려준다.
// HEAD 요청이면 Go 가 본문을 알아서 빼고 헤더만 보낸다.
func healthHandler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("ok"))
	})
}
