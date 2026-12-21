package api

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/blob"
	"github.com/mie-geung/contact/server/internal/store"
)

// blobReq 는 blob 올리기 요청(배달 토큰)을 만든다.
func blobReq(to *device, token []byte, ttl int64, data []byte) *http.Request {
	uri := "/v1/blobs?to=" + to.idStr + "&ttl=" + strconv.FormatInt(ttl, 10)
	r := httptest.NewRequest("POST", uri, bytes.NewReader(data))
	r.Header.Set("Content-Type", "application/octet-stream")
	if token != nil {
		r.Header.Set(auth.HeaderDelivery, b64(token))
	}
	r.RemoteAddr = "198.51.100.7:1234"
	return r
}

type blobOut struct {
	ID        string `json:"id"`
	ExpiresAt int64  `json:"expires_at"`
}

// upload 는 blob 을 올리고 201 이 아니면 멈춘다.
func (e *env) upload(to *device, data []byte) blobOut {
	e.t.Helper()
	res := e.do(blobReq(to, to.token, 3600, data))
	if res.StatusCode != 201 {
		e.t.Fatalf("올리기 = %d %s", res.StatusCode, bodyOf(e.t, res))
	}
	var out blobOut
	decodeJSON(e.t, res, &out)
	return out
}

func (e *env) blobFiles() []string {
	e.t.Helper()
	ents, err := os.ReadDir(e.blobs.Dir())
	if err != nil {
		e.t.Fatal(err)
	}
	var out []string
	for _, x := range ents {
		if x.Name() != "tmp" {
			out = append(out, x.Name())
		}
	}
	return out
}

func TestBlobUploadDownloadDelete(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	data := randBytes(70_000)
	out := e.upload(bob, data)
	if want := fakeNow.UnixMilli() + 3600_000; out.ExpiresAt != want {
		t.Fatalf("expires_at = %d, want %d", out.ExpiresAt, want)
	}
	// 파일은 0600, 이름 = ID, tmp 는 비어 있음.
	files := e.blobFiles()
	if len(files) != 1 || files[0] != out.ID {
		t.Fatalf("파일 = %v", files)
	}
	fi, _ := os.Stat(filepath.Join(e.blobs.Dir(), out.ID))
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("파일 권한 = %o", fi.Mode().Perm())
	}
	if e.blobs.TmpCount() != 0 {
		t.Fatal("tmp 에 남음")
	}
	res := e.do(e.signedRequest(bob, "GET", "/v1/blobs/"+out.ID, nil))
	if res.StatusCode != 200 || res.Header.Get("Content-Type") != "application/octet-stream" || res.Header.Get("Content-Length") != "70000" {
		t.Fatalf("받기 = %d %v", res.StatusCode, res.Header)
	}
	got, _ := io.ReadAll(res.Body)
	if !bytes.Equal(got, data) {
		t.Fatal("내용이 다름")
	}
	if e.blobs.Used() != 70_000 {
		t.Fatalf("Used = %d", e.blobs.Used())
	}
	res = e.do(e.signedRequest(bob, "DELETE", "/v1/blobs/"+out.ID, nil))
	if res.StatusCode != 204 {
		t.Fatalf("지우기 = %d", res.StatusCode)
	}
	if len(e.blobFiles()) != 0 || e.blobs.Used() != 0 {
		t.Fatal("파일이 남음")
	}
	// 없어도 204, 받기는 404.
	if res := e.do(e.signedRequest(bob, "DELETE", "/v1/blobs/"+out.ID, nil)); res.StatusCode != 204 {
		t.Fatalf("다시 지우기 = %d", res.StatusCode)
	}
	expectError(t, e.do(e.signedRequest(bob, "GET", "/v1/blobs/"+out.ID, nil)), 404, "not_found")
}

func TestBlobOnlyRecipientCanRead(t *testing.T) {
	e := newEnv(t, nil)
	bob, eve := newDevice(t), newDevice(t)
	e.register(bob)
	e.register(eve)
	out := e.upload(bob, []byte("photo"))
	// 남의 것: 없는 것과 같은 404, 지우기는 204 지만 지워지지 않음.
	r1 := e.do(e.signedRequest(eve, "GET", "/v1/blobs/"+out.ID, nil))
	r2 := e.do(e.signedRequest(eve, "GET", "/v1/blobs/AAAAAAAAAAAAAAAAAAAAAA", nil))
	b1, b2 := bodyOf(t, r1), bodyOf(t, r2)
	if r1.StatusCode != 404 || b1 != b2 {
		t.Fatalf("남의 것 = %d %q / 없는 것 %q", r1.StatusCode, b1, b2)
	}
	if res := e.do(e.signedRequest(eve, "DELETE", "/v1/blobs/"+out.ID, nil)); res.StatusCode != 204 {
		t.Fatalf("남의 것 지우기 = %d", res.StatusCode)
	}
	if res := e.do(e.signedRequest(bob, "GET", "/v1/blobs/"+out.ID, nil)); res.StatusCode != 200 {
		t.Fatalf("남이 지운 뒤 받기 = %d", res.StatusCode)
	}
	// 만료되면 받는 사람에게도 404.
	advance(e, time.Hour)
	expectError(t, e.do(e.signedRequest(bob, "GET", "/v1/blobs/"+out.ID, nil)), 404, "not_found")
	// 서명이 없으면 401.
	expectError(t, e.do(httptest.NewRequest("GET", "/v1/blobs/"+out.ID, nil)), 401, "bad_signature")
}

func TestBlobLengthRequired(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	r := blobReq(bob, bob.token, 3600, []byte("abc"))
	r.ContentLength = -1 // chunked 처럼 길이를 모름
	expectError(t, e.do(r), 411, "length_required")
	r = blobReq(bob, bob.token, 3600, nil)
	r.ContentLength = 0
	expectError(t, e.do(r), 400, "bad_request")
	r = blobReq(bob, bob.token, 3600, []byte("abc"))
	r.ContentLength = blob.MaxSize + 1
	expectError(t, e.do(r), 413, "too_large")
	// 딱 10MiB 는 된다.
	if res := e.do(blobReq(bob, bob.token, 3600, randBytes(blob.MaxSize))); res.StatusCode != 201 {
		t.Fatalf("10MiB = %d %s", res.StatusCode, bodyOf(t, res))
	}
}

func TestBlobLengthMismatch(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	// 실제 바이트가 Content-Length 보다 적음.
	r := blobReq(bob, bob.token, 3600, []byte("abc"))
	r.ContentLength = 10
	expectError(t, e.do(r), 400, "bad_request")
	// 더 많음.
	r = blobReq(bob, bob.token, 3600, []byte("abcdefghij"))
	r.ContentLength = 3
	expectError(t, e.do(r), 400, "bad_request")
	if len(e.blobFiles()) != 0 || e.blobs.TmpCount() != 0 || e.blobs.Used() != 0 {
		t.Fatalf("남은 것: 파일 %v tmp %d used %d", e.blobFiles(), e.blobs.TmpCount(), e.blobs.Used())
	}
	_, _, blobs, _, _ := e.st.CountRows(context.Background(), bob.id)
	if blobs != 0 {
		t.Fatal("행이 남음")
	}
}

// failingReader 는 몇 바이트 뒤 끊긴다(올리던 중 연결이 끊김).
type failingReader struct{ n int }

func (f *failingReader) Read(p []byte) (int, error) {
	if f.n <= 0 {
		return 0, io.ErrUnexpectedEOF
	}
	k := min(len(p), f.n)
	f.n -= k
	return k, nil
}

func TestBlobTempFilesCleanedOnFailure(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	r := blobReq(bob, bob.token, 3600, nil)
	r.Body = io.NopCloser(&failingReader{n: 5000})
	r.ContentLength = 100_000
	expectError(t, e.do(r), 400, "bad_request")
	if e.blobs.TmpCount() != 0 || len(e.blobFiles()) != 0 {
		t.Fatal("임시 파일이 남음")
	}
	// 예약도 풀렸다: 한도 끝까지 다시 올릴 수 있다.
	if e.blobs.Used() != 0 {
		t.Fatalf("예약이 남음: %d", e.blobs.Used())
	}
}

func TestBlobQuota(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.MaxBlobPerRecipient = 25_000 })
	bob, carol := newDevice(t), newDevice(t)
	e.register(bob)
	e.register(carol)
	e.upload(bob, randBytes(10_000))
	e.upload(bob, randBytes(10_000))
	expectError(t, e.do(blobReq(bob, bob.token, 3600, randBytes(10_000))), 507, "mailbox_full")
	// 다른 받는 사람은 상관없음.
	e.upload(carol, randBytes(10_000))
	// 만료된 것은 세지 않는다.
	advance(e, time.Hour)
	e.upload(bob, randBytes(10_000))
}

func TestBlobConcurrentQuota(t *testing.T) {
	// 받는 사람 한도 50,000 에 10,000 짜리 20개를 동시에: 성공은 5개 이하.
	e := newEnv(t, func(c *Config) {
		c.MaxBlobPerRecipient = 50_000
		c.Limits.Blob.Count = 1000
		c.Limits.Blob.Window = time.Minute
	})
	bob := newDevice(t)
	e.register(bob)
	var wg sync.WaitGroup
	var mu sync.Mutex
	codes := map[int]int{}
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			res := e.do(blobReq(bob, bob.token, 3600, randBytes(10_000)))
			mu.Lock()
			codes[res.StatusCode]++
			mu.Unlock()
		}()
	}
	wg.Wait()
	if codes[201] != 5 || codes[507] != 15 {
		t.Fatalf("결과 = %v", codes)
	}
	n, _ := e.st.BlobBytesFor(context.Background(), bob.id, fakeNow.UnixMilli())
	if n != 50_000 {
		t.Fatalf("합계 = %d", n)
	}
}

func TestBlobIDPathTraversal(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	e.upload(bob, []byte("x"))
	// 바깥 파일 하나를 만들어 둔다(읽히면 안 됨).
	os.WriteFile(filepath.Join(filepath.Dir(e.blobs.Dir()), "secret"), []byte("s"), 0o600)
	for _, p := range []string{
		"/v1/blobs/..%2fsecret",
		"/v1/blobs/%2e%2e",
		"/v1/blobs/tmp",
		"/v1/blobs/AAAAAAAAAAAAAAAAAAAAAA%2f",
		"/v1/blobs/AAAAAAAAAAAAAAAAAAAAA",  // 21글자
		"/v1/blobs/AAAAAAAAAAAAAAAAAAAAAB", // 정규형 아님(남는 비트)
		"/v1/blobs/" + "AAAAAAAAAAAAAAAAAAAAA.",
	} {
		res := e.do(e.signedRequest(bob, "GET", p, nil))
		if res.StatusCode != 404 {
			t.Errorf("%s = %d", p, res.StatusCode)
		}
		res = e.do(e.signedRequest(bob, "DELETE", p, nil))
		if res.StatusCode != 204 && res.StatusCode != 404 {
			t.Errorf("DELETE %s = %d", p, res.StatusCode)
		}
	}
	if len(e.blobFiles()) != 1 {
		t.Fatal("파일이 지워짐")
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(e.blobs.Dir()), "secret")); err != nil {
		t.Fatal("바깥 파일이 지워짐")
	}
}

// TestBlobErrorOrder 는 PROTOCOL 3.6 의 올리기 오류 순서를 본다.
func TestBlobErrorOrder(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.MaxBlobPerRecipient = 100
		c.DiskLimitBytes = 1 << 40
	})
	bob := newDevice(t)
	e.register(bob)
	bad := blobReq(bob, bob.token, 3600, []byte("abc"))
	bad.Header.Set("Content-Type", "application/json")
	// 415 가 길이보다 먼저.
	bad.ContentLength = -1
	expectError(t, e.do(bad), 415, "unsupported_media_type")
	for _, ct := range []string{"application/octet-stream; charset=utf-8", "text/plain", ""} {
		r := blobReq(bob, bob.token, 3600, []byte("abc"))
		r.Header.Set("Content-Type", ct)
		expectError(t, e.do(r), 415, "unsupported_media_type")
	}
	// 대소문자는 상관없음.
	r := blobReq(bob, bob.token, 3600, []byte("abc"))
	r.Header.Set("Content-Type", "Application/Octet-Stream")
	if res := e.do(r); res.StatusCode != 201 {
		t.Fatalf("대소문자 = %d", res.StatusCode)
	}
	// 길이(411)가 쿼리(400)보다 먼저.
	r = blobReq(bob, bob.token, 3600, []byte("abc"))
	r.URL.RawQuery = "to=x"
	r.ContentLength = -1
	expectError(t, e.do(r), 411, "length_required")
	// 쿼리: ttl 이 허용 값이 아님 / 모르는 이름 / to 가 b64u 아님 / 토큰 헤더 형식.
	for _, q := range []string{"to=" + bob.idStr + "&ttl=60", "to=" + bob.idStr + "&ttl=3600&x=1", "to=abc&ttl=3600", "ttl=3600"} {
		r := blobReq(bob, bob.token, 3600, []byte("abc"))
		r.URL.RawQuery = q
		r.RequestURI = "/v1/blobs?" + q
		expectError(t, e.do(r), 400, "bad_request")
	}
	r = blobReq(bob, nil, 3600, []byte("abc"))
	r.Header.Set(auth.HeaderDelivery, "short")
	expectError(t, e.do(r), 400, "bad_request")
	// 틀린 토큰 404(없는 기기와 같은 본문).
	wrong := blobReq(bob, randBytes(32), 3600, []byte("abc"))
	nobody := newDevice(t)
	unknown := blobReq(nobody, nobody.token, 3600, []byte("abc"))
	b1, b2 := bodyOf(t, e.do(wrong)), bodyOf(t, e.do(unknown))
	if b1 != b2 || b1 != "{\"error\":\"unknown_recipient\"}\n" {
		t.Fatalf("틀린 토큰 %q / 없는 기기 %q", b1, b2)
	}
	// 받는 사람 한도(507)는 토큰이 맞을 때만.
	expectError(t, e.do(blobReq(bob, bob.token, 3600, randBytes(98))), 507, "mailbox_full")
	expectError(t, e.do(blobReq(bob, randBytes(32), 3600, randBytes(98))), 404, "unknown_recipient")
}

func TestBlobByteLimitPerIP(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.BlobBytesIP.Count = 30_000
		c.Limits.BlobBytesIP.Window = time.Hour
		c.Limits.Blob.Count = 1000
		c.Limits.Blob.Window = time.Minute
	})
	bob := newDevice(t)
	e.register(bob)
	e.upload(bob, randBytes(20_000))
	// 남은 몫은 10,000: Content-Length 로 미리 세므로 본문을 읽기 전에 429. 토큰이 틀려도 센다.
	res := e.do(blobReq(bob, randBytes(32), 3600, randBytes(9_000)))
	expectError(t, res, 404, "unknown_recipient")
	res = e.do(blobReq(bob, bob.token, 3600, randBytes(2_000)))
	if res.StatusCode != 429 || retryAfter(t, res) < 1 {
		t.Fatalf("IP 바이트 한도 = %d", res.StatusCode)
	}
	// 다른 IP 는 상관없다.
	r := blobReq(bob, bob.token, 3600, randBytes(2_000))
	r.RemoteAddr = "203.0.113.9:1"
	if res := e.do(r); res.StatusCode != 201 {
		t.Fatalf("다른 IP = %d", res.StatusCode)
	}
	// 시간이 지나면 다시 찬다.
	advance(e, time.Hour)
	e.upload(bob, randBytes(20_000))
}

func TestBlobByteLimitIPv6Group48(t *testing.T) {
	e := newEnv(t, func(c *Config) {
		c.Limits.BlobBytesIP48.Count = 30_000
		c.Limits.BlobBytesIP48.Window = time.Hour
	})
	bob := newDevice(t)
	e.register(bob)
	for i, want := range []int{201, 201, 201, 429} {
		r := blobReq(bob, bob.token, 3600, randBytes(10_000))
		r.RemoteAddr = "[2001:db8:1:" + strconv.Itoa(i+1) + "::1]:1" // 같은 /48, 다른 /64
		if res := e.do(r); res.StatusCode != want {
			t.Fatalf("%d번째 = %d, want %d", i, res.StatusCode, want)
		}
	}
}

func TestBlobIPCountLimit(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.Limits.Blob.Count = 2; c.Limits.Blob.Window = 10 * time.Minute })
	bob := newDevice(t)
	e.register(bob)
	e.upload(bob, []byte("1"))
	e.upload(bob, []byte("2"))
	// 횟수 제한은 맨 앞(415 보다도 먼저).
	r := blobReq(bob, bob.token, 3600, []byte("3"))
	r.Header.Set("Content-Type", "text/plain")
	res := e.do(r)
	if res.StatusCode != 429 {
		t.Fatalf("세 번째 = %d", res.StatusCode)
	}
}

func TestBlobRecipientLimitShared(t *testing.T) {
	// 받는 사람 한도는 봉투와 같은 버킷을 쓴다.
	e := newEnv(t, func(c *Config) { c.Limits.EnvelopeRecipient.Count = 2; c.Limits.EnvelopeRecipient.Window = time.Hour })
	bob := newDevice(t)
	e.register(bob)
	if res := e.send(bob, 3600, []byte("a")); res.StatusCode != 201 {
		t.Fatal(res.StatusCode)
	}
	e.upload(bob, []byte("b"))
	expectError(t, e.do(blobReq(bob, bob.token, 3600, []byte("c"))), 429, "rate_limited")
	expectError(t, e.send(bob, 3600, []byte("d")), 429, "rate_limited")
}

func TestDiskLimitCountsBlobs(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	e.upload(bob, randBytes(90_000))
	e.upload(bob, randBytes(90_000))
	used, err := e.st.UsedBytes(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	// 디스크 한도를 지금 쓰는 양(DB + WAL + blob 180,000)에 딱 맞춘 서버(같은 DB·같은 blob 폴더).
	e2 := newEnvShared(t, e, func(c *Config) { c.DiskLimitBytes = used + e.blobs.Used() })
	expectError(t, e2.do(blobReq(bob, bob.token, 3600, randBytes(10))), 507, "server_full")
	// 봉투 보내기도 blob 합계를 센다(blob 을 세지 않으면 DB 만으로는 한참 남음).
	expectError(t, e2.send(bob, 3600, []byte("x")), 507, "server_full")
	// blob 을 지우면 다시 보낼 수 있다(합계가 줄어듦).
	for _, f := range e2.blobFiles() {
		e2.do(e2.signedRequest(bob, "DELETE", "/v1/blobs/"+f, nil))
	}
	if res := e2.send(bob, 3600, []byte("x")); res.StatusCode != 201 {
		t.Fatalf("지운 뒤 보내기 = %d %s", res.StatusCode, bodyOf(t, res))
	}
}

// newEnvShared 는 e 의 DB·blob 폴더를 같이 쓰는 새 서버를 만든다(설정만 바꿔 보려고).
func newEnvShared(t *testing.T, e *env, mutate func(*Config)) *env {
	t.Helper()
	e2 := &env{t: t, st: e.st, clk: e.clk, logs: &syncBuf{}, blobs: e.blobs}
	cfg := Config{Clock: e.clk, Store: e.st, Blobs: e.blobs}
	if mutate != nil {
		mutate(&cfg)
	}
	e2.srv = New(cfg)
	t.Cleanup(func() {
		e2.srv.CloseRealtime()
		e2.srv.StopDispatcher()
	})
	return e2
}

// TestBlobSlowUploadNotCutAt30s 는 http.Server 의 ReadTimeout 보다 오래 걸리는 올리기·받기가
// 끊기지 않는지 본다(경로별 기한 5분). 시간을 줄여서: 서버 기한 300ms, 올리기 1초 이상.
func TestBlobSlowUploadNotCutAt30s(t *testing.T) {
	e := newEnv(t, func(c *Config) { c.BlobIOTimeout = 10 * time.Second })
	bob := newDevice(t)
	e.register(bob)
	ts := httptest.NewUnstartedServer(e.srv)
	ts.Config.ReadTimeout = 300 * time.Millisecond
	ts.Config.WriteTimeout = 300 * time.Millisecond
	ts.Start()
	defer ts.Close()

	data := randBytes(20_000)
	pr, pw := io.Pipe()
	go func() {
		// 5번에 나눠 0.25초씩 쉬며 보낸다(합계 1.25초 > ReadTimeout).
		for i := 0; i < 5; i++ {
			time.Sleep(250 * time.Millisecond)
			pw.Write(data[i*4000 : (i+1)*4000])
		}
		pw.Close()
	}()
	req, _ := http.NewRequest("POST", ts.URL+"/v1/blobs?to="+bob.idStr+"&ttl=3600", pr)
	req.ContentLength = int64(len(data))
	req.Header.Set("Content-Type", "application/octet-stream")
	req.Header.Set(auth.HeaderDelivery, b64(bob.token))
	res, err := ts.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != 201 {
		t.Fatalf("느린 올리기 = %d %s", res.StatusCode, bodyOf(t, res))
	}
	var out blobOut
	decodeJSON(t, res, &out)

	// 받기도 천천히 읽는다.
	sreq := e.signedRequest(bob, "GET", "/v1/blobs/"+out.ID, nil)
	greq, _ := http.NewRequest("GET", ts.URL+"/v1/blobs/"+out.ID, nil)
	greq.Header = sreq.Header
	gres, err := ts.Client().Do(greq)
	if err != nil {
		t.Fatal(err)
	}
	defer gres.Body.Close()
	time.Sleep(time.Second)
	got, err := io.ReadAll(gres.Body)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("느린 받기: %v (%d 바이트)", err, len(got))
	}
}

func TestCleanupDeletesExpiredBlobsInvites(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	short := e.upload(bob, []byte("short"))
	res := e.do(blobReq(bob, bob.token, 86400, []byte("long")))
	var long blobOut
	decodeJSON(t, res, &long)
	e.createInvite(bob, b64(randBytes(16)))

	c := &store.Cleaner{Store: e.st, Clock: e.clk, OnDeviceDeleted: e.srv.DeviceDeleted, OnBlobsDeleted: e.blobs.Remove}
	advance(e, time.Hour)
	r, err := c.CleanupOnce(context.Background(), e.clk.Now())
	if err != nil || r.Blobs != 1 || r.Invites != 0 {
		t.Fatalf("1시간 뒤 = %+v %v", r, err)
	}
	files := e.blobFiles()
	if len(files) != 1 || files[0] != long.ID {
		t.Fatalf("파일 = %v (짧은 것 %s)", files, short.ID)
	}
	advance(e, 23*time.Hour)
	r, err = c.CleanupOnce(context.Background(), e.clk.Now())
	if err != nil || r.Blobs != 1 || r.Invites != 1 {
		t.Fatalf("24시간 뒤 = %+v %v", r, err)
	}
	if len(e.blobFiles()) != 0 || e.blobs.Used() != 0 {
		t.Fatal("파일이 남음")
	}
	_, _, nb, ni, _ := e.st.CountRows(context.Background(), bob.id)
	if nb != 0 || ni != 0 {
		t.Fatalf("행이 남음: blobs %d invites %d", nb, ni)
	}
}

func TestDeleteDeviceRemovesBlobFiles(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	e.upload(bob, randBytes(1000))
	e.upload(bob, randBytes(1000))
	if res := e.do(e.signedRequest(bob, "DELETE", "/v1/devices/me", nil)); res.StatusCode != 204 {
		t.Fatal(res.StatusCode)
	}
	if len(e.blobFiles()) != 0 || e.blobs.Used() != 0 {
		t.Fatalf("파일이 남음: %v", e.blobFiles())
	}
}

// TestBlobUploadRacesDeviceDelete: 행을 저장하기 전에 기기가 지워지면 파일을 지우고 404.
func TestBlobUploadRacesDeviceDelete(t *testing.T) {
	e := newEnv(t, nil)
	bob := newDevice(t)
	e.register(bob)
	pr, pw := io.Pipe()
	r := blobReq(bob, bob.token, 3600, nil)
	r.Body = pr
	r.ContentLength = 10
	done := make(chan *http.Response, 1)
	go func() { done <- e.do(r) }()
	pw.Write([]byte("12345"))
	// 올리는 중에 기기를 지운다.
	if _, _, err := e.st.DeleteDevice(context.Background(), bob.id); err != nil {
		t.Fatal(err)
	}
	pw.Write([]byte("67890"))
	pw.Close()
	expectError(t, <-done, 404, "unknown_recipient")
	if len(e.blobFiles()) != 0 || e.blobs.TmpCount() != 0 || e.blobs.Used() != 0 {
		t.Fatal("파일이 남음")
	}
}

func (e *env) createInvite(d *device, id string) *http.Response {
	body, _ := json.Marshal(map[string]string{"id": id})
	return e.do(e.signedRequest(d, "POST", "/v1/invites", body))
}
