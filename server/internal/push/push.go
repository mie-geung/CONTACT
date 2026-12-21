// Package push 는 알림(APNs/FCM) 보내기의 자리다.
//
// 지금(S1b)은 인터페이스와 아무것도 하지 않는 NoopNotifier 만 있다. 실제 발송은 S10 에서
// 이 인터페이스를 채운다(PROTOCOL 3.5). 서버는 받는 기기에 실시간 연결이 없을 때만 Notify 를 부른다.
package push

import "context"

// Notifier 는 "새 봉투가 왔다"는 알림을 기기에 보낸다.
// deviceID 는 받는 기기(16바이트), expiresAt 은 그 봉투의 만료 시각(ms, 알림 만료에 씀).
// 오류는 종류만 로그에 남는다(ID·토큰은 남기지 않음).
type Notifier interface {
	Notify(ctx context.Context, deviceID []byte, expiresAt int64) error
}

// NoopNotifier 는 아무것도 보내지 않는다(S10 전까지 기본값).
type NoopNotifier struct{}

// Notify 는 아무것도 하지 않고 nil 을 돌려준다.
func (NoopNotifier) Notify(context.Context, []byte, int64) error { return nil }
