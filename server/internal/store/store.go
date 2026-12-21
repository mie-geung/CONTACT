// Package store 는 SQLite 저장소다(PROTOCOL 3.3: 표 4개, 그 밖에는 아무것도 저장하지 않음).
//
// 쓰기는 연결 하나(*sql.DB, 최대 1개)로만 하고 읽기는 따로(query_only, 최대 4개) 한다.
// 모든 SQL 은 매개변수(?)로 값을 넣는다. 문자열을 이어 붙여 SQL 을 만들지 않는다.
// 트랜잭션 안에서는 파일 입출력·네트워크를 하지 않는다.
package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"strings"

	_ "modernc.org/sqlite" // SQLite 드라이버(cgo 없음)
)

// SchemaVersion 은 지금 코드가 아는 DB 판(PRAGMA user_version)이다.
// 판 1: 표 4개(S1a). 판 2: 받는 사람별 seq(devices.next_seq, envelopes.rseq — S1b 계획 확인).
// 판 3: 알림 토큰 색인 devices(push_token)(S10a 넓은 검정 2번).
const SchemaVersion = 3

// 오류.
var (
	ErrServerFull       = errors.New("store: 서버가 가득 참")
	ErrMailboxFull      = errors.New("store: 받는 사람 대기함이 가득 참")
	ErrUnknownRecipient = errors.New("store: 받는 사람 없음")
	ErrKeyMismatch      = errors.New("store: 같은 ID 에 다른 열쇠")
	ErrNewerSchema      = errors.New("store: 이 서버보다 새 판의 DB")
	ErrConflict         = errors.New("store: 다른 기기의 초대 ID")
	ErrTooManyInvites   = errors.New("store: 살아 있는 초대가 너무 많음")
)

// Store 는 열린 DB 다.
type Store struct {
	path string
	w    *sql.DB // 쓰기(연결 1개)
	r    *sql.DB // 읽기(query_only, 최대 4개)
}

// dsn 은 modernc.org/sqlite 연결 문자열을 만든다. 모든 연결에 같은 pragma 를 건다.
//   - journal_mode(WAL): 읽기와 쓰기가 서로 막지 않게
//   - secure_delete(1): 지운 내용을 0으로 덮어씀(만료·확인 뒤 파일에 흔적이 남지 않게)
//   - foreign_keys(1): 없는 기기에 봉투가 들어가지 않게
//   - busy_timeout(5000): 잠겨 있으면 5초까지 기다림
//   - _txlock=immediate: 트랜잭션을 시작할 때 바로 쓰기 잠금(중간에 잠금 실패로 꼬이지 않게)
func dsn(path string, readOnly bool) string {
	q := url.Values{}
	q.Add("_pragma", "journal_mode(WAL)")
	q.Add("_pragma", "secure_delete(1)")
	q.Add("_pragma", "foreign_keys(1)")
	q.Add("_pragma", "busy_timeout(5000)")
	if readOnly {
		q.Add("_pragma", "query_only(1)")
	}
	q.Set("_txlock", "immediate")
	// "file:" 로 시작하지 않는 보통 경로 형식: 드라이버가 '?' 뒤를 떼어 내고 파일 이름만 SQLite 에 넘긴다.
	// 그래서 경로에 '?' 가 있으면 안 된다(Open 이 거절).
	return path + "?" + q.Encode()
}

// Open 은 path 의 DB 를 열고(없으면 0600 으로 만들고) 표를 만든다.
func Open(ctx context.Context, path string) (*Store, error) {
	if path == "" || strings.ContainsAny(path, "?#") || strings.HasPrefix(path, "file:") || path == ":memory:" {
		return nil, fmt.Errorf("DB 경로 %q 는 쓸 수 없습니다('?'·'#'·file:·:memory: 불가)", path)
	}
	// 파일을 먼저 0600 으로 만들어 둔다. SQLite 는 -wal·-shm 파일을 DB 파일과 같은 권한으로 만든다.
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, fmt.Errorf("DB 파일 열기: %w", err)
	}
	if err := f.Close(); err != nil {
		return nil, fmt.Errorf("DB 파일 닫기: %w", err)
	}
	// 이미 있던 파일(백업 복원·손으로 복사)이 0644 등이면 0600 으로 고친다.
	// SQLite 는 -wal·-shm 을 DB 파일 권한대로 만들므로 DB 를 먼저 고치고, 이미 있는 -wal·-shm 도 고친다(S1a 넓은 검정 7번).
	if err := tightenFileModes(path); err != nil {
		return nil, err
	}
	w, err := sql.Open("sqlite", dsn(path, false))
	if err != nil {
		return nil, fmt.Errorf("DB 열기: %w", err)
	}
	w.SetMaxOpenConns(1)
	w.SetMaxIdleConns(1)
	w.SetConnMaxLifetime(0)
	s := &Store{path: path, w: w}
	if err := s.migrate(ctx); err != nil {
		w.Close()
		return nil, err
	}
	r, err := sql.Open("sqlite", dsn(path, true))
	if err != nil {
		w.Close()
		return nil, fmt.Errorf("읽기 DB 열기: %w", err)
	}
	r.SetMaxOpenConns(4)
	r.SetMaxIdleConns(4)
	s.r = r
	if err := r.PingContext(ctx); err != nil {
		s.closeDBs()
		return nil, fmt.Errorf("읽기 DB 확인: %w", err)
	}
	return s, nil
}

// tightenFileModes 는 DB·-wal·-shm 파일 중 있는 것의 권한에 그룹·기타 비트가 있으면 0600 으로 바꾼다.
func tightenFileModes(path string) error {
	for _, p := range []string{path, path + "-wal", path + "-shm"} {
		fi, err := os.Stat(p)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return fmt.Errorf("DB 파일 권한 확인: %w", err)
		}
		if !fi.Mode().IsRegular() {
			return fmt.Errorf("DB 파일 %s 가 보통 파일이 아닙니다", p)
		}
		if fi.Mode().Perm()&0o077 != 0 {
			if err := os.Chmod(p, 0o600); err != nil {
				return fmt.Errorf("DB 파일 권한을 0600 으로 바꿀 수 없습니다: %w", err)
			}
		}
	}
	return nil
}

// Path 는 DB 파일 경로다.
func (s *Store) Path() string { return s.path }

// schemaV1 은 판 1(S1a)의 표 4개와 색인이다(PROTOCOL 3.3). 바이트 값(ID·열쇠·해시)은 BLOB 열.
// envelopes.seq 는 AUTOINCREMENT: 지워진 번호를 다시 쓰지 않는다. 판 2부터는 내부 행 번호로만 쓴다.
// 새 DB 도 판 1을 먼저 만들고 판 2 이전을 지나게 해, 이전 경로가 늘 시험된다.
var schemaV1 = []string{
	`CREATE TABLE devices (
		id            BLOB PRIMARY KEY NOT NULL,
		sign_pub      BLOB NOT NULL,
		delivery_hash BLOB NOT NULL,
		push_kind     TEXT,
		push_token    TEXT,
		last_seen_day INTEGER NOT NULL
	)`,
	`CREATE TABLE envelopes (
		seq        INTEGER PRIMARY KEY AUTOINCREMENT,
		id         BLOB NOT NULL UNIQUE,
		to_id      BLOB NOT NULL REFERENCES devices(id),
		body       BLOB NOT NULL,
		server_ts  INTEGER NOT NULL,
		expires_at INTEGER NOT NULL
	)`,
	`CREATE TABLE blobs (
		id         BLOB PRIMARY KEY NOT NULL,
		to_id      BLOB NOT NULL REFERENCES devices(id),
		size       INTEGER NOT NULL,
		expires_at INTEGER NOT NULL
	)`,
	`CREATE TABLE invites (
		id         BLOB PRIMARY KEY NOT NULL,
		owner_id   BLOB NOT NULL REFERENCES devices(id),
		expires_at INTEGER NOT NULL
	)`,
	`CREATE INDEX envelopes_to_seq ON envelopes(to_id, seq)`,
	`CREATE INDEX envelopes_expires ON envelopes(expires_at)`,
	`CREATE INDEX blobs_to ON blobs(to_id)`,
	`CREATE INDEX blobs_expires ON blobs(expires_at)`,
	`CREATE INDEX invites_expires ON invites(expires_at)`,
	`CREATE INDEX invites_owner ON invites(owner_id)`,
	`CREATE INDEX devices_last_seen ON devices(last_seen_day)`,
}

// schemaV2 는 판 1 → 2 이전이다(받는 사람별 seq, PROTOCOL 3.2).
//   - devices.next_seq: 이 기기에 마지막으로 준 번호. 봉투가 올 때마다 1씩 늘린다(줄지 않음).
//   - envelopes.rseq: 응답의 "seq". 이미 있는 봉투는 예전 서버 전체 번호를 그대로 쓴다(rseq = seq).
//   - 이미 있는 기기의 next_seq 는 지금까지 쓴 가장 큰 seq: 그 뒤 번호는 예전 번호와 겹치지 않는다.
//   - 색인 (to_id, seq) 를 지우고 (to_id, rseq) 를 UNIQUE 로 만든다.
var schemaV2 = []string{
	`ALTER TABLE devices ADD COLUMN next_seq INTEGER NOT NULL DEFAULT 0`,
	`ALTER TABLE envelopes ADD COLUMN rseq INTEGER NOT NULL DEFAULT 0`,
	`UPDATE envelopes SET rseq = seq`,
	`UPDATE devices SET next_seq = COALESCE((SELECT seq FROM sqlite_sequence WHERE name = 'envelopes'), 0)`,
	`DROP INDEX envelopes_to_seq`,
	`CREATE UNIQUE INDEX envelopes_to_rseq ON envelopes(to_id, rseq)`,
}

// schemaV3 은 판 2 → 3 이전이다(S10a).
// SetPush 가 "같은 토큰을 가진 다른 기기"를 찾을 때 devices 전체를 훑지 않게 push_token 색인을 만든다
// (전체 훑기는 쓰기 잠금을 잡은 채라 기기가 많으면 그동안 봉투 보내기 등 모든 쓰기가 기다린다).
// 토큰이 없는 기기(NULL)는 색인에 들어가지 않게 부분 색인으로.
var schemaV3 = []string{
	`CREATE INDEX devices_push_token ON devices(push_token) WHERE push_token IS NOT NULL`,
}

// migrations[i] 는 판 i → i+1 이전이다.
var migrations = [][]string{schemaV1, schemaV2, schemaV3}

// migrate 는 판(user_version)을 보고 모자란 이전을 차례로 한다(0 → 1 → 2 → 3). 판마다 한 트랜잭션.
// 코드보다 새 판이면 ErrNewerSchema(내려가는 이전은 없다).
func (s *Store) migrate(ctx context.Context) error {
	return migrateTo(ctx, s.w, SchemaVersion)
}

// migrateTo 는 판 target 까지 이전한다(시험에서 판 1 DB 를 만들 때도 씀).
func migrateTo(ctx context.Context, db *sql.DB, target int) error {
	var v int
	if err := db.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&v); err != nil {
		return fmt.Errorf("DB 판 읽기: %w", err)
	}
	if v > SchemaVersion {
		return ErrNewerSchema
	}
	for ; v < target; v++ {
		if err := migrateStep(ctx, db, v); err != nil {
			return err
		}
	}
	return nil
}

// migrateStep 은 판 from → from+1 을 한 트랜잭션으로 한다.
func migrateStep(ctx context.Context, db *sql.DB, from int) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("DB 이전 시작: %w", err)
	}
	defer tx.Rollback()
	for _, q := range migrations[from] {
		if _, err := tx.ExecContext(ctx, q); err != nil {
			return fmt.Errorf("DB 이전 %d→%d: %w", from, from+1, err)
		}
	}
	// PRAGMA 는 매개변수를 받지 않는다. 값은 코드 안 정수(판 번호)뿐이다.
	if _, err := tx.ExecContext(ctx, fmt.Sprintf(`PRAGMA user_version = %d`, from+1)); err != nil {
		return fmt.Errorf("DB 판 쓰기: %w", err)
	}
	return tx.Commit()
}

// Checkpoint 는 WAL 내용을 DB 파일에 옮기고 WAL 파일을 0 바이트로 줄인다.
func (s *Store) Checkpoint(ctx context.Context) error {
	var busy, logN, ckpt int
	if err := s.w.QueryRowContext(ctx, `PRAGMA wal_checkpoint(TRUNCATE)`).Scan(&busy, &logN, &ckpt); err != nil {
		return fmt.Errorf("checkpoint: %w", err)
	}
	if busy != 0 {
		return errors.New("checkpoint: 읽는 중인 연결이 있어 끝까지 못 함")
	}
	return nil
}

// Close 는 WAL 을 정리(checkpoint)하고 DB 를 닫는다.
func (s *Store) Close(ctx context.Context) error {
	if s.r != nil {
		// 읽기 연결을 먼저 닫아야 checkpoint 가 막히지 않는다.
		s.r.Close()
	}
	ckErr := s.Checkpoint(ctx)
	return errors.Join(ckErr, s.w.Close())
}

func (s *Store) closeDBs() {
	if s.r != nil {
		s.r.Close()
	}
	s.w.Close()
}

// Ping 은 DB 가 열려 있는지 본다(테스트용).
func (s *Store) Ping(ctx context.Context) error { return s.w.PingContext(ctx) }

// UsedBytes 는 DB 가 실제로 쓰는 바이트(빈 페이지 제외) + WAL 파일 크기다.
// DB 파일은 지워도 줄지 않으므로 파일 크기 대신 쓰는 페이지 수로 센다.
func (s *Store) UsedBytes(ctx context.Context) (int64, error) {
	var pages, free, size int64
	if err := s.r.QueryRowContext(ctx, `PRAGMA page_count`).Scan(&pages); err != nil {
		return 0, err
	}
	if err := s.r.QueryRowContext(ctx, `PRAGMA freelist_count`).Scan(&free); err != nil {
		return 0, err
	}
	if err := s.r.QueryRowContext(ctx, `PRAGMA page_size`).Scan(&size); err != nil {
		return 0, err
	}
	used := (pages - free) * size
	if fi, err := os.Stat(s.path + "-wal"); err == nil {
		used += fi.Size()
	}
	return used, nil
}
