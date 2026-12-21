package api

// -web-dir 정적 처리기(호스팅 B, S5) 시험. 실제 api.New 를 거쳐 바깥 미들웨어·경로 나누기까지 확인한다.

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/mie-geung/contact/server/internal/web"
)

// makeWebDir 는 시험용 web 폴더를 만든다: 초대 페이지, AASA, assetlinks, 그리고 API 를 가리려는 파일들.
func makeWebDir(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	files := map[string]string{
		"contact/i/index.html":                   "<!doctype html><title>i</title>",
		"contact/i/style.css":                    "body{}",
		"contact/i/invite.js":                    "export {};",
		"contact/i/image.svg":                    "<svg/>",
		"contact/i/notes.md":                     "x",
		"contact/i/.hidden.js":                   "x",
		"contact/.secret/a.html":                 "x",
		"contact/plain/a.txt":                    "x",
		".well-known/apple-app-site-association": `{"applinks":{}}`,
		".well-known/assetlinks.json":            `[]`,
		".git/config":                            "x",
		"v1/devices":                             "가짜",
		"healthz":                                "가짜",
		"index.html":                             "x",
	}
	for name, body := range files {
		p := filepath.Join(dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

func newWebEnv(t *testing.T) *env {
	t.Helper()
	wh, err := web.Open(makeWebDir(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { wh.Close() })
	return newEnv(t, func(c *Config) { c.Web = wh })
}

func get(e *env, method, target string) *http.Response {
	return e.do(httptest.NewRequest(method, target, nil))
}

func TestWebDirOffIs404(t *testing.T) {
	e := newEnv(t, nil)
	for _, p := range []string{"/contact/i/", "/contact/i/index.html", "/.well-known/assetlinks.json"} {
		res := get(e, http.MethodGet, p)
		expectError(t, res, http.StatusNotFound, "not_found")
	}
}

func TestWebDirServesInvitePageWithCSP(t *testing.T) {
	e := newWebEnv(t)
	for _, p := range []string{"/contact/i/", "/contact/i/index.html"} {
		res := get(e, http.MethodGet, p)
		if res.StatusCode != http.StatusOK {
			t.Fatalf("%s 상태 = %d", p, res.StatusCode)
		}
		if got := res.Header.Get("Content-Type"); got != "text/html; charset=utf-8" {
			t.Errorf("Content-Type = %q", got)
		}
		if got := res.Header.Get("Content-Security-Policy"); got != web.CSP {
			t.Errorf("CSP = %q", got)
		}
		checkCommonHeaders(t, res)
		if b := bodyOf(t, res); !strings.Contains(b, "<title>i</title>") {
			t.Errorf("본문 = %q", b)
		}
	}
	res := get(e, http.MethodGet, "/contact/i/invite.js")
	if res.StatusCode != 200 || res.Header.Get("Content-Type") != "text/javascript; charset=utf-8" {
		t.Errorf("js: %d %q", res.StatusCode, res.Header.Get("Content-Type"))
	}
	if res.Header.Get("Content-Security-Policy") != "" {
		t.Error("HTML 이 아닌 응답에 CSP")
	}
	res = get(e, http.MethodGet, "/contact/i/style.css")
	if res.StatusCode != 200 || res.Header.Get("Content-Type") != "text/css; charset=utf-8" {
		t.Errorf("css: %d %q", res.StatusCode, res.Header.Get("Content-Type"))
	}
}

func TestWebDirAASAJson(t *testing.T) {
	e := newWebEnv(t)
	for _, p := range []string{"/.well-known/apple-app-site-association", "/.well-known/assetlinks.json"} {
		res := get(e, http.MethodGet, p)
		if res.StatusCode != 200 {
			t.Fatalf("%s 상태 = %d", p, res.StatusCode)
		}
		if got := res.Header.Get("Content-Type"); got != "application/json" {
			t.Errorf("%s Content-Type = %q", p, got)
		}
		var v any
		if err := json.Unmarshal([]byte(bodyOf(t, res)), &v); err != nil {
			t.Errorf("%s JSON 아님: %v", p, err)
		}
		checkCommonHeaders(t, res)
	}
}

func TestWebDirOnlyContactAndWellKnown(t *testing.T) {
	e := newWebEnv(t)
	for _, p := range []string{"/", "/index.html", "/.git/config", "/contact", "/.well-known", "/v1", "/v1/nope", "/healthz/x"} {
		res := get(e, http.MethodGet, p)
		expectError(t, res, http.StatusNotFound, "not_found")
	}
}

func TestWebDirDoesNotShadowAPI(t *testing.T) {
	e := newWebEnv(t)
	// healthz 는 그대로.
	res := get(e, http.MethodGet, "/healthz")
	if res.StatusCode != 200 || bodyOf(t, res) != "ok" {
		t.Fatalf("healthz 가 바뀜: %d", res.StatusCode)
	}
	// /v1/devices 는 그대로 API(GET 은 405 JSON — 파일 "가짜" 가 아님).
	res = get(e, http.MethodGet, "/v1/devices")
	expectError(t, res, http.StatusMethodNotAllowed, "method_not_allowed")
	// 실제 등록도 된다.
	d := newDevice(t)
	e.register(d)
	// 모르는 /v1 경로는 JSON 404.
	expectError(t, get(e, http.MethodGet, "/v1/nothing"), http.StatusNotFound, "not_found")
}

func TestWebDirRejectsUncleanAndEncoded(t *testing.T) {
	e := newWebEnv(t)
	for _, p := range []string{
		"//contact/i/index.html",
		"/contact//i/index.html",
		"/contact/./i/index.html",
		"/contact/x/../i/index.html",
		"/contact/i/%2e%2e/i/index.html",
		"/contact/%2e%2e/.well-known/assetlinks.json",
		"/contact/i%2findex.html",
		"/contact/i/index%2ehtml",
		"/contact/i/index.html%00",
		"/contact/i/%69ndex.html",
	} {
		res := get(e, http.MethodGet, p)
		expectError(t, res, http.StatusNotFound, "not_found")
	}
}

func TestWebDirHiddenAndSymlink404(t *testing.T) {
	dir := makeWebDir(t)
	outside := filepath.Join(t.TempDir(), "secret.html")
	if err := os.WriteFile(outside, []byte("비밀"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "contact", "i", "out.html")); err != nil {
		t.Fatal(err)
	}
	// 폴더 안을 가리키는 링크도 마지막 항목이면 404.
	if err := os.Symlink(filepath.Join(dir, "contact", "i", "index.html"), filepath.Join(dir, "contact", "i", "in.html")); err != nil {
		t.Fatal(err)
	}
	// 바깥 폴더를 가리키는 중간 링크는 os.Root 가 막는다.
	if err := os.Symlink(filepath.Dir(outside), filepath.Join(dir, "contact", "up")); err != nil {
		t.Fatal(err)
	}
	wh, err := web.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer wh.Close()
	e := newEnv(t, func(c *Config) { c.Web = wh })
	for _, p := range []string{
		"/contact/i/out.html",
		"/contact/i/in.html",
		"/contact/up/secret.html",
		"/contact/i/.hidden.js",
		"/contact/.secret/a.html",
		"/.well-known/.x.json",
	} {
		res := get(e, http.MethodGet, p)
		expectError(t, res, http.StatusNotFound, "not_found")
	}
}

func TestWebDirNoListingNoRedirect(t *testing.T) {
	e := newWebEnv(t)
	// 폴더는 끝이 "/" 이고 index.html 이 있을 때만. 리디렉트 없이 404.
	for _, p := range []string{"/contact/i", "/contact/", "/contact/plain/", "/.well-known/"} {
		res := get(e, http.MethodGet, p)
		if res.StatusCode >= 300 && res.StatusCode < 400 {
			t.Fatalf("%s 리디렉트 %d", p, res.StatusCode)
		}
		expectError(t, res, http.StatusNotFound, "not_found")
	}
}

func TestWebDirMethods(t *testing.T) {
	e := newWebEnv(t)
	for _, m := range []string{http.MethodPost, http.MethodPut, http.MethodDelete, http.MethodOptions} {
		res := get(e, m, "/contact/i/index.html")
		expectError(t, res, http.StatusMethodNotAllowed, "method_not_allowed")
		checkCommonHeaders(t, res)
	}
	res := get(e, http.MethodHead, "/contact/i/index.html")
	if res.StatusCode != 200 || res.Header.Get("Content-Security-Policy") != web.CSP {
		t.Fatalf("HEAD: %d", res.StatusCode)
	}
	if b := bodyOf(t, res); b != "" {
		t.Errorf("HEAD 본문 %q", b)
	}
}

func TestWebDirUnknownExtension404(t *testing.T) {
	e := newWebEnv(t)
	for _, p := range []string{"/contact/i/image.svg", "/contact/i/notes.md", "/.well-known/other"} {
		expectError(t, get(e, http.MethodGet, p), http.StatusNotFound, "not_found")
	}
	if res := get(e, http.MethodGet, "/contact/plain/a.txt"); res.StatusCode != 200 {
		t.Errorf("txt 상태 %d", res.StatusCode)
	}
}

func TestWebOpenMissingDir(t *testing.T) {
	if _, err := web.Open(filepath.Join(t.TempDir(), "없음")); err == nil {
		t.Fatal("없는 폴더가 열림")
	}
	f := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(f, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := web.Open(f); err == nil {
		t.Fatal("파일이 폴더로 열림")
	}
}
