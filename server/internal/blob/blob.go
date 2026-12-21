// Package blob 은 사진 blob 파일을 디스크에 쓰고 읽고 지운다(PROTOCOL 3.2 blob).
//
// 파일 이름은 서버가 만든 무작위 16바이트 ID 의 b64u(22글자)뿐이다. 요청 값으로 경로를 만들지 않는다.
// 쓰기는 임시 파일(blob_dir/tmp/, 0600) → fsync → 이름 바꾸기 → 폴더 fsync 순서라,
// 중간에 꺼져도 반쯤 쓴 파일이 제 이름으로 남지 않는다.
//
// 한도(받는 사람별 200MiB, 서버 전체 디스크)는 본문을 읽기 전에 메모리에서 예약한다.
// 그래서 동시에 여러 개를 올려도 한도를 넘지 못한다.
package blob

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"sync"

	"github.com/mie-geung/contact/server/internal/strict"
)

// 크기 한도(PROTOCOL 3.2).
const (
	MaxSize            = 10 << 20  // blob 하나 최대 10MiB
	MaxPerRecipientDef = 200 << 20 // 받는 사람별 합계 200MiB
	tmpDirName         = "tmp"
	idLen              = 16
)

// 오류.
var (
	ErrMailboxFull    = errors.New("blob: 받는 사람 한도 초과")
	ErrServerFull     = errors.New("blob: 서버 디스크 한도 초과")
	ErrLengthMismatch = errors.New("blob: 받은 바이트 수가 Content-Length 와 다름")
)

// Store 는 blob 폴더 하나다. 여러 고루틴이 같이 써도 안전하다.
type Store struct {
	dir string
	tmp string
	log *slog.Logger

	mu       sync.Mutex
	total    int64                 // 제자리에 있는(행이 있는) 파일 바이트 합계
	reserved int64                 // 지금 올리는 중인 예약 합계
	perTo    map[[idLen]byte]int64 // 받는 사람별 예약
}

// Open 은 폴더(없으면 0700)와 tmp 폴더를 준비하고, tmp 안에 남은 것(지난번에 끊긴 올리기)을 모두 지운다.
// 파일 합계는 Reconcile 을 부른 뒤에 정해진다.
func Open(dir string, log *slog.Logger) (*Store, error) {
	if log == nil {
		log = slog.New(slog.DiscardHandler)
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, fmt.Errorf("blob 폴더: %w", err)
	}
	tmp := filepath.Join(dir, tmpDirName)
	// tmp 는 통째로 지우고 다시 만든다(지난번에 끊긴 임시 파일).
	if err := os.RemoveAll(tmp); err != nil {
		return nil, fmt.Errorf("blob 임시 폴더 비우기: %w", err)
	}
	if err := os.Mkdir(tmp, 0o700); err != nil {
		return nil, fmt.Errorf("blob 임시 폴더: %w", err)
	}
	return &Store{dir: dir, tmp: tmp, log: log, perTo: map[[idLen]byte]int64{}}, nil
}

// Row 는 DB 에 있는 blob 행(ID 와 크기)이다.
type Row struct {
	ID   []byte
	Size int64
}

// Reconcile 은 시작 때 DB 행과 폴더의 파일을 맞춘다(TestOrphanBlobFilesRemovedAtStart).
//   - 행이 없는 파일(이름이 ID 모양): 지운다(행 삭제 커밋 뒤 꺼져 남은 고아 파일).
//   - 파일이 없거나 크기가 다른 행: dropRows 로 돌려준다(부르는 쪽이 행을 지움). 크기가 다른 파일은 지운다.
//   - 이름이 ID 모양(b64u 22글자)이 아닌 것: 건드리지 않고 개수만 경고한다(경로는 찍지 않음).
//
// 남은 파일 크기 합계가 Used 의 시작 값이 된다.
func (s *Store) Reconcile(rows []Row) (dropRows [][]byte, err error) {
	want := make(map[string]int64, len(rows))
	for _, r := range rows {
		want[strict.B64uEncode(r.ID)] = r.Size
	}
	entries, err := os.ReadDir(s.dir)
	if err != nil {
		return nil, fmt.Errorf("blob 폴더 읽기: %w", err)
	}
	var total int64
	present := map[string]bool{}
	foreign := 0
	for _, e := range entries {
		name := e.Name()
		if name == tmpDirName && e.IsDir() {
			continue
		}
		if !validName(name) {
			foreign++
			continue
		}
		if !e.Type().IsRegular() {
			// ID 모양 이름의 폴더·링크 등: 건드리지 않고, 행이 있어도 없는 것으로 본다.
			foreign++
			continue
		}
		info, err := e.Info()
		if err != nil {
			if errors.Is(err, fs.ErrNotExist) {
				continue
			}
			return nil, fmt.Errorf("blob 파일 정보: %w", err)
		}
		size, ok := want[name]
		if !ok || size != info.Size() {
			if err := os.Remove(filepath.Join(s.dir, name)); err != nil && !errors.Is(err, fs.ErrNotExist) {
				return nil, fmt.Errorf("blob 고아 파일 지우기: %w", err)
			}
			continue
		}
		present[name] = true
		total += size
	}
	for _, r := range rows {
		if !present[strict.B64uEncode(r.ID)] {
			dropRows = append(dropRows, r.ID)
		}
	}
	if foreign > 0 {
		s.log.Warn("blob 폴더에 서버가 만들지 않은 항목이 있음(건드리지 않음)", "개수", foreign)
	}
	if err := syncDir(s.dir); err != nil {
		return nil, err
	}
	s.mu.Lock()
	s.total = total
	s.mu.Unlock()
	return dropRows, nil
}

// validName 은 이름이 서버가 만든 ID(b64u 22글자, 16바이트 정규형)인지 본다.
func validName(name string) bool {
	_, err := strict.B64u(name, idLen)
	return err == nil
}

// path 는 ID 의 파일 경로다. ID 는 늘 16바이트 → 이름은 [A-Za-z0-9_-] 22글자라 폴더 밖으로 나갈 수 없다.
func (s *Store) path(id []byte) (string, bool) {
	if len(id) != idLen {
		return "", false
	}
	return filepath.Join(s.dir, strict.B64uEncode(id)), true
}

// Used 는 디스크 한도 계산에 쓰는 blob 바이트다: 제자리 파일 합계 + 올리는 중인 예약.
func (s *Store) Used() int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.total + s.reserved
}

// Reservation 은 올리기 하나가 차지한 예약이다. Commit 또는 Release 를 꼭 한 번 부른다.
type Reservation struct {
	s    *Store
	to   [idLen]byte
	size int64
	done bool
}

// Measure 는 예약 판단에 쓰는 바깥 값이다. Reserve 가 잠금을 쥔 채로 부른다
// (다른 올리기의 "행 저장 → 예약 풀기"가 그 사이에 끼어들어 한도를 덜 세지 않게).
//   - committedTo: 받는 사람의 살아 있는 blob 행 크기 합계(DB)
//   - otherUsed: blob 을 뺀 디스크 사용량(DB + WAL)
type Measure func() (committedTo, otherUsed int64, err error)

// Reserve 는 받는 사람 to 에게 size 바이트를 예약한다.
// 받는 사람: 행 합계 + 예약 + size > maxPerTo 면 ErrMailboxFull.
// 서버 전체: otherUsed + 파일 합계 + 예약 + size > diskLimit 이면 ErrServerFull. 이 순서(PROTOCOL 3.6).
func (s *Store) Reserve(to []byte, size, maxPerTo, diskLimit int64, measure Measure) (*Reservation, error) {
	var key [idLen]byte
	copy(key[:], to)
	s.mu.Lock()
	defer s.mu.Unlock()
	committedTo, otherUsed, err := measure()
	if err != nil {
		return nil, err
	}
	if committedTo+s.perTo[key]+size > maxPerTo {
		return nil, ErrMailboxFull
	}
	if otherUsed+s.total+s.reserved+size > diskLimit {
		return nil, ErrServerFull
	}
	s.perTo[key] += size
	s.reserved += size
	return &Reservation{s: s, to: key, size: size}, nil
}

// release 는 예약을 푼다. commit 이면 파일 합계에 더한다. 잠금은 부르는 쪽이 쥔다.
func (r *Reservation) release(commit bool) {
	s := r.s
	s.reserved -= r.size
	if n := s.perTo[r.to] - r.size; n <= 0 {
		delete(s.perTo, r.to)
	} else {
		s.perTo[r.to] = n
	}
	if commit {
		s.total += r.size
	}
}

// Commit 은 save(행 저장)를 잠금을 쥔 채로 부르고, 성공하면 예약을 파일 합계로 옮긴다.
// 행 저장과 예약 풀기가 한 잠금 안에서 일어나므로, 다른 올리기의 Reserve(Measure)는
// "행도 예약도 있음"(두 번 셈)이나 "둘 다 없음"(덜 셈)을 보지 않는다.
// save 가 실패하면 예약은 그대로 두고 오류를 돌려준다(부르는 쪽이 Release).
func (r *Reservation) Commit(save func() error) error {
	if r == nil || r.done {
		return errors.New("blob: 이미 끝난 예약")
	}
	s := r.s
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := save(); err != nil {
		return err
	}
	r.done = true
	r.release(true)
	return nil
}

// Release 는 실패했을 때 예약을 돌려준다. Commit 이 성공한 뒤에는 아무것도 하지 않는다.
func (r *Reservation) Release() {
	if r == nil || r.done {
		return
	}
	r.done = true
	r.s.mu.Lock()
	defer r.s.mu.Unlock()
	r.release(false)
}

// readErr 는 읽는 쪽(요청 본문)의 오류를 표시한다(쓰는 쪽 = 디스크 오류와 구분).
type readErr struct{ error }

type taggedReader struct{ r io.Reader }

func (t taggedReader) Read(p []byte) (int, error) {
	n, err := t.r.Read(p)
	if err != nil && err != io.EOF {
		err = readErr{err}
	}
	return n, err
}

// Write 는 src 에서 정확히 size 바이트를 읽어 새 무작위 ID 의 파일로 둔다.
// 바이트 수가 size 와 다르면(짧게 끝남·끊김·더 많음) ErrLengthMismatch. 실패하면 임시 파일을 지운다.
// 성공하면 파일은 제자리에 있고, 부르는 쪽이 행을 저장한다(실패하면 Remove).
func (s *Store) Write(id []byte, src io.Reader, size int64) (err error) {
	dst, ok := s.path(id)
	if !ok {
		return errors.New("blob: ID 길이가 틀림")
	}
	f, err := os.CreateTemp(s.tmp, "up-*")
	if err != nil {
		return fmt.Errorf("blob 임시 파일: %w", err)
	}
	tmpName := f.Name()
	defer func() {
		if err != nil {
			f.Close()
			os.Remove(tmpName)
		}
	}()
	// CreateTemp 는 0600 으로 만든다. umask 와 상관없이 한 번 더 맞춘다.
	if err := f.Chmod(0o600); err != nil {
		return fmt.Errorf("blob 임시 파일 권한: %w", err)
	}
	n, err := io.CopyN(f, taggedReader{src}, size)
	if err != nil {
		var re readErr
		if errors.Is(err, io.EOF) || errors.As(err, &re) {
			return ErrLengthMismatch
		}
		return fmt.Errorf("blob 쓰기: %w", err)
	}
	if n != size {
		return ErrLengthMismatch
	}
	// 더 남아 있으면 길이가 틀린 것이다(보통 서버가 Content-Length 만큼만 넘겨 주므로 바로 EOF).
	var one [1]byte
	if m, _ := src.Read(one[:]); m > 0 {
		return ErrLengthMismatch
	}
	if err := f.Sync(); err != nil {
		return fmt.Errorf("blob fsync: %w", err)
	}
	if err := f.Close(); err != nil {
		return fmt.Errorf("blob 닫기: %w", err)
	}
	if err := os.Rename(tmpName, dst); err != nil {
		return fmt.Errorf("blob 이름 바꾸기: %w", err)
	}
	if err := syncDir(s.dir); err != nil {
		os.Remove(dst)
		return err
	}
	return nil
}

// Open 은 blob 파일을 읽으려고 연다. 없으면 fs.ErrNotExist.
func (s *Store) Open(id []byte) (*os.File, error) {
	p, ok := s.path(id)
	if !ok {
		return nil, fs.ErrNotExist
	}
	return os.Open(p)
}

// Remove 는 blob 파일들을 지운다(행 삭제를 커밋한 뒤에 부른다). 없으면 조용히 넘어간다.
// 파일 내용을 덮어쓰지는 않는다: SD 카드는 덮어써도 옛 블록이 남고, 내용은 끝단 암호문이다.
func (s *Store) Remove(ids [][]byte) {
	var freed int64
	failed := 0
	for _, id := range ids {
		p, ok := s.path(id)
		if !ok {
			continue
		}
		info, err := os.Lstat(p)
		if err != nil {
			continue
		}
		if err := os.Remove(p); err != nil {
			failed++
			continue
		}
		if info.Mode().IsRegular() {
			freed += info.Size()
		}
	}
	if failed > 0 {
		s.log.Error("blob 파일 지우기 오류", "개수", failed)
	}
	if freed > 0 {
		s.mu.Lock()
		// 0 아래로 자르지 않는다: 행 저장과 Commit 사이에 기기가 지워져 파일이 먼저 지워지면
		// 잠깐 음수가 됐다가 Commit 이 더해 맞아진다.
		s.total -= freed
		s.mu.Unlock()
	}
}

// Discard 는 Write 로 제자리에 둔 파일을 행을 저장하지 못했을 때 지운다.
// 아직 합계(Commit)에 더하지 않은 파일이라 합계를 건드리지 않는다.
func (s *Store) Discard(id []byte) {
	if p, ok := s.path(id); ok {
		if err := os.Remove(p); err != nil && !errors.Is(err, fs.ErrNotExist) {
			s.log.Error("blob 파일 지우기 오류", "개수", 1)
		}
	}
}

// TmpCount 는 tmp 폴더 안 항목 수다(시험용).
func (s *Store) TmpCount() int {
	e, _ := os.ReadDir(s.tmp)
	return len(e)
}

// Dir 는 blob 폴더다(시험용).
func (s *Store) Dir() string { return s.dir }

// syncDir 은 폴더의 이름 바꾸기·지우기를 디스크에 확정한다.
func syncDir(dir string) error {
	d, err := os.Open(dir)
	if err != nil {
		return fmt.Errorf("blob 폴더 열기: %w", err)
	}
	defer d.Close()
	if err := d.Sync(); err != nil {
		return fmt.Errorf("blob 폴더 fsync: %w", err)
	}
	return nil
}
