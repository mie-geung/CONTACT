package store

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"syscall"
	"testing"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

var t0 = time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC)

func openTest(t *testing.T) *Store {
	t.Helper()
	s, err := Open(context.Background(), filepath.Join(t.TempDir(), "contact.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close(context.Background()) })
	return s
}

func rnd(n int) []byte {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

func addDevice(t *testing.T, s *Store, day int64) []byte {
	t.Helper()
	id := rnd(16)
	if _, err := s.RegisterDevice(context.Background(), id, rnd(32), rnd(32), day, 1000); err != nil {
		t.Fatal(err)
	}
	return id
}

func TestSchema(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	var v int
	if err := s.r.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v); err != nil || v != SchemaVersion {
		t.Fatalf("user_version = %d %v", v, err)
	}
	// 표는 정확히 4개(+ AUTOINCREMENT 가 쓰는 sqlite_sequence).
	rows, err := s.r.QueryContext(ctx, `SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name`)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	rows.Close()
	want := []string{"blobs", "devices", "envelopes", "invites", "sqlite_sequence"}
	if len(names) != len(want) {
		t.Fatalf("표 = %v", names)
	}
	for i := range want {
		if names[i] != want[i] {
			t.Fatalf("표 = %v", names)
		}
	}
	for _, idx := range []string{"envelopes_to_rseq", "envelopes_expires", "blobs_to", "blobs_expires", "invites_expires", "invites_owner", "devices_last_seen", "devices_push_token"} {
		var n int
		s.r.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?`, idx).Scan(&n)
		if n != 1 {
			t.Errorf("색인 %s 없음", idx)
		}
	}
	// pragma 가 걸려 있는지
	var mode string
	var sd, fk int
	s.w.QueryRowContext(ctx, `PRAGMA journal_mode`).Scan(&mode)
	s.w.QueryRowContext(ctx, `PRAGMA secure_delete`).Scan(&sd)
	s.w.QueryRowContext(ctx, `PRAGMA foreign_keys`).Scan(&fk)
	if mode != "wal" || sd != 1 || fk != 1 {
		t.Fatalf("pragma: journal_mode=%s secure_delete=%d foreign_keys=%d", mode, sd, fk)
	}
	// 읽기 연결은 쓰지 못한다.
	if _, err := s.r.ExecContext(ctx, `DELETE FROM devices`); err == nil {
		t.Fatal("읽기 연결로 쓰기가 됨")
	}
	// 판 1의 (to_id, seq) 색인은 판 2에서 지워진다.
	var old int
	s.r.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'envelopes_to_seq'`).Scan(&old)
	if old != 0 {
		t.Error("envelopes_to_seq 색인이 남아 있음")
	}
	// 다시 열어도 그대로(판 2).
	path := s.Path()
	s.Close(ctx)
	s2, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	s2.Close(ctx)
}

func TestNewerSchemaRefused(t *testing.T) {
	path := filepath.Join(t.TempDir(), "c.db")
	s, err := Open(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	s.w.Exec(fmt.Sprintf(`PRAGMA user_version = %d`, SchemaVersion+1))
	s.Close(context.Background())
	if _, err := Open(context.Background(), path); !errors.Is(err, ErrNewerSchema) {
		t.Fatalf("err = %v", err)
	}
	for _, bad := range []string{"", "a?b.db", "file:x.db", ":memory:"} {
		if _, err := Open(context.Background(), bad); err == nil {
			t.Errorf("%q 허용", bad)
		}
	}
}

func TestDBFilePermissions(t *testing.T) {
	// 일부러 느슨한 umask 로도 DB·WAL·SHM 이 0600 인지 본다(DB 파일을 먼저 0600 으로 만듦).
	old := syscall.Umask(0o022)
	defer syscall.Umask(old)
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 1)
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(100), 1, 2, 10, 0, false); err != nil {
		t.Fatal(err)
	}
	for _, suf := range []string{"", "-wal", "-shm"} {
		fi, err := os.Stat(s.Path() + suf)
		if err != nil {
			t.Fatalf("%s: %v", suf, err)
		}
		if fi.Mode().Perm() != 0o600 {
			t.Errorf("contact.db%s 권한 = %o, want 600", suf, fi.Mode().Perm())
		}
	}
}

func TestSeqNeverReused(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 1)
	id1 := rnd(16)
	seq1, err := s.InsertEnvelope(ctx, to, id1, []byte("a"), 1, 100, 10, 0, false)
	if err != nil {
		t.Fatal(err)
	}
	seq2, _ := s.InsertEnvelope(ctx, to, rnd(16), []byte("b"), 1, 100, 10, 0, false)
	// 가장 큰 번호를 지운 뒤에도 그 번호를 다시 쓰지 않는다(AUTOINCREMENT).
	if _, err := s.AckEnvelopes(ctx, to, [][]byte{id1}); err != nil {
		t.Fatal(err)
	}
	all, _, _ := s.FetchEnvelopes(ctx, to, 0, 10, 0, 0)
	if _, err := s.AckEnvelopes(ctx, to, [][]byte{all[0].ID}); err != nil {
		t.Fatal(err)
	}
	seq3, _ := s.InsertEnvelope(ctx, to, rnd(16), []byte("c"), 1, 100, 10, 0, false)
	if !(seq1 < seq2 && seq2 < seq3) {
		t.Fatalf("seq 재사용: %d %d %d", seq1, seq2, seq3)
	}
}

func TestMailboxCountsOnlyLive(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 1)
	for i := 0; i < 3; i++ {
		if _, err := s.InsertEnvelope(ctx, to, rnd(16), []byte("x"), 10, 20, 3, 0, false); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), []byte("x"), 10, 20, 3, 0, false); !errors.Is(err, ErrMailboxFull) {
		t.Fatalf("err = %v", err)
	}
	// 만료된 것은 세지 않는다(청소 전이라도).
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), []byte("x"), 20, 30, 3, 0, false); err != nil {
		t.Fatalf("만료 뒤에도 가득 참: %v", err)
	}
	if _, err := s.InsertEnvelope(ctx, rnd(16), rnd(16), []byte("x"), 1, 2, 3, 0, false); !errors.Is(err, ErrUnknownRecipient) {
		t.Fatalf("없는 기기 = %v", err)
	}
}

func TestCleanupDeletesExpiredEnvelopes(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	fc := clock.NewFake(t0)
	c := &Cleaner{Store: s, Clock: fc}
	to := addDevice(t, s, Day(t0))
	now := t0.UnixMilli()
	s.InsertEnvelope(ctx, to, rnd(16), []byte("a"), now, now+3_600_000, 10, 0, false)
	s.InsertEnvelope(ctx, to, rnd(16), []byte("b"), now, now+86_400_000, 10, 0, false)
	if res, err := c.CleanupOnce(ctx, fc.Now()); err != nil || res.Envelopes != 0 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
	fc.Advance(time.Hour) // expires_at == now 이면 만료
	res, err := c.CleanupOnce(ctx, fc.Now())
	if err != nil || res.Envelopes != 1 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
	if n, _ := s.CountEnvelopes(ctx); n != 1 {
		t.Fatalf("남은 봉투 = %d", n)
	}
	fc.Advance(24 * time.Hour)
	c.CleanupOnce(ctx, fc.Now())
	if n, _ := s.CountEnvelopes(ctx); n != 0 {
		t.Fatalf("남은 봉투 = %d", n)
	}
}

func TestCleanupCheckpointEvery10Minutes(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	fc := clock.NewFake(t0)
	c := &Cleaner{Store: s, Clock: fc}
	if res, _ := c.CleanupOnce(ctx, fc.Now()); !res.Checkpointed {
		t.Fatal("처음에는 checkpoint")
	}
	fc.Advance(9 * time.Minute)
	if res, _ := c.CleanupOnce(ctx, fc.Now()); res.Checkpointed {
		t.Fatal("9분 뒤 checkpoint")
	}
	fc.Advance(time.Minute)
	if res, _ := c.CleanupOnce(ctx, fc.Now()); !res.Checkpointed {
		t.Fatal("10분 뒤 checkpoint 안 함")
	}
}

func TestInactiveDevicePurgedAfter90Days(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	fc := clock.NewFake(t0)
	var deleted [][]byte
	c := &Cleaner{Store: s, Clock: fc, OnDeviceDeleted: func(id []byte, _ [][]byte) { deleted = append(deleted, id) }}
	today := Day(t0)
	old := addDevice(t, s, today-91)
	edge := addDevice(t, s, today-90)
	fresh := addDevice(t, s, today)
	s.InsertEnvelope(ctx, old, rnd(16), []byte("x"), t0.UnixMilli(), t0.UnixMilli()+3_600_000, 10, 0, false)
	res, err := c.CleanupOnce(ctx, fc.Now())
	if err != nil || res.Devices != 1 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
	if len(deleted) != 1 || !bytes.Equal(deleted[0], old) {
		t.Fatal("OnDeviceDeleted 가 지운 기기로 불리지 않음")
	}
	for id, want := range map[string]int{string(old): 0, string(edge): 1, string(fresh): 1} {
		d, e, _, _, _ := s.CountRows(ctx, []byte(id))
		if d != want || (want == 0 && e != 0) {
			t.Errorf("기기 행 %d 봉투 %d, want %d", d, e, want)
		}
	}
	// 같은 날 다시 불러도 기기 청소는 하루 한 번.
	s.w.Exec(`UPDATE devices SET last_seen_day = ?`, today-200)
	if res, _ := c.CleanupOnce(ctx, fc.Now()); res.Devices != 0 {
		t.Fatalf("같은 날 두 번 청소: %+v", res)
	}
	fc.Advance(24 * time.Hour)
	if res, _ := c.CleanupOnce(ctx, fc.Now()); res.Devices != 2 {
		t.Fatalf("다음 날 청소: %+v", res)
	}
}

func TestDeleteDeviceRemovesEverything(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	me := addDevice(t, s, 1)
	other := addDevice(t, s, 1)
	s.InsertEnvelope(ctx, me, rnd(16), []byte("x"), 1, 100, 10, 0, false)
	s.InsertEnvelope(ctx, other, rnd(16), []byte("y"), 1, 100, 10, 0, false)
	s.SetPush(ctx, me, "fcm", "tok")
	blobID := rnd(16)
	if err := s.insertBlobRow(ctx, blobID, me, 10, 100); err != nil {
		t.Fatal(err)
	}
	if err := s.insertInvite(ctx, rnd(16), me, 100); err != nil {
		t.Fatal(err)
	}
	s.insertInvite(ctx, rnd(16), other, 100)
	deleted, blobs, err := s.DeleteDevice(ctx, me)
	if err != nil || !deleted {
		t.Fatalf("deleted=%v err=%v", deleted, err)
	}
	if len(blobs) != 1 || !bytes.Equal(blobs[0], blobID) {
		t.Fatalf("지운 blob ID = %x", blobs)
	}
	d, e, b, i, _ := s.CountRows(ctx, me)
	if d+e+b+i != 0 {
		t.Fatalf("남은 행: 기기 %d 봉투 %d blob %d 초대 %d", d, e, b, i)
	}
	d, e, b, i, _ = s.CountRows(ctx, other)
	if d != 1 || e != 1 || i != 1 {
		t.Fatalf("다른 기기 행이 지워짐: %d %d %d %d", d, e, b, i)
	}
	// 다시 지워도 오류 없음(멱등).
	if deleted, _, err := s.DeleteDevice(ctx, me); err != nil || deleted {
		t.Fatalf("두 번째 삭제: %v %v", deleted, err)
	}
}

func TestNoTraceAfterAck(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 1)
	// 알아보기 쉬운 무늬로 채운 본문(작은 것과 넘침 페이지를 쓰는 큰 것).
	small := bytes.Repeat([]byte("SECRET-SMALL-"), 10)
	big := bytes.Repeat([]byte("SECRET-BIG-PAYLOAD-"), 3500) // 약 66KB
	idS, idB := rnd(16), rnd(16)
	if _, err := s.InsertEnvelope(ctx, to, idS, small, 1, 100, 10, 0, false); err != nil {
		t.Fatal(err)
	}
	if _, err := s.InsertEnvelope(ctx, to, idB, big, 1, 100, 10, 0, false); err != nil {
		t.Fatal(err)
	}
	if err := s.Checkpoint(ctx); err != nil { // 내용이 DB 파일 본체에 들어가게
		t.Fatal(err)
	}
	if !fileContains(t, s.Path(), []byte("SECRET-SMALL-")) {
		t.Fatal("시험이 잘못됨: 지우기 전 DB 에 본문이 없음")
	}
	if n, err := s.AckEnvelopes(ctx, to, [][]byte{idS, idB}); err != nil || n != 2 {
		t.Fatalf("ack = %d %v", n, err)
	}
	if err := s.Checkpoint(ctx); err != nil {
		t.Fatal(err)
	}
	for _, suf := range []string{"", "-wal", "-shm"} {
		for _, pat := range [][]byte{[]byte("SECRET-SMALL-"), []byte("SECRET-BIG-")} {
			if fileContains(t, s.Path()+suf, pat) {
				t.Errorf("contact.db%s 에 지운 본문 %q 이 남음", suf, pat)
			}
		}
	}
}

func fileContains(t *testing.T, path string, pat []byte) bool {
	t.Helper()
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return false
	}
	if err != nil {
		t.Fatal(err)
	}
	return bytes.Contains(b, pat)
}

func TestRegisterDevice(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	id, pub := rnd(16), rnd(32)
	created, err := s.RegisterDevice(ctx, id, pub, rnd(32), 5, 2)
	if err != nil || !created {
		t.Fatal(created, err)
	}
	h2 := rnd(32)
	created, err = s.RegisterDevice(ctx, id, pub, h2, 6, 2)
	if err != nil || created {
		t.Fatal(created, err)
	}
	d, _ := s.GetDevice(ctx, id)
	if !bytes.Equal(d.DeliveryHash, h2) {
		t.Fatal("delivery_hash 가 바뀌지 않음")
	}
	if day, _ := s.LastSeenDay(ctx, id); day != 6 {
		t.Fatalf("last_seen_day = %d", day)
	}
	if _, err := s.RegisterDevice(ctx, id, rnd(32), rnd(32), 6, 2); !errors.Is(err, ErrKeyMismatch) {
		t.Fatalf("다른 열쇠 = %v", err)
	}
	s.RegisterDevice(ctx, rnd(16), rnd(32), rnd(32), 6, 2)
	if _, err := s.RegisterDevice(ctx, rnd(16), rnd(32), rnd(32), 6, 2); !errors.Is(err, ErrServerFull) {
		t.Fatalf("한도 = %v", err)
	}
	// 한도가 찼어도 이미 있는 기기는 다시 등록할 수 있다.
	if _, err := s.RegisterDevice(ctx, id, pub, h2, 7, 2); err != nil {
		t.Fatal(err)
	}
	if d, err := s.GetDevice(ctx, rnd(16)); d != nil || err != nil {
		t.Fatal("없는 기기")
	}
}

func TestDay(t *testing.T) {
	if Day(time.Unix(0, 0)) != 0 || Day(time.Unix(86399, 0)) != 0 || Day(time.Unix(86400, 0)) != 1 || Day(time.Unix(-1, 0)) != -1 {
		t.Fatal("Day 계산")
	}
}

// S12 보안 점검 1번: 청소가 무엇을 지워도 로그에 아무것도 남기지 않는다(만료 시각 = 보낸 때 + 방 시간이라
// 개수만 남겨도 "언제 누가 보냈는지"의 흔적이 약속한 시간 뒤까지 남음).
func TestCleanerLogsNothingOnSuccess(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	fc := clock.NewFake(t0)
	var buf bytes.Buffer
	c := &Cleaner{Store: s, Clock: fc, Log: slog.New(slog.NewTextHandler(&buf, nil))}
	to := addDevice(t, s, Day(t0))
	now := t0.UnixMilli()
	s.InsertEnvelope(ctx, to, rnd(16), []byte("a"), now, now+3_600_000, 10, 0, false)
	if err := s.insertInvite(ctx, rnd(16), to, now+3_600_000); err != nil {
		t.Fatal(err)
	}
	addDevice(t, s, Day(t0)-91)
	c.runOnce(ctx)
	fc.Advance(time.Hour)
	c.runOnce(ctx)
	var n int64
	if err := s.r.QueryRowContext(ctx, `SELECT COUNT(*) FROM envelopes`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("봉투가 지워지지 않음 n=%d err=%v", n, err)
	}
	if buf.Len() != 0 {
		t.Fatalf("청소 로그가 남음: %q", buf.String())
	}
}
