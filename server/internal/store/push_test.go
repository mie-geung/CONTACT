package store

import (
	"context"
	"database/sql"
	"path/filepath"
	"strings"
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

// TestSetPushUsesTokenIndex: "같은 토큰 다른 기기 지우기"가 devices 전체를 훑지 않고 색인 devices_push_token 을 탄다
// (S10a 넓은 검정 2번). 쓰기 잠금을 잡은 채 전체를 훑으면 기기가 많을 때 모든 쓰기가 기다린다.
func TestSetPushUsesTokenIndex(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	rows, err := s.w.QueryContext(ctx, `EXPLAIN QUERY PLAN UPDATE devices SET push_kind = NULL, push_token = NULL WHERE push_token = ? AND id <> ?`, "aa11", rnd(16))
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var plan string
	for rows.Next() {
		var id, parent, notused int
		var detail string
		if err := rows.Scan(&id, &parent, &notused, &detail); err != nil {
			t.Fatal(err)
		}
		plan += detail + "\n"
	}
	if !strings.Contains(plan, "devices_push_token") {
		t.Fatalf("색인을 타지 않음:\n%s", plan)
	}
}

// TestMigrateV2ToV3: 판 2 DB(알림 토큰이 있는 기기)를 열면 판 3, 색인이 생기고 토큰·SetPush 가 그대로 동작.
func TestMigrateV2ToV3(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "c.db")
	raw, err := sql.Open("sqlite", dsn(path, false))
	if err != nil {
		t.Fatal(err)
	}
	if err := migrateTo(ctx, raw, 2); err != nil {
		t.Fatal(err)
	}
	a, b := rnd(16), rnd(16)
	for i, id := range [][]byte{a, b} {
		if _, err := raw.Exec(`INSERT INTO devices (id, sign_pub, delivery_hash, last_seen_day, push_kind, push_token) VALUES (?, ?, ?, 1, 'apns', ?)`, id, rnd(32), rnd(32), []string{"aa11", "bb22"}[i]); err != nil {
			t.Fatal(err)
		}
	}
	raw.Close()
	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close(ctx)
	var v, n int
	s.r.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v)
	s.r.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'devices_push_token'`).Scan(&n)
	if v != 3 || n != 1 {
		t.Fatalf("판 %d, 색인 %d", v, n)
	}
	if _, tok, _ := s.Push(ctx, a); tok != "aa11" {
		t.Fatalf("이전 뒤 토큰 = %q", tok)
	}
	if err := s.SetPush(ctx, b, "apns", "aa11"); err != nil {
		t.Fatal(err)
	}
	if _, tok, _ := s.Push(ctx, a); tok != "" {
		t.Fatalf("같은 토큰이 남음: %q", tok)
	}
}
