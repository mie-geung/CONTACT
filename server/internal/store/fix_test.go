package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// S1a 넓은 검정 1번: 가져오기 한 페이지의 body 합계 상한.
func TestFetchByteCap(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 0)
	const n, size = 100, 65_536
	for i := 0; i < n; i++ {
		if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(size), 1, 100, 1000, 0, false); err != nil {
			t.Fatal(err)
		}
	}
	const cap = 1 << 20
	var after int64
	total, pages := 0, 0
	for {
		envs, more, err := s.FetchEnvelopes(ctx, to, after, 100, 0, cap)
		if err != nil {
			t.Fatal(err)
		}
		pages++
		var sum int
		for _, e := range envs {
			sum += len(e.Body)
			if e.Seq <= after {
				t.Fatal("seq 가 늘지 않음")
			}
			after = e.Seq
		}
		if sum > cap {
			t.Fatalf("한 페이지 body 합계 %d > %d", sum, cap)
		}
		if len(envs) != 16 && more {
			t.Fatalf("1MiB 에 64KiB 16개가 들어가야 함: %d", len(envs))
		}
		total += len(envs)
		if !more {
			break
		}
	}
	if total != n || pages != 7 {
		t.Fatalf("모두 %d개 %d페이지, want %d개 7페이지", total, pages, n)
	}
	// 상한보다 큰 봉투 하나는 혼자라도 담는다(영영 못 가져오는 일 없게).
	envs, more, err := s.FetchEnvelopes(ctx, to, 0, 100, 0, 10)
	if err != nil || len(envs) != 1 || !more {
		t.Fatalf("큰 봉투 하나: %d %v %v", len(envs), more, err)
	}
	// maxBytes 0 은 바이트 상한 없음(limit 만).
	envs, _, _ = s.FetchEnvelopes(ctx, to, 0, 100, 0, 0)
	if len(envs) != 100 {
		t.Fatalf("상한 없음 = %d", len(envs))
	}
}

// S1a 넓은 검정 2번: 받는 사람별 대기 body 바이트 합계 한도.
func TestPendingBytesLimit(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	to := addDevice(t, s, 0)
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(60), 10, 20, 100, 100, false); err != nil {
		t.Fatal(err)
	}
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(41), 10, 20, 100, 100, false); !errors.Is(err, ErrMailboxFull) {
		t.Fatalf("60+41 > 100 = %v, want mailbox_full", err)
	}
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(40), 10, 20, 100, 100, false); err != nil {
		t.Fatalf("60+40 = 100 은 허용: %v", err)
	}
	// 만료된 봉투(expires_at ≤ server_ts)는 세지 않는다.
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(90), 20, 30, 100, 100, false); err != nil {
		t.Fatalf("만료 뒤 = %v", err)
	}
	// 바이트 한도가 디스크 한도보다 먼저(mailbox_full).
	if _, err := s.InsertEnvelope(ctx, to, rnd(16), rnd(20), 20, 30, 100, 100, true); !errors.Is(err, ErrMailboxFull) {
		t.Fatalf("순서 = %v", err)
	}
}

// S1a 넓은 검정 8번: 청소가 고른 뒤 그 사이 활동한 기기는 지우지 않는다.
func TestPurgeSkipsDeviceTouchedAfterSelection(t *testing.T) {
	s := openTest(t)
	ctx := context.Background()
	today := Day(t0)
	before := today - InactiveDays
	id := addDevice(t, s, today-91)
	ids, err := s.InactiveDevices(ctx, before)
	if err != nil || len(ids) != 1 {
		t.Fatalf("고르기 = %d %v", len(ids), err)
	}
	// 고른 뒤 요청이 와서 오늘로 바뀜.
	if err := s.TouchLastSeen(ctx, id, today); err != nil {
		t.Fatal(err)
	}
	deleted, _, err := s.DeleteInactiveDevice(ctx, id, before)
	if err != nil || deleted {
		t.Fatalf("활동한 기기를 지움: %v %v", deleted, err)
	}
	if d, _, _, _, _ := s.CountRows(ctx, id); d != 1 {
		t.Fatal("기기 행이 없어짐")
	}
	// 정말 오래된 기기는 지운다.
	old := addDevice(t, s, today-91)
	deleted, _, err = s.DeleteInactiveDevice(ctx, old, before)
	if err != nil || !deleted {
		t.Fatalf("오래된 기기 = %v %v", deleted, err)
	}
	// 없는 기기는 조용히 false.
	if deleted, _, err := s.DeleteInactiveDevice(ctx, rnd(16), before); err != nil || deleted {
		t.Fatalf("없는 기기 = %v %v", deleted, err)
	}
}

// S1a 넓은 검정 7번: 이미 있던 DB 파일이 0644 여도 0600 으로 고치고, 새 -wal·-shm 도 0600.
func TestOpenTightensExistingDBMode(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "contact.db")
	s, err := Open(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, 0o644); err != nil {
		t.Fatal(err)
	}
	s, err = Open(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close(context.Background())
	// 쓰기를 한 번 해서 -wal·-shm 이 생기게.
	addDevice(t, s, 0)
	for _, p := range []string{path, path + "-wal", path + "-shm"} {
		fi, err := os.Stat(p)
		if err != nil {
			t.Fatalf("%s: %v", filepath.Base(p), err)
		}
		if fi.Mode().Perm() != 0o600 {
			t.Errorf("%s 권한 = %o, want 600", filepath.Base(p), fi.Mode().Perm())
		}
	}
}

func TestTightenFileModesWalShm(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "x.db")
	for _, p := range []string{path, path + "-wal", path + "-shm"} {
		if err := os.WriteFile(p, nil, 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.Chmod(p, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := tightenFileModes(path); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{path, path + "-wal", path + "-shm"} {
		fi, _ := os.Stat(p)
		if fi.Mode().Perm() != 0o600 {
			t.Errorf("%s 권한 = %o", filepath.Base(p), fi.Mode().Perm())
		}
	}
	// 보통 파일이 아니면(폴더) 거부.
	bad := filepath.Join(dir, "d.db")
	if err := os.Mkdir(bad+"-wal", 0o700); err != nil {
		t.Fatal(err)
	}
	if err := tightenFileModes(bad); err == nil {
		t.Error("-wal 이 폴더인데 통과")
	}
}
