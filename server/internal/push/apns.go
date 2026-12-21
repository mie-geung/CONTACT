package push

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"encoding/json"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// apnsBody 는 APNs 본문 그대로의 바이트다(PROTOCOL 3.5). 앱의 Localizable.strings 가 "NEW_MESSAGE" 를 고정 문구로 바꾼다.
const apnsBody = `{"aps":{"alert":{"loc-key":"NEW_MESSAGE"},"sound":"default"}}`

// apnsJWTLife 는 APNs 인증 JWT 를 새로 만드는 간격이다.
// Apple: 20분보다 자주 바꾸지 말고, 60분이 지나면 403 ExpiredProviderToken.
const apnsJWTLife = 50 * time.Minute

// apnsClient 는 Apple Push(HTTP/2, 토큰 인증) 보내기다.
type apnsClient struct {
	key    *ecdsa.PrivateKey
	keyID  string
	teamID string
	topic  string
	clk    clock.Clock
	hc     *httpClient

	prodURL, sandboxURL string

	// 여러 일꾼이 함께 쓰는 JWT. 잠금으로 하나만 만든다.
	mu    sync.Mutex
	jwt   string
	jwtAt time.Time
}

// token 은 지금 쓸 JWT 를 돌려준다(없거나 50분 지났거나 시계가 거꾸로 갔으면 새로).
func (a *apnsClient) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := a.clk.Now()
	if a.jwt != "" && !now.Before(a.jwtAt) && now.Sub(a.jwtAt) < apnsJWTLife {
		return a.jwt, nil
	}
	t, err := signES256(a.key,
		struct {
			Alg string `json:"alg"`
			Kid string `json:"kid"`
		}{"ES256", a.keyID},
		struct {
			Iss string `json:"iss"`
			Iat int64  `json:"iat"`
		}{a.teamID, now.Unix()})
	if err != nil {
		return "", err
	}
	a.jwt, a.jwtAt = t, now
	return t, nil
}

// invalidate 는 쓰던 JWT 가 아직 그 값이면 버린다(다른 일꾼이 이미 새로 만들었으면 그대로).
func (a *apnsClient) invalidate(old string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.jwt == old {
		a.jwt = ""
	}
}

// send 는 기기 토큰 하나에 알림을 보낸다. 다시 보내기는 인증 JWT 만료(403) 때 한 번뿐.
func (a *apnsClient) send(ctx context.Context, sandbox bool, devToken string, expiresAtMs int64) result {
	base := a.prodURL
	if sandbox {
		base = a.sandboxURL
	}
	for attempt := 0; ; attempt++ {
		jwt, err := a.token()
		if err != nil {
			return result{kind: "apns_jwt_failed"}
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/3/device/"+devToken, bytes.NewReader([]byte(apnsBody)))
		if err != nil {
			return result{kind: "apns_request_failed"}
		}
		req.Header.Set("authorization", "bearer "+jwt)
		req.Header.Set("apns-topic", a.topic)
		req.Header.Set("apns-push-type", "alert")
		req.Header.Set("apns-priority", "10")
		req.Header.Set("apns-collapse-id", "new")
		// 봉투 만료(ms)를 초로 내림: 그 뒤에는 Apple 이 알림을 버린다.
		req.Header.Set("apns-expiration", strconv.FormatInt(expiresAtMs/1000, 10))
		req.Header.Set("content-type", "application/json")
		status, body, ek := a.hc.do(req)
		if ek != "" {
			return result{kind: "apns_" + ek}
		}
		if status == http.StatusOK {
			return result{}
		}
		var r struct {
			Reason string `json:"reason"`
		}
		_ = json.Unmarshal(body, &r)
		reason := cleanReason(r.Reason)
		if status == http.StatusForbidden && (reason == "ExpiredProviderToken" || reason == "InvalidProviderToken") && attempt == 0 {
			a.invalidate(jwt)
			continue
		}
		clear := status == http.StatusGone ||
			status == http.StatusBadRequest && (reason == "BadDeviceToken" || reason == "DeviceTokenNotForTopic")
		kind := "apns_rejected"
		if clear {
			kind = "apns_unregistered"
		}
		return result{kind: kind, status: status, reason: reason, clear: clear}
	}
}
