package api

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// 가짜 시계의 고정 시각. X-Contact-Now 가 이 값과 정확히 같아야 한다.
var fakeNow = time.Date(2026, 12, 21, 9, 30, 15, 123_000_000, time.UTC)

func newTestRouter() http.Handler {
	return NewRouter(Config{Clock: clock.NewFake(fakeNow)})
}

func do(t *testing.T, h http.Handler, method, target string) *http.Response {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(method, target, nil))
	return rec.Result()
}

// 모든 응답에 붙어야 하는 공통 헤더를 확인한다.
func checkCommonHeaders(t *testing.T, res *http.Response) {
	t.Helper()
	want := map[string]string{
		"X-Contact-Now":          strconv.FormatInt(fakeNow.UnixMilli(), 10),
		"Cache-Control":          "no-store",
		"X-Content-Type-Options": "nosniff",
		"Referrer-Policy":        "no-referrer",
	}
	for k, v := range want {
		if got := res.Header.Get(k); got != v {
			t.Errorf("헤더 %s = %q, want %q", k, got, v)
		}
	}
}

func readBody(t *testing.T, res *http.Response) string {
	t.Helper()
	defer res.Body.Close()
	b, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestHealthz(t *testing.T) {
	h := newTestRouter()

	t.Run("GET 200 ok", func(t *testing.T) {
		res := do(t, h, http.MethodGet, "/healthz")
		if res.StatusCode != http.StatusOK {
			t.Fatalf("상태 = %d, want 200", res.StatusCode)
		}
		if body := readBody(t, res); body != "ok" {
			t.Errorf("본문 = %q, want ok", body)
		}
		if ct := res.Header.Get("Content-Type"); ct != "text/plain; charset=utf-8" {
			t.Errorf("Content-Type = %q", ct)
		}
		checkCommonHeaders(t, res)
		if got := res.Header.Get("X-Contact-Now"); got != "1797845415123" {
			t.Errorf("X-Contact-Now = %q, want 밀리초 1797845415123", got)
		}
	})

	t.Run("HEAD 200", func(t *testing.T) {
		res := do(t, h, http.MethodHead, "/healthz")
		if res.StatusCode != http.StatusOK {
			t.Fatalf("상태 = %d, want 200", res.StatusCode)
		}
		checkCommonHeaders(t, res)
	})

	for _, m := range []string{http.MethodPost, http.MethodPut, http.MethodDelete, http.MethodPatch, http.MethodOptions} {
		t.Run(m+" 405", func(t *testing.T) {
			res := do(t, h, m, "/healthz")
			if res.StatusCode != http.StatusMethodNotAllowed {
				t.Fatalf("상태 = %d, want 405", res.StatusCode)
			}
			if got := res.Header.Get("Allow"); got != "GET, HEAD" {
				t.Errorf("Allow = %q", got)
			}
			if body := readBody(t, res); body != `{"error":"method_not_allowed"}`+"\n" {
				t.Errorf("본문 = %q", body)
			}
			checkCommonHeaders(t, res)
		})
	}

	for _, p := range []string{"/", "/nope", "/healthz/", "/v1/unknown", "/healthz/x"} {
		t.Run("404 "+p, func(t *testing.T) {
			res := do(t, h, http.MethodGet, p)
			if res.StatusCode != http.StatusNotFound {
				t.Fatalf("상태 = %d, want 404", res.StatusCode)
			}
			if body := readBody(t, res); body != `{"error":"not_found"}`+"\n" {
				t.Errorf("본문 = %q", body)
			}
			if ct := res.Header.Get("Content-Type"); ct != "application/json" {
				t.Errorf("Content-Type = %q", ct)
			}
			checkCommonHeaders(t, res)
		})
	}
}

// 시계가 움직이면 헤더 값도 따라 움직인다(고정 값이 아니라 매 요청 읽음).
func TestContactNowFollowsClock(t *testing.T) {
	fc := clock.NewFake(fakeNow)
	h := NewRouter(Config{Clock: fc})
	fc.Advance(1500 * time.Millisecond)
	res := do(t, h, http.MethodGet, "/healthz")
	want := strconv.FormatInt(fakeNow.Add(1500*time.Millisecond).UnixMilli(), 10)
	if got := res.Header.Get("X-Contact-Now"); got != want {
		t.Fatalf("X-Contact-Now = %q, want %q", got, want)
	}
}

// 처리 중 panic 이 나도 500 + 공통 헤더로 끝나고 서버는 살아 있다.
func TestRecoverPanic(t *testing.T) {
	h := commonHeaders(clock.NewFake(fakeNow), recoverPanic(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		panic("boom")
	})))
	res := do(t, h, http.MethodGet, "/x")
	if res.StatusCode != http.StatusInternalServerError {
		t.Fatalf("상태 = %d, want 500", res.StatusCode)
	}
	if body := readBody(t, res); body != `{"error":"internal"}`+"\n" {
		t.Errorf("본문 = %q", body)
	}
	checkCommonHeaders(t, res)
}

// 시계를 안 넣어도 실제 시계로 동작한다.
func TestNilClockUsesReal(t *testing.T) {
	h := NewRouter(Config{})
	before := time.Now().UnixMilli()
	res := do(t, h, http.MethodGet, "/healthz")
	got, err := strconv.ParseInt(res.Header.Get("X-Contact-Now"), 10, 64)
	if err != nil {
		t.Fatal(err)
	}
	if got < before || got > time.Now().UnixMilli() {
		t.Fatalf("X-Contact-Now = %d, 지금 시각 범위 밖", got)
	}
}

// 정리되지 않은 경로는 리디렉트(HTML 본문) 대신 404 JSON 으로 끝난다(S0 검정 2번).
func TestUncleanPathIs404JSON(t *testing.T) {
	h := newTestRouter()
	for _, target := range []string{
		"//healthz",
		"/./healthz",
		"/healthz/../healthz",
		"/x/../healthz",
		"/healthz/.",
		"/healthz//",
		"///",
	} {
		t.Run(target, func(t *testing.T) {
			res := do(t, h, http.MethodGet, target)
			if res.StatusCode != http.StatusNotFound {
				t.Fatalf("상태 = %d, want 404 (Location=%q)", res.StatusCode, res.Header.Get("Location"))
			}
			if ct := res.Header.Get("Content-Type"); ct != "application/json" {
				t.Errorf("Content-Type = %q, want application/json", ct)
			}
			if body := readBody(t, res); body != "{\"error\":\"not_found\"}\n" {
				t.Errorf("본문 = %q", body)
			}
			checkCommonHeaders(t, res)
		})
	}
}

func TestIsCleanPath(t *testing.T) {
	cases := map[string]bool{
		"/":        true,
		"/healthz": true,
		"/v1/":     true,
		"/v1/a":    true,
		"":         false,
		"healthz":  false,
		"//":       false,
		"/a//b":    false,
		"/a/./b":   false,
		"/a/../b":  false,
		"/a/..":    false,
		"/v1//":    false,
	}
	for p, want := range cases {
		if got := isCleanPath(p); got != want {
			t.Errorf("isCleanPath(%q) = %v, want %v", p, got, want)
		}
	}
}
