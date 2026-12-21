package push

import (
	"bytes"
	"context"
	"crypto/rsa"
	"encoding/json"
	"errors"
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
	// fcmAccessMinAge 는 FCM 401 때 접근 토큰을 버리고 다시 받아도 되는 최소 나이다.
	// 갓 받은 토큰이 401 이면 다시 받아도 소용없으므로(권한·프로젝트 문제) 다시 보내지 않고 쉰다.
	fcmAccessMinAge = time.Minute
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
	got     time.Time // access 를 받기 시작한 시각
	expires time.Time

	pause authPause // OAuth 실패·FCM 인증 오류가 이어질 때 쉬기(pause.go)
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

// refreshAfter401 은 401 을 받은 접근 토큰(old)으로 다시 보내도 되는지 정한다.
// 다른 일꾼이 이미 바꿨으면 그 새 것으로 한 번 다시(true). old 를 받은 지 1분이 넘었거나 시계가 거꾸로 갔으면
// 버리고 새로 받아 다시(true). 1분이 안 됐으면 다시 받지 않는다(false).
func (f *fcmClient) refreshAfter401(old string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.access != old {
		return true
	}
	now := f.clk.Now()
	if now.Before(f.got) || now.Sub(f.got) >= fcmAccessMinAge {
		f.access = ""
		return true
	}
	return false
}

// accessToken 은 접근 토큰을 돌려준다. 없거나 곧 만료면 새로 받는다(동시에 하나만 받고 나머지는 기다림).
// 인증 쉬는 중이면 받지 않고 fcm_auth_paused. 받기가 실패하면(취소 말고) 쉬기를 시작한다 — 실패를 기억해
// 알림마다 Google OAuth 를 다시 부르지 않게.
func (f *fcmClient) accessToken(ctx context.Context) (string, result) {
	if f.pause.active(f.clk.Now()) {
		return "", result{kind: "fcm_auth_paused"}
	}
	if t := f.cached(); t != "" {
		return t, result{}
	}
	select {
	case f.sem <- struct{}{}:
	case <-ctx.Done():
		return "", result{kind: "oauth_canceled"}
	}
	defer func() { <-f.sem }()
	if f.pause.active(f.clk.Now()) {
		return "", result{kind: "fcm_auth_paused"} // 기다리는 동안 다른 일꾼이 실패했다
	}
	if t := f.cached(); t != "" {
		return t, result{} // 기다리는 동안 다른 일꾼이 받았다
	}
	t, r := f.fetch(ctx)
	if r.kind != "" && !errors.Is(ctx.Err(), context.Canceled) {
		f.pause.fail(f.clk.Now())
	}
	return t, r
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
	f.got = now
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

// send 는 FCM 토큰 하나에 알림을 보낸다. 다시 보내기는 401(접근 토큰 만료) 때 한 번뿐이고,
// 그것도 접근 토큰을 받은 지 1분이 넘었을 때만. 401 이 이어지면 잠시 쉰다(pause.go).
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
			f.pause.ok()
			return result{}
		}
		code := fcmErrorCode(resp)
		if status == http.StatusUnauthorized {
			if attempt == 0 && f.refreshAfter401(access) {
				continue
			}
			f.pause.fail(f.clk.Now())
			return result{kind: "fcm_rejected", status: status, reason: code}
		}
		// UNREGISTERED(404): 앱이 지워졌거나 토큰이 만료됨. SENDER_ID_MISMATCH(403): 이 서버의 프로젝트로는 영영 못 보냄.
		// 이유 낱말과 HTTP 상태가 둘 다 맞을 때만 지운다(Google 고장·중간 장비의 이상한 응답으로 멀쩡한 토큰을 지우지 않게).
		// INVALID_ARGUMENT 는 우리 요청 형식 문제일 수 있어 지우지 않는다.
		clear := status == http.StatusNotFound && code == "UNREGISTERED" ||
			status == http.StatusForbidden && code == "SENDER_ID_MISMATCH"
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
