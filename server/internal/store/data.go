package store

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"time"
)

// Day 는 UTC 날짜를 정수(1970-01-01 부터 지난 날 수)로 바꾼다. last_seen_day 에 쓴다.
func Day(t time.Time) int64 {
	sec := t.UTC().Unix()
	d := sec / 86400
	if sec < 0 && sec%86400 != 0 {
		d--
	}
	return d
}

// Device 는 devices 표 한 줄이다(알림 토큰은 S10 에서 쓴다).
type Device struct {
	ID           []byte
	SignPub      []byte
	DeliveryHash []byte
}

// RegisterDevice 는 기기를 등록한다. 이미 같은 열쇠로 있으면 delivery_hash 와 last_seen_day 를 새 값으로 바꾼다.
// 새로 만들었으면 created=true. 등록 기기 수가 maxDevices 에 닿았으면 ErrServerFull.
// 같은 ID 에 다른 열쇠가 이미 있으면 ErrKeyMismatch(SHA-256 앞 16바이트가 겹치는 일, 사실상 없음).
func (s *Store) RegisterDevice(ctx context.Context, id, signPub, deliveryHash []byte, day int64, maxDevices int) (created bool, err error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()
	var old []byte
	err = tx.QueryRowContext(ctx, `SELECT sign_pub FROM devices WHERE id = ?`, id).Scan(&old)
	switch {
	case err == nil:
		if !bytes.Equal(old, signPub) {
			return false, ErrKeyMismatch
		}
		if _, err := tx.ExecContext(ctx, `UPDATE devices SET delivery_hash = ?, last_seen_day = ? WHERE id = ?`, deliveryHash, day, id); err != nil {
			return false, err
		}
		return false, tx.Commit()
	case errors.Is(err, sql.ErrNoRows):
	default:
		return false, err
	}
	var n int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM devices`).Scan(&n); err != nil {
		return false, err
	}
	if n >= maxDevices {
		return false, ErrServerFull
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO devices (id, sign_pub, delivery_hash, last_seen_day) VALUES (?, ?, ?, ?)`, id, signPub, deliveryHash, day); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// GetDevice 는 기기를 찾는다. 없으면 (nil, nil).
func (s *Store) GetDevice(ctx context.Context, id []byte) (*Device, error) {
	d := &Device{}
	err := s.r.QueryRowContext(ctx, `SELECT id, sign_pub, delivery_hash FROM devices WHERE id = ?`, id).Scan(&d.ID, &d.SignPub, &d.DeliveryHash)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return d, nil
}

// TouchLastSeen 은 last_seen_day 를 덮어쓴다(날짜 하나만, 기록이 쌓이지 않음).
func (s *Store) TouchLastSeen(ctx context.Context, id []byte, day int64) error {
	_, err := s.w.ExecContext(ctx, `UPDATE devices SET last_seen_day = ? WHERE id = ? AND last_seen_day <> ?`, day, id, day)
	return err
}

// LastSeenDay 는 기기의 last_seen_day 를 읽는다(테스트용). 없으면 -1.
func (s *Store) LastSeenDay(ctx context.Context, id []byte) (int64, error) {
	var d int64
	err := s.r.QueryRowContext(ctx, `SELECT last_seen_day FROM devices WHERE id = ?`, id).Scan(&d)
	if errors.Is(err, sql.ErrNoRows) {
		return -1, nil
	}
	return d, err
}

// SetPush 는 알림 토큰을 넣는다(S10 이 씀).
func (s *Store) SetPush(ctx context.Context, id []byte, kind, token string) error {
	_, err := s.w.ExecContext(ctx, `UPDATE devices SET push_kind = ?, push_token = ? WHERE id = ?`, kind, token, id)
	return err
}

// ClearPush 는 알림 토큰을 지운다.
func (s *Store) ClearPush(ctx context.Context, id []byte) error {
	_, err := s.w.ExecContext(ctx, `UPDATE devices SET push_kind = NULL, push_token = NULL WHERE id = ?`, id)
	return err
}

// Push 는 알림 토큰을 읽는다(테스트·S10 용). 없으면 빈 문자열.
func (s *Store) Push(ctx context.Context, id []byte) (kind, token string, err error) {
	var k, t sql.NullString
	err = s.r.QueryRowContext(ctx, `SELECT push_kind, push_token FROM devices WHERE id = ?`, id).Scan(&k, &t)
	if errors.Is(err, sql.ErrNoRows) {
		return "", "", nil
	}
	return k.String, t.String, err
}

// DeleteDevice 는 기기와 관련된 모든 행(받을 봉투·받을 blob 행·만든 초대·알림 토큰)을 한 트랜잭션으로 지운다.
// blob 파일은 트랜잭션 밖에서 지워야 하므로(S1b) 지운 blob ID 를 돌려준다.
func (s *Store) DeleteDevice(ctx context.Context, id []byte) (deleted bool, blobIDs [][]byte, err error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return false, nil, err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `SELECT id FROM blobs WHERE to_id = ?`, id)
	if err != nil {
		return false, nil, err
	}
	for rows.Next() {
		var b []byte
		if err := rows.Scan(&b); err != nil {
			rows.Close()
			return false, nil, err
		}
		blobIDs = append(blobIDs, b)
	}
	if err := rows.Close(); err != nil {
		return false, nil, err
	}
	for _, q := range []string{
		`DELETE FROM envelopes WHERE to_id = ?`,
		`DELETE FROM blobs WHERE to_id = ?`,
		`DELETE FROM invites WHERE owner_id = ?`,
	} {
		if _, err := tx.ExecContext(ctx, q, id); err != nil {
			return false, nil, err
		}
	}
	res, err := tx.ExecContext(ctx, `DELETE FROM devices WHERE id = ?`, id)
	if err != nil {
		return false, nil, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, nil, err
	}
	if err := tx.Commit(); err != nil {
		return false, nil, err
	}
	return n > 0, blobIDs, nil
}

// InactiveDevices 는 last_seen_day 가 beforeDay 보다 이른 기기 ID 를 돌려준다.
func (s *Store) InactiveDevices(ctx context.Context, beforeDay int64) ([][]byte, error) {
	rows, err := s.r.QueryContext(ctx, `SELECT id FROM devices WHERE last_seen_day < ?`, beforeDay)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids [][]byte
	for rows.Next() {
		var id []byte
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// ---------------------------------------------------------------------------
// 봉투

// Envelope 는 envelopes 표 한 줄이다.
type Envelope struct {
	Seq       int64
	ID        []byte
	Body      []byte
	ServerTS  int64
	ExpiresAt int64
}

// InsertEnvelope 는 봉투를 저장하고 seq 를 돌려준다.
// 받는 기기가 없으면(그 사이 지워짐) ErrUnknownRecipient, 살아 있는 대기 봉투가 maxPending 개면 ErrMailboxFull,
// 그다음 diskFull(부르는 쪽이 트랜잭션 밖에서 잰 디스크 한도 초과)이면 ErrServerFull — 이 순서(PROTOCOL 3.2).
func (s *Store) InsertEnvelope(ctx context.Context, to, id, body []byte, serverTS, expiresAt int64, maxPending int, diskFull bool) (int64, error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	var one int
	err = tx.QueryRowContext(ctx, `SELECT 1 FROM devices WHERE id = ?`, to).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrUnknownRecipient
	}
	if err != nil {
		return 0, err
	}
	var n int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM envelopes WHERE to_id = ? AND expires_at > ?`, to, serverTS).Scan(&n); err != nil {
		return 0, err
	}
	if n >= maxPending {
		return 0, ErrMailboxFull
	}
	if diskFull {
		return 0, ErrServerFull
	}
	res, err := tx.ExecContext(ctx, `INSERT INTO envelopes (id, to_id, body, server_ts, expires_at) VALUES (?, ?, ?, ?, ?)`, id, to, body, serverTS, expiresAt)
	if err != nil {
		return 0, err
	}
	seq, err := res.LastInsertId()
	if err != nil {
		return 0, err
	}
	return seq, tx.Commit()
}

// FetchEnvelopes 는 받는 사람 to 의 살아 있는 봉투를 seq > after 부터 limit 개 돌려준다.
// more 는 그 뒤에 더 있는지다.
func (s *Store) FetchEnvelopes(ctx context.Context, to []byte, after int64, limit int, now int64) ([]Envelope, bool, error) {
	rows, err := s.r.QueryContext(ctx,
		`SELECT seq, id, body, server_ts, expires_at FROM envelopes
		 WHERE to_id = ? AND seq > ? AND expires_at > ?
		 ORDER BY seq ASC LIMIT ?`, to, after, now, limit+1)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	out := make([]Envelope, 0, limit)
	more := false
	for rows.Next() {
		if len(out) == limit {
			more = true
			break
		}
		var e Envelope
		if err := rows.Scan(&e.Seq, &e.ID, &e.Body, &e.ServerTS, &e.ExpiresAt); err != nil {
			return nil, false, err
		}
		out = append(out, e)
	}
	return out, more, rows.Err()
}

// AckEnvelopes 는 to 가 받은 봉투 중 ids 에 있는 것을 지운다. 남의 것·없는 ID 는 조용히 무시.
// 같은 ID 가 여러 번 있어도 한 번만 센다.
func (s *Store) AckEnvelopes(ctx context.Context, to []byte, ids [][]byte) (int64, error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	stmt, err := tx.PrepareContext(ctx, `DELETE FROM envelopes WHERE to_id = ? AND id = ?`)
	if err != nil {
		return 0, err
	}
	defer stmt.Close()
	var total int64
	for _, id := range ids {
		res, err := stmt.ExecContext(ctx, to, id)
		if err != nil {
			return 0, err
		}
		n, err := res.RowsAffected()
		if err != nil {
			return 0, err
		}
		total += n
	}
	return total, tx.Commit()
}

// DeleteExpiredEnvelopes 는 만료된(expires_at ≤ now) 봉투를 지운다.
func (s *Store) DeleteExpiredEnvelopes(ctx context.Context, now int64) (int64, error) {
	res, err := s.w.ExecContext(ctx, `DELETE FROM envelopes WHERE expires_at <= ?`, now)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// CountEnvelopes 는 표에 남은 봉투 수(만료 포함)다(테스트용).
func (s *Store) CountEnvelopes(ctx context.Context) (int, error) {
	var n int
	err := s.r.QueryRowContext(ctx, `SELECT COUNT(*) FROM envelopes`).Scan(&n)
	return n, err
}

// CountRows 는 기기 하나와 관련된 행 수를 표별로 센다(테스트용).
func (s *Store) CountRows(ctx context.Context, id []byte) (devices, envelopes, blobs, invites int, err error) {
	q := func(sqlText string, dst *int) {
		if err == nil {
			err = s.r.QueryRowContext(ctx, sqlText, id).Scan(dst)
		}
	}
	q(`SELECT COUNT(*) FROM devices WHERE id = ?`, &devices)
	q(`SELECT COUNT(*) FROM envelopes WHERE to_id = ?`, &envelopes)
	q(`SELECT COUNT(*) FROM blobs WHERE to_id = ?`, &blobs)
	q(`SELECT COUNT(*) FROM invites WHERE owner_id = ?`, &invites)
	return
}
