package store

import (
	"bytes"
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/binary"
	"errors"
	"time"
)

// SeqStartMax 는 새 기기의 seq 시작 값 상한(제외)이다: 1 ≤ 시작 < 2^40.
// 2^53 보다 훨씬 작아 어느 언어의 정수(Dart·JS 포함)로도 안전하다.
const SeqStartMax = int64(1) << 40

// randomSeqStart 는 새 기기의 next_seq 시작 값을 crypto/rand 로 고른다(1 이상 2^40 미만).
// 서버 DB 를 누가 보더라도 "이 기기가 지금까지 받은 봉투 수"를 알 수 없게 한다(PROTOCOL 3.2).
func randomSeqStart() int64 {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic("store: 난수를 만들 수 없음")
	}
	// 아래 40비트만 쓴다(2^40 은 2의 거듭제곱이라 치우침이 없음). 0 이 나오면 1.
	v := int64(binary.BigEndian.Uint64(b[:]) & uint64(SeqStartMax-1))
	if v == 0 {
		v = 1
	}
	return v
}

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
	if _, err := tx.ExecContext(ctx, `INSERT INTO devices (id, sign_pub, delivery_hash, last_seen_day, next_seq) VALUES (?, ?, ?, ?, ?)`, id, signPub, deliveryHash, day, randomSeqStart()); err != nil {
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

// SetPush 는 알림 토큰을 넣는다(PUT /v1/devices/me/push).
//
// 같은 트랜잭션에서 같은 토큰을 가진 다른 기기의 토큰은 지운다(종류 상관없이, S10a).
// 까닭: iPhone 은 앱을 지우고 다시 깔아도 APNs 토큰이 같을 수 있다. 그러면 90일 동안 남는 옛 기기 ID 로
// 오는 봉투 때문에 새로 깐 앱에 읽을 수 없는 "새 메시지" 알림이 뜬다. 찾기는 색인 devices_push_token(판 3)을 탄다.
// 토큰을 아는 다른 기기가 이것으로 남의 알림을 끌 수 있으나, 토큰은 서버가 어디에도 내주지 않아 받아들인다(PROTOCOL 3.2).
func (s *Store) SetPush(ctx context.Context, id []byte, kind, token string) error {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, `UPDATE devices SET push_kind = NULL, push_token = NULL WHERE push_token = ? AND id <> ?`, token, id); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE devices SET push_kind = ?, push_token = ? WHERE id = ?`, kind, token, id); err != nil {
		return err
	}
	return tx.Commit()
}

// ClearPushIf 는 기기의 알림 토큰이 지금도 (kind, token) 그대로일 때만 지운다(S10a).
// 알림 서비스가 "이 토큰은 무효"라고 답하는 사이 앱이 새 토큰을 넣었으면 새 토큰은 남긴다.
// 지웠으면 true.
func (s *Store) ClearPushIf(ctx context.Context, id []byte, kind, token string) (bool, error) {
	res, err := s.w.ExecContext(ctx, `UPDATE devices SET push_kind = NULL, push_token = NULL WHERE id = ? AND push_kind = ? AND push_token = ?`, id, kind, token)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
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
	return s.deleteDevice(ctx, id, nil)
}

// deleteDevice 는 기기를 지운다. beforeDay 가 있으면 last_seen_day < *beforeDay 일 때만 지운다.
func (s *Store) deleteDevice(ctx context.Context, id []byte, beforeDay *int64) (deleted bool, blobIDs [][]byte, err error) {
	tx, err := s.w.BeginTx(ctx, nil)
	if err != nil {
		return false, nil, err
	}
	defer tx.Rollback()
	if beforeDay != nil {
		var one int
		err := tx.QueryRowContext(ctx, `SELECT 1 FROM devices WHERE id = ? AND last_seen_day < ?`, id, *beforeDay).Scan(&one)
		if errors.Is(err, sql.ErrNoRows) {
			return false, nil, nil // 그 사이 활동했거나 이미 없음
		}
		if err != nil {
			return false, nil, err
		}
	}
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

// DeleteInactiveDevice 는 기기가 아직도 오래 안 쓴 상태(last_seen_day < beforeDay)일 때만 DeleteDevice 와 같이 지운다.
// 청소가 InactiveDevices 로 고른 뒤 그 사이 기기가 요청을 해서 last_seen_day 가 바뀌었으면 지우지 않는다
// (같은 트랜잭션 안에서 다시 확인 — S1a 넓은 검정 8번).
func (s *Store) DeleteInactiveDevice(ctx context.Context, id []byte, beforeDay int64) (deleted bool, blobIDs [][]byte, err error) {
	return s.deleteDevice(ctx, id, &beforeDay)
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
	Seq       int64 // 받는 기기 안의 번호(rseq, PROTOCOL 3.2)
	ID        []byte
	Body      []byte
	ServerTS  int64
	ExpiresAt int64
}

// InsertEnvelope 는 봉투를 저장하고 seq(받는 기기 안의 번호 rseq)를 돌려준다.
// 받는 기기가 없으면(그 사이 지워짐) ErrUnknownRecipient, 살아 있는 대기 봉투가 maxPending 개이거나
// 대기 봉투 body 합계 + 이번 body 가 maxPendingBytes 를 넘으면 ErrMailboxFull,
// 그다음 diskFull(부르는 쪽이 트랜잭션 밖에서 잰 디스크 한도 초과)이면 ErrServerFull — 이 순서(PROTOCOL 3.2).
// maxPendingBytes ≤ 0 이면 바이트 한도를 보지 않는다.
func (s *Store) InsertEnvelope(ctx context.Context, to, id, body []byte, serverTS, expiresAt int64, maxPending int, maxPendingBytes int64, diskFull bool) (int64, error) {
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
	// 개수와 body 바이트 합계를 함께 센다(length() 는 BLOB 내용을 읽지 않고 크기만 본다).
	var n int
	var pendingBytes int64
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*), COALESCE(SUM(length(body)), 0) FROM envelopes WHERE to_id = ? AND expires_at > ?`, to, serverTS).Scan(&n, &pendingBytes); err != nil {
		return 0, err
	}
	if n >= maxPending {
		return 0, ErrMailboxFull
	}
	if maxPendingBytes > 0 && pendingBytes+int64(len(body)) > maxPendingBytes {
		return 0, ErrMailboxFull
	}
	if diskFull {
		return 0, ErrServerFull
	}
	// 받는 기기의 번호를 하나 늘리고 그 값을 이 봉투의 seq 로 쓴다(같은 트랜잭션 — 줄지 않고 겹치지 않음).
	var rseq int64
	if err := tx.QueryRowContext(ctx, `UPDATE devices SET next_seq = next_seq + 1 WHERE id = ? RETURNING next_seq`, to).Scan(&rseq); err != nil {
		return 0, err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO envelopes (id, to_id, body, server_ts, expires_at, rseq) VALUES (?, ?, ?, ?, ?, ?)`, id, to, body, serverTS, expiresAt, rseq); err != nil {
		return 0, err
	}
	return rseq, tx.Commit()
}

// FetchEnvelopes 는 받는 사람 to 의 살아 있는 봉투를 seq(rseq) > after 부터 limit 개 돌려준다.
// more 는 그 뒤에 더 있는지다.
// maxBytes > 0 이면 body 합계가 maxBytes 를 넘지 않을 만큼만 담는다(첫 봉투 하나는 크기와 상관없이 담음).
// 남은 것이 있으면 more=true — 한 번의 가져오기가 메모리를 크게 잡지 않게(S1a 넓은 검정 1번).
func (s *Store) FetchEnvelopes(ctx context.Context, to []byte, after int64, limit int, now int64, maxBytes int64) ([]Envelope, bool, error) {
	rows, err := s.r.QueryContext(ctx,
		`SELECT rseq, id, body, server_ts, expires_at FROM envelopes
		 WHERE to_id = ? AND rseq > ? AND expires_at > ?
		 ORDER BY rseq ASC LIMIT ?`, to, after, now, limit+1)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	out := make([]Envelope, 0, min(limit, 16))
	more := false
	var total int64
	for rows.Next() {
		if len(out) == limit {
			more = true
			break
		}
		var e Envelope
		if err := rows.Scan(&e.Seq, &e.ID, &e.Body, &e.ServerTS, &e.ExpiresAt); err != nil {
			return nil, false, err
		}
		if maxBytes > 0 && len(out) > 0 && total+int64(len(e.Body)) > maxBytes {
			more = true // 이번 봉투는 다음 페이지로
			break
		}
		total += int64(len(e.Body))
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
