package store

import (
	"context"
	"database/sql"
	"errors"
)

// ---------------------------------------------------------------------------
// blob 행 (파일은 internal/blob 이 다룬다. 이 파일은 DB 행만.)

// BlobRow 는 blobs 표 한 줄이다.
type BlobRow struct {
	ID        []byte
	ToID      []byte
	Size      int64
	ExpiresAt int64
}

// InsertBlob 은 blob 행을 저장한다. 받는 기기가 없으면(그 사이 지워짐) ErrUnknownRecipient.
// 파일은 부르는 쪽이 이미 제자리에 옮겨 둔 뒤에 부른다(트랜잭션 안에서 파일 입출력을 하지 않음).
func (s *Store) InsertBlob(ctx context.Context, id, to []byte, size, expiresAt int64) error {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var one int
	err = tx.QueryRowContext(ctx, `SELECT 1 FROM devices WHERE id = ?`, to).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrUnknownRecipient
	}
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO blobs (id, to_id, size, expires_at) VALUES (?, ?, ?, ?)`, id, to, size, expiresAt); err != nil {
		return err
	}
	return tx.Commit()
}

// GetBlob 은 받는 사람 to 의 살아 있는(expires_at > now) blob 크기를 돌려준다.
// 없음·남의 것·만료를 구분하지 않고 ok=false.
func (s *Store) GetBlob(ctx context.Context, id, to []byte, now int64) (size int64, expiresAt int64, ok bool, err error) {
	err = s.r.QueryRowContext(ctx, `SELECT size, expires_at FROM blobs WHERE id = ? AND to_id = ? AND expires_at > ?`, id, to, now).Scan(&size, &expiresAt)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, 0, false, nil
	}
	if err != nil {
		return 0, 0, false, err
	}
	return size, expiresAt, true, nil
}

// DeleteBlob 은 받는 사람 to 의 blob 행을 지운다(만료 여부와 상관없이). 지웠으면 true.
// 파일은 부르는 쪽이 커밋 뒤에 지운다.
func (s *Store) DeleteBlob(ctx context.Context, id, to []byte) (bool, error) {
	res, err := s.w.ExecContext(ctx, `DELETE FROM blobs WHERE id = ? AND to_id = ?`, id, to)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

// BlobBytesFor 는 받는 사람 to 의 살아 있는 blob 크기 합계다(받는 사람별 200MiB 한도).
func (s *Store) BlobBytesFor(ctx context.Context, to []byte, now int64) (int64, error) {
	var n int64
	err := s.r.QueryRowContext(ctx, `SELECT COALESCE(SUM(size), 0) FROM blobs WHERE to_id = ? AND expires_at > ?`, to, now).Scan(&n)
	return n, err
}

// ListBlobs 는 모든 blob 행을 돌려준다(시작 때 파일과 맞춰 보기용).
func (s *Store) ListBlobs(ctx context.Context) ([]BlobRow, error) {
	rows, err := s.r.QueryContext(ctx, `SELECT id, to_id, size, expires_at FROM blobs`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []BlobRow
	for rows.Next() {
		var b BlobRow
		if err := rows.Scan(&b.ID, &b.ToID, &b.Size, &b.ExpiresAt); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// DeleteBlobRows 는 ids 의 blob 행을 지운다(시작 때 파일이 없거나 크기가 다른 행 정리용).
func (s *Store) DeleteBlobRows(ctx context.Context, ids [][]byte) error {
	if len(ids) == 0 {
		return nil
	}
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, id := range ids {
		if _, err := tx.ExecContext(ctx, `DELETE FROM blobs WHERE id = ?`, id); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// DeleteExpiredBlobs 는 만료된(expires_at ≤ now) blob 행을 지우고 지운 ID 를 돌려준다.
// 파일은 부르는 쪽이 커밋 뒤에 지운다(중간에 꺼지면 다음 시작 때 고아 파일로 지워진다).
func (s *Store) DeleteExpiredBlobs(ctx context.Context, now int64) ([][]byte, error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `DELETE FROM blobs WHERE expires_at <= ? RETURNING id`, now)
	if err != nil {
		return nil, err
	}
	var ids [][]byte
	for rows.Next() {
		var id []byte
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return ids, nil
}

// ---------------------------------------------------------------------------
// 초대

// CreateInvite 는 초대 행을 만든다(PROTOCOL 3.2).
//   - 같은 ID 가 살아 있고 주인이 같으면: 처음 expires_at 을 그대로 돌려줌(created=false, 늘리지 않음 — 멱등).
//   - 같은 ID 가 살아 있고 주인이 다르면: ErrConflict.
//   - 같은 ID 가 만료된 채 남아 있으면(청소 전): 지우고 새로 만든다.
//   - 주인의 살아 있는 초대가 이미 maxLive 개면: ErrTooManyInvites.
func (s *Store) CreateInvite(ctx context.Context, id, owner []byte, now, expiresAt int64, maxLive int) (gotExpires int64, created bool, err error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return 0, false, err
	}
	defer tx.Rollback()
	var oldOwner []byte
	var oldExp int64
	err = tx.QueryRowContext(ctx, `SELECT owner_id, expires_at FROM invites WHERE id = ?`, id).Scan(&oldOwner, &oldExp)
	switch {
	case err == nil:
		if oldExp > now {
			// 주인 비교는 비밀 값이 아니다(ID 는 서명된 요청에서 온 기기 ID).
			if string(oldOwner) == string(owner) {
				return oldExp, false, nil
			}
			return 0, false, ErrConflict
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM invites WHERE id = ?`, id); err != nil {
			return 0, false, err
		}
	case errors.Is(err, sql.ErrNoRows):
	default:
		return 0, false, err
	}
	var n int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM invites WHERE owner_id = ? AND expires_at > ?`, owner, now).Scan(&n); err != nil {
		return 0, false, err
	}
	if n >= maxLive {
		return 0, false, ErrTooManyInvites
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO invites (id, owner_id, expires_at) VALUES (?, ?, ?)`, id, owner, expiresAt); err != nil {
		return 0, false, err
	}
	return expiresAt, true, tx.Commit()
}

// ClaimInvite 는 살아 있는 초대를 지운다(한 문장 — 동시에 두 명이 와도 한 명만 true).
func (s *Store) ClaimInvite(ctx context.Context, id []byte, now int64) (bool, error) {
	res, err := s.w.ExecContext(ctx, `DELETE FROM invites WHERE id = ? AND expires_at > ?`, id, now)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n == 1, err
}

// DeleteExpiredInvites 는 만료된(expires_at ≤ now) 초대를 지운다.
func (s *Store) DeleteExpiredInvites(ctx context.Context, now int64) (int64, error) {
	res, err := s.w.ExecContext(ctx, `DELETE FROM invites WHERE expires_at <= ?`, now)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}
