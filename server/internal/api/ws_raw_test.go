package api

import (
	"bufio"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// rawWS 는 라이브러리 없이 TCP 위에 직접 쓴 WebSocket 클라이언트다(시험용).
// 라이브러리 클라이언트는 닫기 프레임 없이 끊겨도 오류를 net.ErrClosed 로 바꿔 코드가 -1 이 될 수 있어,
// 서버가 보낸 닫는 코드(PROTOCOL 3.4)를 정확히 확인하려고 프레임을 직접 읽는다(S1b 넓은 검정 3번).
type rawWS struct {
	t  *testing.T
	nc net.Conn
	br *bufio.Reader
}

// 프레임 종류(RFC 6455 5.2).
const (
	opText   = 0x1
	opBinary = 0x2
	opClose  = 0x8
	opPing   = 0x9
	opPong   = 0xA
)

// dialRawWS 는 업그레이드한 뒤 ready 프레임까지 읽는다.
func dialRawWS(t *testing.T, ts *httptest.Server, h http.Header) *rawWS {
	t.Helper()
	c := rawUpgrade(t, ts, h)
	op, p := c.readFrame(5 * time.Second)
	if op != opText || !strings.Contains(string(p), `"t":"ready"`) {
		t.Fatalf("첫 프레임 = %d %q", op, p)
	}
	return c
}

// rawUpgrade 는 업그레이드 요청(서명 머리 h 포함)을 손으로 보내고 101 을 확인한다.
func rawUpgrade(t *testing.T, ts *httptest.Server, h http.Header) *rawWS {
	t.Helper()
	nc, err := net.DialTimeout("tcp", ts.Listener.Addr().String(), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { nc.Close() })
	key := make([]byte, 16)
	_, _ = rand.Read(key)
	var b strings.Builder
	b.WriteString("GET /v1/ws HTTP/1.1\r\nHost: " + ts.Listener.Addr().String() + "\r\n")
	b.WriteString("Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\n")
	b.WriteString("Sec-WebSocket-Key: " + base64.StdEncoding.EncodeToString(key) + "\r\n")
	for k, vs := range h {
		for _, v := range vs {
			b.WriteString(k + ": " + v + "\r\n")
		}
	}
	b.WriteString("\r\n")
	_ = nc.SetDeadline(time.Now().Add(5 * time.Second))
	if _, err := io.WriteString(nc, b.String()); err != nil {
		t.Fatal(err)
	}
	br := bufio.NewReader(nc)
	res, err := http.ReadResponse(br, nil)
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusSwitchingProtocols {
		t.Fatalf("업그레이드 = %d", res.StatusCode)
	}
	return &rawWS{t: t, nc: nc, br: br}
}

// readFrame 은 서버 프레임 하나를 읽는다(서버 프레임은 가리지(mask) 않음).
func (c *rawWS) readFrame(wait time.Duration) (byte, []byte) {
	c.t.Helper()
	_ = c.nc.SetReadDeadline(time.Now().Add(wait))
	var hdr [2]byte
	if _, err := io.ReadFull(c.br, hdr[:]); err != nil {
		c.t.Fatalf("프레임 머리 읽기: %v", err)
	}
	if hdr[0]&0x80 == 0 {
		c.t.Fatal("조각난 프레임(서버는 조각내지 않음)")
	}
	if hdr[1]&0x80 != 0 {
		c.t.Fatal("서버 프레임이 가려져(mask) 있음")
	}
	n := uint64(hdr[1] & 0x7f)
	switch n {
	case 126:
		var ext [2]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			c.t.Fatal(err)
		}
		n = uint64(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			c.t.Fatal(err)
		}
		n = binary.BigEndian.Uint64(ext[:])
	}
	if n > 1<<16 {
		c.t.Fatalf("프레임이 너무 큼: %d", n)
	}
	p := make([]byte, n)
	if _, err := io.ReadFull(c.br, p); err != nil {
		c.t.Fatal(err)
	}
	return hdr[0] & 0x0f, p
}

// writeFrame 은 클라이언트 프레임 하나를 쓴다(클라이언트 프레임은 반드시 가림).
func (c *rawWS) writeFrame(op byte, payload []byte) {
	c.t.Helper()
	_ = c.nc.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if _, err := c.nc.Write(maskedFrame(op, payload)); err != nil {
		c.t.Fatalf("프레임 쓰기: %v", err)
	}
}

// writeFrameNoFail 은 writeFrame 과 같되 실패해도 시험을 멈추지 않는다(서버가 이미 끊었을 수 있는 닫기 답).
func (c *rawWS) writeFrameNoFail(op byte, payload []byte) {
	_, _ = c.nc.Write(maskedFrame(op, payload))
}

// maskedFrame 은 가린(mask) 클라이언트 프레임 바이트를 만든다.
func maskedFrame(op byte, payload []byte) []byte {
	var b []byte
	b = append(b, 0x80|op)
	switch n := len(payload); {
	case n < 126:
		b = append(b, 0x80|byte(n))
	case n <= 0xffff:
		b = append(b, 0x80|126)
		b = binary.BigEndian.AppendUint16(b, uint16(n))
	default:
		b = append(b, 0x80|127)
		b = binary.BigEndian.AppendUint64(b, uint64(n))
	}
	mask := make([]byte, 4)
	_, _ = rand.Read(mask)
	b = append(b, mask...)
	for i, x := range payload {
		b = append(b, x^mask[i%4])
	}
	return b
}

// expectCloseCode 는 wait 안에 서버의 닫기 프레임을 받아 그 코드가 want 인지 본다.
// 그 사이의 new 알림·ping 은 건너뛴다(ping 에는 pong 으로 답함). 닫기 프레임 없이 끊기면 실패.
func (c *rawWS) expectCloseCode(want int, wait time.Duration) {
	c.t.Helper()
	deadline := time.Now().Add(wait)
	for {
		left := time.Until(deadline)
		if left <= 0 {
			c.t.Fatal("닫기 프레임이 오지 않음")
		}
		op, p := c.readFrame(left)
		switch op {
		case opText, opBinary, opPong:
			continue
		case opPing:
			c.writeFrame(opPong, p)
			continue
		case opClose:
			if len(p) < 2 {
				c.t.Fatalf("닫기 프레임에 코드가 없음(%d 바이트)", len(p))
			}
			if got := int(binary.BigEndian.Uint16(p[:2])); got != want {
				c.t.Fatalf("닫는 코드 = %d, want %d", got, want)
			}
			// 정상 앱처럼 같은 코드로 닫기 인사에 답하고 TCP 를 닫는다.
			_ = c.nc.SetWriteDeadline(time.Now().Add(time.Second))
			c.writeFrameNoFail(opClose, p[:2])
			c.nc.Close()
			return
		default:
			c.t.Fatalf("모르는 프레임 종류 %d", op)
		}
	}
}

// closePayload 는 닫기 프레임 본문(코드 2바이트)이다.
func closePayload(code int) []byte {
	return binary.BigEndian.AppendUint16(nil, uint16(code))
}
