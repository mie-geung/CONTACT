package store

import (
	"context"
	"testing"
)

// TestSetPushClearsSameTokenElsewhere: 같은 토큰을 다른 기기가 넣으면(앱을 지우고 다시 깐 iPhone)
// 옛 기기의 토큰은 지워진다(종류 상관없이). 다른 토큰을 가진 기기는 그대로.
func TestSetPushClearsSameTokenElsewhere(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	old := addDevice(t, s, 1)
	other := addDevice(t, s, 1)
	fresh := addDevice(t, s, 1)
	if err := s.SetPush(ctx, old, "apns", "aa11"); err != nil {
		t.Fatal(err)
	}
	if err := s.SetPush(ctx, other, "apns", "bb22"); err != nil {
		t.Fatal(err)
	}
	// 새 기기가 같은 토큰을 다른 종류로 넣어도 옛 기기 것은 지운다.
	if err := s.SetPush(ctx, fresh, "apns_sandbox", "aa11"); err != nil {
		t.Fatal(err)
	}
	if k, tok, _ := s.Push(ctx, old); k != "" || tok != "" {
		t.Fatalf("옛 기기 토큰이 남음: %q %q", k, tok)
	}
	if k, tok, _ := s.Push(ctx, other); k != "apns" || tok != "bb22" {
		t.Fatalf("다른 기기 토큰이 바뀜: %q %q", k, tok)
	}
	if k, tok, _ := s.Push(ctx, fresh); k != "apns_sandbox" || tok != "aa11" {
		t.Fatalf("새 기기 토큰 = %q %q", k, tok)
	}
	// 같은 기기가 같은 토큰을 다시 넣어도 제 것은 지우지 않는다.
	if err := s.SetPush(ctx, fresh, "apns_sandbox", "aa11"); err != nil {
		t.Fatal(err)
	}
	if _, tok, _ := s.Push(ctx, fresh); tok != "aa11" {
		t.Fatalf("다시 넣은 뒤 토큰 = %q", tok)
	}
}

// TestClearPushIfOnlySameToken: 지금 값이 (kind, token) 과 같을 때만 지운다.
func TestClearPushIfOnlySameToken(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	id := addDevice(t, s, 1)
	s.SetPush(ctx, id, "fcm", "new-token")
	for _, c := range [][2]string{{"fcm", "old-token"}, {"apns", "new-token"}} {
		if ok, err := s.ClearPushIf(ctx, id, c[0], c[1]); err != nil || ok {
			t.Fatalf("ClearPushIf(%v) = %v %v, 지우면 안 됨", c, ok, err)
		}
	}
	if _, tok, _ := s.Push(ctx, id); tok != "new-token" {
		t.Fatalf("토큰 = %q", tok)
	}
	if ok, err := s.ClearPushIf(ctx, id, "fcm", "new-token"); err != nil || !ok {
		t.Fatalf("ClearPushIf = %v %v", ok, err)
	}
	if k, tok, _ := s.Push(ctx, id); k != "" || tok != "" {
		t.Fatalf("지운 뒤 = %q %q", k, tok)
	}
	// 없는 기기는 조용히 false.
	if ok, err := s.ClearPushIf(ctx, rnd(16), "fcm", "x"); err != nil || ok {
		t.Fatalf("없는 기기 = %v %v", ok, err)
	}
}
