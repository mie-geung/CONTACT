// Package web 은 서버가 `web/` 폴더(초대 웹 페이지·앱 링크 확인 파일)를 직접 내주는 정적 처리기다
// (호스팅 B, 플래그 -web-dir, S5).
//
// 지키는 것(docs/stages/S0.md "웹 페이지 호스팅", S5.md):
//   - `/contact/` 와 `/.well-known/` 로 시작하는 경로만 파일을 찾는다. 그 밖은 api 쪽이 JSON 404 로 끝낸다
//     ([Handles] 로 판단). 그래서 web 폴더에 `v1/…`·`healthz` 파일이 있어도 API 를 가리지 못한다.
//   - GET·HEAD 만. 폴더 목록 없음(폴더는 끝이 "/" 이고 index.html 이 있을 때만), 리디렉트 없음.
//   - os.Root 로 열어 폴더 밖으로 나갈 수 없고, 마지막 항목이 심볼릭 링크면 404.
//   - 이름이 "." 으로 시작하는 경로 조각은 404(첫 조각 `.well-known` 만 예외). 퍼센트 인코딩(`%2e`·`%2f`·`%00`
//     등)이 들어간 요청은 모두 404 — 파일 이름에 인코딩이 필요한 글자는 쓰지 않는다.
//   - 확장자 허용 목록과 Content-Type 을 직접 정한다(.svg 는 스크립트를 품을 수 있어 받지 않음).
//   - HTML 에는 CSP 헤더. 다른 공통 헤더(no-store·nosniff·no-referrer)는 api 의 commonHeaders 가 붙인다.
//   - 접속 로그 없음. 파일 읽기 오류의 내용·경로를 로그에 찍지 않는다(이 패키지는 로그를 쓰지 않는다).
package web

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path"
	"strconv"
	"strings"
)

// CSP 는 HTML 응답에 붙이는 Content-Security-Policy 다(S0 규칙 문자열 그대로).
const CSP = "default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

// MaxFileBytes 는 내줄 파일 하나의 최대 크기다(실수로 큰 파일을 둔 경우 메모리·대역폭을 지키려고, 제안).
const MaxFileBytes = 1 << 20

// aasaPath 는 확장자가 없지만 JSON 으로 내주는 유일한 파일이다(iOS 앱 링크 확인).
const aasaPath = "/.well-known/apple-app-site-association"

// contentTypes 는 내줄 수 있는 확장자와 Content-Type 이다. 이 밖의 확장자는 404.
var contentTypes = map[string]string{
	".html": "text/html; charset=utf-8",
	".css":  "text/css; charset=utf-8",
	".js":   "text/javascript; charset=utf-8",
	".json": "application/json",
	".png":  "image/png",
	".ico":  "image/x-icon",
	".txt":  "text/plain; charset=utf-8",
}

// Handles 는 정적 처리기가 맡는 경로인지 본다(`/contact/…`, `/.well-known/…`).
func Handles(p string) bool {
	return strings.HasPrefix(p, "/contact/") || strings.HasPrefix(p, "/.well-known/")
}

// Handler 는 web 폴더를 내주는 http.Handler 다.
type Handler struct {
	root *os.Root
}

// ErrNotDir 은 -web-dir 이 없거나 폴더가 아니라는 뜻이다.
var ErrNotDir = errors.New("web 폴더가 없거나 폴더가 아닙니다")

// Open 은 dir 을 연다. 없거나 폴더가 아니면 ErrNotDir.
func Open(dir string) (*Handler, error) {
	fi, err := os.Stat(dir)
	if err != nil || !fi.IsDir() {
		return nil, ErrNotDir
	}
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrNotDir, err)
	}
	return &Handler{root: root}, nil
}

// Close 는 폴더를 닫는다.
func (h *Handler) Close() error { return h.root.Close() }

// writeError 는 api 와 같은 모양의 JSON 오류를 쓴다({"error":"<코드>"}).
func writeError(w http.ResponseWriter, status int, code string) {
	body, _ := json.Marshal(map[string]string{"error": code})
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(append(body, '\n'))
}

func notFound(w http.ResponseWriter) { writeError(w, http.StatusNotFound, "not_found") }

// fileName 은 요청 경로를 web 폴더 안의 상대 이름으로 바꾼다. 받을 수 없는 경로면 "", false.
func fileName(r *http.Request) (string, bool) {
	p := r.URL.Path
	if !Handles(p) {
		return "", false
	}
	// 퍼센트 인코딩이 하나라도 있으면 거절(요청 줄 원문 기준). `%2f` 처럼 풀면 "/" 가 되는 것,
	// `%2e%2e`, `%00` 을 모두 여기서 막는다.
	if r.URL.RawPath != "" || strings.Contains(r.URL.EscapedPath(), "%") || strings.Contains(r.RequestURI, "%") {
		return "", false
	}
	if path.Clean(p) != p && path.Clean(p)+"/" != p {
		return "", false
	}
	rel := strings.TrimPrefix(p, "/")
	if strings.HasSuffix(rel, "/") {
		rel += "index.html"
	}
	parts := strings.Split(rel, "/")
	for i, part := range parts {
		if part == "" || part == "." || part == ".." {
			return "", false
		}
		if strings.HasPrefix(part, ".") && !(i == 0 && part == ".well-known") {
			return "", false
		}
		for _, c := range part {
			ok := c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '.' || c == '-' || c == '_'
			if !ok {
				return "", false
			}
		}
	}
	return rel, true
}

// typeOf 는 내줄 Content-Type 이다. 허용하지 않는 파일이면 "".
func typeOf(urlPath, rel string) string {
	if urlPath == aasaPath {
		return "application/json"
	}
	return contentTypes[path.Ext(rel)]
}

// ServeHTTP 는 파일 하나를 내준다.
func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		writeError(w, http.StatusMethodNotAllowed, "method_not_allowed")
		return
	}
	rel, ok := fileName(r)
	if !ok {
		notFound(w)
		return
	}
	ctype := typeOf(r.URL.Path, rel)
	if ctype == "" {
		notFound(w)
		return
	}
	// 마지막 항목이 심볼릭 링크·폴더·특수 파일이면 404(Lstat 은 링크를 따라가지 않는다).
	fi, err := h.root.Lstat(rel)
	if err != nil || !fi.Mode().IsRegular() || fi.Size() > MaxFileBytes {
		notFound(w)
		return
	}
	f, err := h.root.Open(rel)
	if err != nil {
		notFound(w)
		return
	}
	defer f.Close()
	// 연 뒤에도 같은 보통 파일인지 다시 본다(Lstat 과 Open 사이에 바뀌었을 때).
	fi2, err := f.Stat()
	if err != nil || !fi2.Mode().IsRegular() || !os.SameFile(fi, fi2) || fi2.Size() > MaxFileBytes {
		notFound(w)
		return
	}
	body, err := io.ReadAll(io.LimitReader(f, MaxFileBytes+1))
	if err != nil || int64(len(body)) > MaxFileBytes {
		// 내용·경로는 남기지 않는다.
		writeError(w, http.StatusInternalServerError, "internal")
		return
	}
	hd := w.Header()
	hd.Set("Content-Type", ctype)
	hd.Set("Content-Length", strconv.Itoa(len(body)))
	if strings.HasPrefix(ctype, "text/html") {
		hd.Set("Content-Security-Policy", CSP)
	}
	w.WriteHeader(http.StatusOK)
	if r.Method == http.MethodHead {
		return
	}
	_, _ = w.Write(body)
}
