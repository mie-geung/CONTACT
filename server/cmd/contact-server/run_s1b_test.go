package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/strict"
)

func (c *client) wsDial(t *testing.T) (*websocket.Conn, error) {
	t.Helper()
	nonce := make([]byte, 16)
	rand.Read(nonce)
	ts := strconv.FormatInt(time.Now().UnixMilli(), 10)
	n := strict.B64uEncode(nonce)
	h := http.Header{}
	h.Set(auth.HeaderDevice, c.id)
	h.Set(auth.HeaderTs, ts)
	h.Set(auth.HeaderNonce, n)
	h.Set(auth.HeaderSig, strict.B64uEncode(ed25519.Sign(c.priv, auth.SigningBytes("GET", "/v1/ws", ts, n, nil))))
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(c.base, "http")+"/v1/ws", &websocket.DialOptions{HTTPHeader: h})
	return conn, err
}

func (c *client) send(t *testing.T, to *client, payload []byte) {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"to": to.id, "ttl": 3600, "body": strict.B64uEncode(payload)})
	req, _ := http.NewRequest("POST", c.base+"/v1/envelopes", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(auth.HeaderDelivery, strict.B64uEncode(to.token))
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != 201 {
		t.Fatalf("보내기 = %v %v", res, err)
	}
	res.Body.Close()
}

// TestWSClosedOnShutdown: 실제 서버를 멈추면 열린 실시간 연결이 닫히고(가로챈 연결도), run 이 제때 끝난다.
func TestWSClosedOnShutdown(t *testing.T) {
	addr, stop, _ := startServer(t, withData(t, "-addr", "127.0.0.1:0"), runOpts{})
	c := newClient(t, addr)
	c.register()
	conn, err := c.wsDial(t)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if _, b, err := conn.Read(ctx); err != nil || !strings.Contains(string(b), `"t":"ready"`) {
		t.Fatalf("ready = %s %v", b, err)
	}
	// 클라이언트가 계속 읽게 둔다(닫는 인사에 답하도록).
	closed := make(chan error, 1)
	go func() {
		for {
			if _, _, err := conn.Read(context.Background()); err != nil {
				closed <- err
				return
			}
		}
	}()
	start := time.Now()
	if err := stop(); err != nil {
		t.Fatalf("종료 = %v", err)
	}
	if d := time.Since(start); d > 8*time.Second {
		t.Fatalf("종료가 너무 오래 걸림: %v", d)
	}
	select {
	case err := <-closed:
		if s := websocket.CloseStatus(err); s != websocket.StatusGoingAway && s != -1 {
			t.Fatalf("닫힌 코드 = %v", s)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("실시간 연결이 닫히지 않음")
	}
}

// slowNotifier 는 배달 고루틴이 멈추라는 신호(ctx)를 받을 때까지 Notify 에서 기다리고,
// 끝날 때 로그 버퍼에 표시를 남긴다(종료 순서 확인용).
type slowNotifier struct {
	log    atomic.Pointer[syncBuffer]
	called atomic.Bool
}

func (n *slowNotifier) Notify(ctx context.Context, _ []byte, _ int64) error {
	n.called.Store(true)
	<-ctx.Done()
	time.Sleep(100 * time.Millisecond)
	n.log.Load().Write([]byte("notifier-끝남\n"))
	return ctx.Err()
}

// TestShutdownStopsDispatcherBeforeDBClose: 종료 순서 http 멈춤 → 배달 멈춤(Notify 끝남) → 청소 멈춤 → DB 닫음.
func TestShutdownStopsDispatcherBeforeDBClose(t *testing.T) {
	n := &slowNotifier{}
	args := withData(t, "-addr", "127.0.0.1:0")
	addr, stop, stderr := startServer(t, args, runOpts{notifier: n})
	n.log.Store(stderr)
	a, b := newClient(t, addr), newClient(t, addr)
	a.register()
	b.register()
	a.send(t, b, []byte("x")) // b 는 실시간 연결이 없으므로 Notify 가 불린다.
	deadline := time.Now().Add(5 * time.Second)
	for !n.called.Load() {
		if time.Now().After(deadline) {
			t.Fatal("Notify 가 불리지 않음")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if err := stop(); err != nil {
		t.Fatal(err)
	}
	logs := stderr.String()
	order := []string{"http 멈춤", "notifier-끝남", "배달 멈춤", "청소 멈춤", "checkpoint 뒤 DB 닫음"}
	last := -1
	for _, s := range order {
		i := strings.Index(logs, s)
		if i < 0 || i < last {
			t.Fatalf("종료 순서가 다름(%s):\n%s", s, logs)
		}
		last = i
	}
}

// TestBlobEndToEndAndStartupReconcile: 실제 서버로 올리기·받기, 그리고 다시 켤 때 고아 파일·tmp·파일 없는 행 정리.
func TestBlobEndToEndAndStartupReconcile(t *testing.T) {
	args := withData(t, "-addr", "127.0.0.1:0")
	blobDir := args[3]
	addr, stop, _ := startServer(t, args, runOpts{})
	bob := newClient(t, addr)
	bob.register()
	upload := func(data []byte) string {
		req, _ := http.NewRequest("POST", "http://"+addr+"/v1/blobs?to="+bob.id+"&ttl=3600", bytes.NewReader(data))
		req.Header.Set("Content-Type", "application/octet-stream")
		req.Header.Set(auth.HeaderDelivery, strict.B64uEncode(bob.token))
		res, err := http.DefaultClient.Do(req)
		if err != nil || res.StatusCode != 201 {
			t.Fatalf("올리기 = %v %v", res, err)
		}
		var out struct {
			ID string `json:"id"`
		}
		json.NewDecoder(res.Body).Decode(&out)
		res.Body.Close()
		return out.ID
	}
	keep := upload([]byte("keep-me"))
	lost := upload([]byte("file-will-vanish"))
	res := bob.signed("GET", "/v1/blobs/"+keep, nil)
	got, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != 200 || string(got) != "keep-me" {
		t.Fatalf("받기 = %d %q", res.StatusCode, got)
	}
	if err := stop(); err != nil {
		t.Fatal(err)
	}
	// 꺼진 동안: 파일 하나가 사라지고, 고아 파일·tmp 찌꺼기가 생김.
	os.Remove(filepath.Join(blobDir, lost))
	orphan := strict.B64uEncode(bytes.Repeat([]byte{7}, 16))
	os.WriteFile(filepath.Join(blobDir, orphan), []byte("orphan"), 0o600)
	os.WriteFile(filepath.Join(blobDir, "tmp", "up-1"), []byte("partial"), 0o600)

	addr2, stop2, _ := startServer(t, args, runOpts{})
	defer stop2()
	if _, err := os.Stat(filepath.Join(blobDir, orphan)); err == nil {
		t.Fatal("고아 파일이 남음")
	}
	if ents, _ := os.ReadDir(filepath.Join(blobDir, "tmp")); len(ents) != 0 {
		t.Fatal("tmp 가 남음")
	}
	bob2 := newClientWithKey(bob, addr2)
	res = bob2.signed("GET", "/v1/blobs/"+keep, nil)
	res.Body.Close()
	if res.StatusCode != 200 {
		t.Fatalf("남은 blob = %d", res.StatusCode)
	}
	res = bob2.signed("GET", "/v1/blobs/"+lost, nil)
	res.Body.Close()
	if res.StatusCode != 404 {
		t.Fatalf("파일 없는 blob = %d", res.StatusCode)
	}
}
