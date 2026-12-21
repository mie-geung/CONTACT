package push

import (
	"bytes"
	"context"
	"crypto/rsa"
	"encoding/json"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// FCM OAuth 값.
const (
	fcmScope = "https://www.googleapis.com/auth/firebase.messaging"
	// fcmRefreshBefore 는 접근 토큰 만료 몇 분 전에 새로 받을지다.
	fcmRefreshBefore = 5 * time.Minute
	// maxAccessToken 은 받는 접근 토큰 최대 길이다.
	maxAccessToken = 4_096
	// maxExpiresIn 은 믿는 expires_in 최댓값(초)이다(Google 은 3599 를 준다).
	maxExpiresIn = 24 * 3600
)

// fcmClient 는 Firebase Cloud Messaging HTTP v1 보내기다.
type fcmClient struct {
	email   string
	key     *rsa.PrivateKey
	project string
	clk     clock.Clock
	hc      *httpClient

	oauthURL, sendURL string

	sem chan struct{} // 접근 토큰 받기는 동시에 하나만(크기 1)

	mu      sync.Mutex
	access  string
	expires time.Time
}

// cached 는 만료 5분 전이 아닌 접근 토큰이 있으면 돌려준다.
func (f *fcmClient) cached() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.access != "" && f.clk.Now().Before(f.expires.Add(-fcmRefreshBefore)) {
		return f.access
	}
	return ""
}

// invalidate 는 쓰던 접근 토큰이 아직 그 값이면 버린다.
func (f *fcmClient) invalidate(old string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.access == old {
		f.access = ""
	}
}

// accessToken 은 접근 토큰을 돌려준다. 없거나 곧 만료면 새로 받는다(동시에 하나만 받고 나머지는 기다림).
func (f *fcmClient) accessToken(ctx context.Context) (string, result) {
	if t := f.cached(); t != "" {
		return t, result{}
	}
	select {
	case f.sem <- struct{}{}:
	case <-ctx.Done():
		return "", result{kind: "oauth_canceled"}
	}
	defer func() { <-f.sem }()
	if t := f.cached(); t != "" {
		return t, result{} // 기다리는 동안 다른 일꾼이 받았다
	}
	return f.fetch(ctx)
}

// fetch 는 서비스 계정 열쇠로 만든 JWT 를 OAuth 주소에 보내 접근 토큰을 받는다.
func (f *fcmClient) fetch(ctx context.Context) (string, result) {
	now := f.clk.Now()
	assertion, err := signRS256(f.key,
		struct {
			Alg string `json:"alg"`
			Typ string `json:"typ"`
		}{"RS256", "JWT"},
		struct {
			Iss   string `json:"iss"`
			Scope string `json:"scope"`
			Aud   string `json:"aud"`
			Iat   int64  `json:"iat"`
			Exp   int64  `json:"exp"`
		}{f.email, fcmScope, googleTokenURI, now.Unix(), now.Unix() + 3600})
	if err != nil {
		return "", result{kind: "oauth_jwt_failed"}
	}
	form := url.Values{
		"grant_type": {"urn:ietf:params:oauth:grant-type:jwt-bearer"},
		"assertion":  {assertion},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.oauthURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", result{kind: "oauth_failed"}
	}
	req.Header.Set("content-type", "application/x-www-form-urlencoded")
	status, body, ek := f.hc.do(req)
	if ek != "" {
		return "", result{kind: "oauth_" + ek}
	}
	if status != http.StatusOK {
		var e struct {
			Error string `json:"error"`
		}
		_ = json.Unmarshal(body, &e)
		return "", result{kind: "oauth_failed", status: status, reason: cleanReason(e.Error)}
	}
	var r struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int64  `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &r); err != nil || !validAccessToken(r.AccessToken) || r.ExpiresIn <= 0 {
		return "", result{kind: "oauth_bad_response", status: status}
	}
	exp := min(r.ExpiresIn, maxExpiresIn)
	f.mu.Lock()
	f.access = r.AccessToken
	// 받기 시작한 시각 기준(요청 시간만큼 일찍 만료로 본다 — 안전한 쪽).
	f.expires = now.Add(time.Duration(exp) * time.Second)
	f.mu.Unlock()
	return r.AccessToken, result{}
}

// validAccessToken 은 헤더에 넣어도 되는 모양(0x21~0x7E, 1~4,096자)인지 본다.
func validAccessToken(t string) bool {
	if len(t) == 0 || len(t) > maxAccessToken {
		return false
	}
	for i := 0; i < len(t); i++ {
		if t[i] < 0x21 || t[i] > 0x7e {
			return false
		}
	}
	return true
}

// fcmMessage 는 FCM 보내기 본문이다. notification 필드는 없다(데이터 메시지 — 앱의 네이티브 서비스가 고정 문구를 띄움).
type fcmMessage struct {
	Message struct {
		Token string `json:"token"`
		Data  struct {
			K string `json:"k"`
		} `json:"data"`
		Android struct {
			Priority    string `json:"priority"`
			TTL         string `json:"ttl"`
			CollapseKey string `json:"collapse_key"`
		} `json:"android"`
	} `json:"message"`
}

// fcmBody 는 토큰과 남은 시간(ms)으로 본문을 만든다. ttl 은 초로 올림.
func fcmBody(token string, leftMs int64) ([]byte, error) {
	var m fcmMessage
	m.Message.Token = token
	m.Message.Data.K = "n"
	m.Message.Android.Priority = "high"
	m.Message.Android.TTL = strconv.FormatInt((leftMs+999)/1000, 10) + "s"
	m.Message.Android.CollapseKey = "new"
	return json.Marshal(m)
}

// send 는 FCM 토큰 하나에 알림을 보낸다. 다시 보내기는 401(접근 토큰 만료) 때 한 번뿐.
func (f *fcmClient) send(ctx context.Context, devToken string, leftMs int64) result {
	body, err := fcmBody(devToken, leftMs)
	if err != nil {
		return result{kind: "fcm_request_failed"}
	}
	for attempt := 0; ; attempt++ {
		access, r := f.accessToken(ctx)
		if r.kind != "" {
			return r
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.sendURL, bytes.NewReader(body))
		if err != nil {
			return result{kind: "fcm_request_failed"}
		}
		req.Header.Set("authorization", "Bearer "+access)
		req.Header.Set("content-type", "application/json")
		status, resp, ek := f.hc.do(req)
		if ek != "" {
			return result{kind: "fcm_" + ek}
		}
		if status == http.StatusOK {
			return result{}
		}
		if status == http.StatusUnauthorized && attempt == 0 {
			f.invalidate(access)
			continue
		}
		code := fcmErrorCode(resp)
		// UNREGISTERED: 앱이 지워졌거나 토큰이 만료됨. SENDER_ID_MISMATCH: 이 서버의 프로젝트로는 영영 못 보냄.
		// INVALID_ARGUMENT 는 우리 요청 형식 문제일 수 있어 지우지 않는다.
		clear := code == "UNREGISTERED" || code == "SENDER_ID_MISMATCH"
		kind := "fcm_rejected"
		if clear {
			kind = "fcm_unregistered"
		}
		return result{kind: kind, status: status, reason: code, clear: clear}
	}
}

// fcmErrorCode 는 FCM 오류 응답에서 FcmError 의 errorCode 를, 없으면 error.status 를 꺼낸다.
func fcmErrorCode(body []byte) string {
	var e struct {
		Error struct {
			Status  string `json:"status"`
			Details []struct {
				Type      string `json:"@type"`
				ErrorCode string `json:"errorCode"`
			} `json:"details"`
		} `json:"error"`
	}
	if json.Unmarshal(body, &e) != nil {
		return ""
	}
	for _, d := range e.Error.Details {
		if strings.HasSuffix(d.Type, "google.firebase.fcm.v1.FcmError") && d.ErrorCode != "" {
			return cleanReason(d.ErrorCode)
		}
	}
	return cleanReason(e.Error.Status)
}
