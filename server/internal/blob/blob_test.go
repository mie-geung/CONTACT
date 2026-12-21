package blob

import (
	"bytes"
	"crypto/rand"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/mie-geung/contact/server/internal/strict"
)

func rnd(n int) []byte {
	b := make([]byte, n)
	rand.Read(b)
	return b
}

func open(t *testing.T) *Store {
	t.Helper()
	s, err := Open(filepath.Join(t.TempDir(), "blobs"), nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.Reconcile(nil); err != nil {
		t.Fatal(err)
	}
	return s
}

func TestWriteOpenRemove(t *testing.T) {
	s := open(t)
	fi, _ := os.Stat(s.Dir())
	if fi.Mode().Perm() != 0o700 {
		t.Fatalf("폴더 권한 = %o", fi.Mode().Perm())
	}
	id, data := rnd(16), rnd(5000)
	res, err := s.Reserve(rnd(16), 5000, 1<<20, 1<<30, func() (int64, int64, error) { return 0, 0, nil })
	if err != nil {
		t.Fatal(err)
	}
	if err := s.Write(id, bytes.NewReader(data), 5000); err != nil {
		t.Fatal(err)
	}
	if err := res.Commit(func() error { return nil }); err != nil {
		t.Fatal(err)
	}
	if s.Used() != 5000 {
		t.Fatalf("Used = %d", s.Used())
	}
	f, err := s.Open(id)
	if err != nil {
		t.Fatal(err)
	}
	got, _ := io.ReadAll(f)
	st, _ := f.Stat()
	f.Close()
	if !bytes.Equal(got, data) || st.Mode().Perm() != 0o600 {
		t.Fatalf("내용·권한(%o) 다름", st.Mode().Perm())
	}
	s.Remove([][]byte{id})
	if s.Used() != 0 {
		t.Fatalf("지운 뒤 Used = %d", s.Used())
	}
	if _, err := s.Open(id); err == nil {
		t.Fatal("지운 뒤 열림")
	}
	if _, err := s.Open([]byte("short")); err == nil {
		t.Fatal("짧은 ID 가 열림")
	}
}

func TestWriteLengthMismatchCleansTmp(t *testing.T) {
	s := open(t)
	for _, c := range []struct {
		data []byte
		size int64
	}{{rnd(10), 20}, {rnd(30), 20}} {
		err := s.Write(rnd(16), bytes.NewReader(c.data), c.size)
		if !errors.Is(err, ErrLengthMismatch) {
			t.Fatalf("err = %v", err)
		}
	}
	if s.TmpCount() != 0 {
		t.Fatal("tmp 에 남음")
	}
	ents, _ := os.ReadDir(s.Dir())
	if len(ents) != 1 { // tmp 만
		t.Fatalf("항목 = %v", ents)
	}
}

func TestReserveLimits(t *testing.T) {
	s := open(t)
	to := rnd(16)
	zero := func() (int64, int64, error) { return 0, 0, nil }
	r1, err := s.Reserve(to, 60, 100, 1000, zero)
	if err != nil {
		t.Fatal(err)
	}
	// 같은 받는 사람: 예약 60 + 50 > 100.
	if _, err := s.Reserve(to, 50, 100, 1000, zero); !errors.Is(err, ErrMailboxFull) {
		t.Fatalf("받는 사람 = %v", err)
	}
	// DB 행 합계도 센다.
	if _, err := s.Reserve(rnd(16), 50, 100, 1000, func() (int64, int64, error) { return 60, 0, nil }); !errors.Is(err, ErrMailboxFull) {
		t.Fatalf("행 합계 = %v", err)
	}
	// 서버 전체: 다른 사용 900 + 예약 60 + 50 > 1000.
	if _, err := s.Reserve(rnd(16), 50, 100, 1000, func() (int64, int64, error) { return 0, 900, nil }); !errors.Is(err, ErrServerFull) {
		t.Fatalf("서버 = %v", err)
	}
	if s.Used() != 60 {
		t.Fatalf("Used = %d", s.Used())
	}
	r1.Release()
	r1.Release() // 두 번 불러도 됨
	if s.Used() != 0 {
		t.Fatalf("Release 뒤 Used = %d", s.Used())
	}
	if _, err := s.Reserve(to, 100, 100, 1000, zero); err != nil {
		t.Fatalf("풀린 뒤 = %v", err)
	}
	// measure 오류는 그대로.
	boom := errors.New("boom")
	if _, err := s.Reserve(to, 1, 100, 1000, func() (int64, int64, error) { return 0, 0, boom }); err != boom {
		t.Fatalf("오류 = %v", err)
	}
}

func TestReserveConcurrent(t *testing.T) {
	s := open(t)
	to := rnd(16)
	var wg sync.WaitGroup
	var mu sync.Mutex
	ok := 0
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := s.Reserve(to, 10, 100, 1<<30, func() (int64, int64, error) { return 0, 0, nil }); err == nil {
				mu.Lock()
				ok++
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if ok != 10 {
		t.Fatalf("성공 = %d", ok)
	}
}

// TestOrphanBlobFilesRemovedAtStart: 시작 때 tmp 비우기, 행 없는 파일 삭제, 파일 없는(크기 다른) 행 돌려줌,
// ID 모양이 아닌 이름은 건드리지 않고 경고만.
func TestOrphanBlobFilesRemovedAtStart(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "blobs")
	os.MkdirAll(filepath.Join(dir, "tmp"), 0o700)
	write := func(name string, n int) {
		if err := os.WriteFile(filepath.Join(dir, name), rnd(n), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("tmp/up-123", 10)
	good, orphan, wrongSize, missing := rnd(16), rnd(16), rnd(16), rnd(16)
	write(strict.B64uEncode(good), 100)
	write(strict.B64uEncode(orphan), 50)
	write(strict.B64uEncode(wrongSize), 70)
	write("README.txt", 5)
	os.Mkdir(filepath.Join(dir, strict.B64uEncode(rnd(16))), 0o700)

	var logs bytes.Buffer
	s, err := Open(dir, slogTo(&logs))
	if err != nil {
		t.Fatal(err)
	}
	drop, err := s.Reconcile([]Row{{good, 100}, {wrongSize, 80}, {missing, 10}})
	if err != nil {
		t.Fatal(err)
	}
	if len(drop) != 2 {
		t.Fatalf("지울 행 = %d", len(drop))
	}
	dropped := map[string]bool{}
	for _, d := range drop {
		dropped[string(d)] = true
	}
	if !dropped[string(wrongSize)] || !dropped[string(missing)] {
		t.Fatal("지울 행이 틀림")
	}
	exists := func(name string) bool { _, err := os.Lstat(filepath.Join(dir, name)); return err == nil }
	if !exists(strict.B64uEncode(good)) || exists(strict.B64uEncode(orphan)) || exists(strict.B64uEncode(wrongSize)) {
		t.Fatal("파일 정리가 틀림")
	}
	if !exists("README.txt") || s.TmpCount() != 0 {
		t.Fatal("남의 파일을 지웠거나 tmp 가 남음")
	}
	if s.Used() != 100 {
		t.Fatalf("Used = %d", s.Used())
	}
	if !strings.Contains(logs.String(), "서버가 만들지 않은 항목") || strings.Contains(logs.String(), "README") || strings.Contains(logs.String(), dir) {
		t.Fatalf("경고 로그: %s", logs.String())
	}
}

func TestRemoveBeforeCommitKeepsTotal(t *testing.T) {
	// 행 저장과 Commit 사이에 기기가 지워져 파일이 먼저 지워져도(Remove → Commit 순서) 합계가 맞는다.
	s := open(t)
	id := rnd(16)
	res, _ := s.Reserve(rnd(16), 100, 1000, 1<<30, func() (int64, int64, error) { return 0, 0, nil })
	if err := s.Write(id, bytes.NewReader(rnd(100)), 100); err != nil {
		t.Fatal(err)
	}
	s.Remove([][]byte{id})
	if err := res.Commit(func() error { return nil }); err != nil {
		t.Fatal(err)
	}
	if s.Used() != 0 {
		t.Fatalf("Used = %d", s.Used())
	}
	// Commit 에서 저장이 실패하면 예약은 그대로이고 Release 로 푼다.
	res, _ = s.Reserve(rnd(16), 100, 1000, 1<<30, func() (int64, int64, error) { return 0, 0, nil })
	if err := res.Commit(func() error { return errors.New("x") }); err == nil {
		t.Fatal("오류가 사라짐")
	}
	if s.Used() != 100 {
		t.Fatalf("실패 뒤 Used = %d", s.Used())
	}
	res.Release()
	if s.Used() != 0 {
		t.Fatalf("Release 뒤 Used = %d", s.Used())
	}
}
