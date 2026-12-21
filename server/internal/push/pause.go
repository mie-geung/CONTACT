package push

import (
	"sync"
	"time"
)

// 인증 쉬기(S10a 넓은 검정 1번, 제안).
//
// 키가 폐기됐거나 Key ID·Team ID·서비스 계정이 틀리면 Apple·Google 은 인증 오류를 계속 돌려준다.
// 그때 알림마다 인증 토큰을 새로 만들어 다시 보내면 짧은 간격으로 같은 요청을 쏟아 공급자 쪽 차단을 부른다
// (Apple 은 JWT 를 20분보다 자주 바꾸면 429 TooManyProviderTokenUpdates 로 막는다).
// 그래서 인증이 실패하면 잠시 "쉰다": 그동안 그쪽 알림은 요청 없이 끝낸다(어차피 갈 수 없는 알림).
// 쉬는 시간은 1분에서 시작해 실패가 이어지면 두 배씩, 최대 20분. 한 번이라도 성공하면 처음으로 돌아간다.
const (
	authPauseMin = time.Minute
	authPauseMax = 20 * time.Minute
)

// authPause 는 한 공급자(APNs 또는 FCM)의 인증 쉬기 상태다. 여러 일꾼이 함께 쓴다.
type authPause struct {
	mu     sync.Mutex
	until  time.Time     // 이 시각 전까지 쉰다
	length time.Duration // 지금 쉬는 길이(0 이면 실패 없음)
}

// active 는 지금 쉬는 중인지다. 시계가 뒤로 가서 남은 시간이 쉬는 길이보다 길어 보이면 쉬기가 끝난 것으로 본다
// (시계가 하루 뒤로 가도 하루 동안 알림이 멈추지 않게).
func (p *authPause) active(now time.Time) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	return now.Before(p.until) && p.until.Sub(now) <= p.length
}

// fail 은 인증 실패를 적는다. 이미 쉬는 중이면(다른 일꾼이 같은 때 실패) 길이를 다시 늘리지 않는다.
func (p *authPause) fail(now time.Time) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if now.Before(p.until) && p.until.Sub(now) <= p.length {
		return
	}
	switch {
	case p.length <= 0:
		p.length = authPauseMin
	case p.length < authPauseMax:
		p.length = min(2*p.length, authPauseMax)
	}
	p.until = now.Add(p.length)
}

// ok 는 인증이 통했음을 적는다(쉬기 길이를 처음으로).
func (p *authPause) ok() {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.length = 0
	p.until = time.Time{}
}
