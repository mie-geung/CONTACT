package store

import (
	"context"
	"database/sql"
	"path/filepath"
	"testing"
)

// TestMigrateV1ToV2: 판 1 DB 에 봉투를 넣고 열면 판 2, rseq = seq, 가져오기·새 봉투가 정상.
func TestMigrateV1ToV2(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "c.db")
	// 판 1 DB 를 직접 만든다(S1a 서버가 만든 것과 같은 표).
	raw, err := sql.Open("sqlite", dsn(path, false))
	if err != nil {
		t.Fatal(err)
	}
	if err := migrateTo(ctx, raw, 1); err != nil {
		t.Fatal(err)
	}
	a, b := rnd(16), rnd(16)
	for _, id := range [][]byte{a, b} {
		if _, err := raw.Exec(`INSERT INTO devices (id, sign_pub, delivery_hash, last_seen_day) VALUES (?, ?, ?, 1)`, id, rnd(32), rnd(32)); err != nil {
			t.Fatal(err)
		}
	}
	// 서버 전체 번호 1, 2, 3 (a, b, a). 3번은 지워 sqlite_sequence 만 3을 기억하게 한다.
	ids := [][]byte{rnd(16), rnd(16), rnd(16)}
	for i, to := range [][]byte{a, b, a} {
		if _, err := raw.Exec(`INSERT INTO envelopes (id, to_id, body, server_ts, expires_at) VALUES (?, ?, ?, 1, 9999999999999)`, ids[i], to, []byte{byte(i)}); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := raw.Exec(`DELETE FROM envelopes WHERE id = ?`, ids[2]); err != nil {
		t.Fatal(err)
	}
	var v int
	raw.QueryRow(`PRAGMA user_version`).Scan(&v)
	if v != 1 {
		t.Fatalf("판 = %d", v)
	}
	raw.Close()

	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close(ctx)
	s.r.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v)
	if v != SchemaVersion {
		t.Fatalf("이전 뒤 판 = %d", v)
	}
	envs, _, err := s.FetchEnvelopes(ctx, a, 0, 10, 0, 0)
	if err != nil || len(envs) != 1 || envs[0].Seq != 1 {
		t.Fatalf("a 가져오기 = %+v %v", envs, err)
	}
	envs, _, _ = s.FetchEnvelopes(ctx, b, 0, 10, 0, 0)
	if len(envs) != 1 || envs[0].Seq != 2 {
		t.Fatalf("b 가져오기 = %+v", envs)
	}
	// 새 봉투는 예전에 쓴 가장 큰 번호(3, 지워졌어도) 다음부터: 겹치지 않음.
	seq, err := s.InsertEnvelope(ctx, a, rnd(16), []byte("n"), 2, 9999999999999, 10, 0, false)
	if err != nil || seq != 4 {
		t.Fatalf("새 봉투 seq = %d %v", seq, err)
	}
	seq, _ = s.InsertEnvelope(ctx, b, rnd(16), []byte("n"), 2, 9999999999999, 10, 0, false)
	if seq != 4 {
		t.Fatalf("b 새 봉투 seq = %d", seq)
	}
	envs, _, _ = s.FetchEnvelopes(ctx, a, 1, 10, 0, 0)
	if len(envs) != 1 || envs[0].Seq != 4 {
		t.Fatalf("after=1 = %+v", envs)
	}
	// 같은 받는 사람 안에서 rseq 는 겹칠 수 없다(UNIQUE).
	if _, err := s.w.Exec(`INSERT INTO envelopes (id, to_id, body, server_ts, expires_at, rseq) VALUES (?, ?, x'00', 1, 2, 4)`, rnd(16), a); err == nil {
		t.Fatal("같은 (to_id, rseq) 가 들어감")
	}
	// 다시 열어도 그대로.
	s.Close(ctx)
	s2, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	s2.Close(ctx)
}

func TestSeqStartRandomInRange(t *testing.T) {
	seen := map[int64]bool{}
	for i := 0; i < 1000; i++ {
		v := randomSeqStart()
		if v < 1 || v >= SeqStartMax {
			t.Fatalf("범위 밖: %d", v)
		}
		seen[v] = true
	}
	if len(seen) < 990 {
		t.Fatalf("겹침이 너무 많음: %d", len(seen))
	}
}

func TestSeqPerRecipientStore(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	a, b := addDevice(t, s, 1), addDevice(t, s, 1)
	s1, _ := s.InsertEnvelope(ctx, a, rnd(16), []byte("x"), 1, 100, 10, 0, false)
	for i := 0; i < 5; i++ {
		s.InsertEnvelope(ctx, b, rnd(16), []byte("y"), 1, 100, 10, 0, false)
	}
	s2, _ := s.InsertEnvelope(ctx, a, rnd(16), []byte("x"), 1, 100, 10, 0, false)
	if s2 != s1+1 {
		t.Fatalf("a: %d → %d", s1, s2)
	}
}

func TestInvitesStore(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	a, b := addDevice(t, s, 1), addDevice(t, s, 1)
	id := rnd(16)
	exp, created, err := s.CreateInvite(ctx, id, a, 100, 200, 20)
	if err != nil || !created || exp != 200 {
		t.Fatalf("만들기 = %d %v %v", exp, created, err)
	}
	exp, created, _ = s.CreateInvite(ctx, id, a, 150, 250, 20)
	if created || exp != 200 {
		t.Fatalf("다시 = %d %v", exp, created)
	}
	if _, _, err := s.CreateInvite(ctx, id, b, 150, 250, 20); err != ErrConflict {
		t.Fatalf("다른 주인 = %v", err)
	}
	ok, _ := s.ClaimInvite(ctx, id, 199)
	ok2, _ := s.ClaimInvite(ctx, id, 199)
	if !ok || ok2 {
		t.Fatalf("claim = %v %v", ok, ok2)
	}
	for i := 0; i < 2; i++ {
		s.CreateInvite(ctx, rnd(16), b, 100, 200, 2)
	}
	if _, _, err := s.CreateInvite(ctx, rnd(16), b, 100, 200, 2); err != ErrTooManyInvites {
		t.Fatalf("한도 = %v", err)
	}
	n, err := s.DeleteExpiredInvites(ctx, 200)
	if err != nil || n != 2 {
		t.Fatalf("만료 삭제 = %d %v", n, err)
	}
}

func TestBlobRowsStore(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	a := addDevice(t, s, 1)
	id1, id2 := rnd(16), rnd(16)
	if err := s.InsertBlob(ctx, id1, a, 10, 100); err != nil {
		t.Fatal(err)
	}
	s.InsertBlob(ctx, id2, a, 20, 200)
	if err := s.InsertBlob(ctx, rnd(16), rnd(16), 1, 1); err != ErrUnknownRecipient {
		t.Fatalf("없는 기기 = %v", err)
	}
	if n, _ := s.BlobBytesFor(ctx, a, 50); n != 30 {
		t.Fatalf("합계 = %d", n)
	}
	if n, _ := s.BlobBytesFor(ctx, a, 100); n != 20 {
		t.Fatalf("만료 뺀 합계 = %d", n)
	}
	if _, _, ok, _ := s.GetBlob(ctx, id1, a, 100); ok {
		t.Fatal("만료된 것이 보임")
	}
	ids, err := s.DeleteExpiredBlobs(ctx, 100)
	if err != nil || len(ids) != 1 || string(ids[0]) != string(id1) {
		t.Fatalf("만료 삭제 = %v %v", ids, err)
	}
	rows, _ := s.ListBlobs(ctx)
	if len(rows) != 1 || rows[0].Size != 20 {
		t.Fatalf("목록 = %+v", rows)
	}
	if err := s.DeleteBlobRows(ctx, [][]byte{id2}); err != nil {
		t.Fatal(err)
	}
	if rows, _ := s.ListBlobs(ctx); len(rows) != 0 {
		t.Fatal("남음")
	}
}
