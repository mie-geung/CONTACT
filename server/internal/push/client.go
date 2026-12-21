package push

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"net/http"
	"time"
)

// endpoints 는 서버가 나가는 주소들이다. 코드 상수이며 설정 파일로는 바꿀 수 없다
// (시험만 newService 에 가짜 서버 주소를 넣는다). 서버가 나가는 곳은 이 세 곳(APNs 운영·개발 포함 네 주소)뿐이다.
type endpoints struct {
	apnsProd    string
	apnsSandbox string
	fcmSend     string // 뒤에 /v1/projects/<id>/messages:send
	oauth       string
	rootCAs     *x509.CertPool // nil 이면 시스템 인증서
}

var defaultEndpoints = endpoints{
	apnsProd:    "https://api.push.apple.com",
	apnsSandbox: "https://api.sandbox.push.apple.com",
	fcmSend:     "https://fcm.googleapis.com",
	oauth:       googleTokenURI,
}

// googleTokenURI 는 서비스 계정 OAuth 토큰 주소다. 서비스 계정 JSON 의 token_uri 는 이 값과 같아야 한다.
const googleTokenURI = "https://oauth2.googleapis.com/token"

// maxResponse 는 응답 본문을 읽는 최대 바이트다.
const maxResponse = 64 << 10

// errRedirect 는 리다이렉트를 따라가지 않았다는 뜻이다.
var errRedirect = errors.New("리다이렉트는 따라가지 않음")

// httpClient 는 Apple·Google 에 쓰는 HTTP 클라이언트다: TLS 1.2 이상, HTTP/2 시도, 리다이렉트 안 따라감,
// 프록시 환경 변수 무시(나가는 곳이 코드 상수뿐이게), 연결 재사용.
type httpClient struct {
	c  *http.Client
	tr *http.Transport
}

func newHTTPClient(ep endpoints) *httpClient {
	tr := &http.Transport{
		Proxy:               nil,
		DialContext:         (&net.Dialer{Timeout: 5 * time.Second, KeepAlive: 30 * time.Second}).DialContext,
		TLSClientConfig:     &tls.Config{MinVersion: tls.VersionTLS12, RootCAs: ep.rootCAs},
		ForceAttemptHTTP2:   true,
		TLSHandshakeTimeout: 5 * time.Second,
		MaxIdleConnsPerHost: DefaultWorkers,
		IdleConnTimeout:     5 * time.Minute,
	}
	return &httpClient{
		tr: tr,
		c: &http.Client{
			Transport: tr,
			Timeout:   RequestTimeout,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return errRedirect
			},
		},
	}
}

func (h *httpClient) closeIdle() { h.tr.CloseIdleConnections() }

// do 는 요청을 보내고 상태 코드와 본문(최대 64KiB)을 돌려준다. 오류면 종류 낱말(로그용)을 함께.
func (h *httpClient) do(req *http.Request) (status int, body []byte, errKind string) {
	resp, err := h.c.Do(req)
	if err != nil {
		return 0, nil, transportErrKind(req.Context(), err)
	}
	defer resp.Body.Close()
	body, err = io.ReadAll(io.LimitReader(resp.Body, maxResponse))
	if err != nil {
		return resp.StatusCode, nil, transportErrKind(req.Context(), err)
	}
	return resp.StatusCode, body, ""
}

// transportErrKind 는 연결 오류를 고정 낱말로 바꾼다(오류 문자열에는 주소가 들어 있어 찍지 않음).
func transportErrKind(ctx context.Context, err error) string {
	var ne net.Error
	switch {
	case errors.Is(err, errRedirect):
		return "redirect"
	case errors.Is(ctx.Err(), context.Canceled):
		return "canceled"
	case errors.Is(err, context.DeadlineExceeded), errors.As(err, &ne) && ne.Timeout():
		return "timeout"
	default:
		return "connect_failed"
	}
}

// result 는 보내기 결과다. kind 가 비면 성공.
type result struct {
	kind   string // 로그 종류(고정 낱말)
	status int    // HTTP 상태(0 이면 응답 없음)
	reason string // Apple reason / FCM errorCode(정해진 영문 낱말, 40자까지)
	clear  bool   // 토큰을 지워야 함
}

// cleanReason 은 응답의 이유 낱말을 영문·숫자·_ . - 만 남기고 40자로 자른다(로그 주입 막기).
func cleanReason(s string) string {
	out := make([]byte, 0, 40)
	for i := 0; i < len(s) && len(out) < 40; i++ {
		ch := s[i]
		if ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9' || ch == '_' || ch == '.' || ch == '-' {
			out = append(out, ch)
		}
	}
	return string(out)
}
