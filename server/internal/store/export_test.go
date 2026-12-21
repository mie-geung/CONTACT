package store

import "context"

// 테스트에서만: S1a 에는 초대·blob 만들기 함수가 없으므로(S1b), "기기 삭제가 관련 행을 모두 지움"을
// 확인하려고 행만 직접 넣는다.
func (s *Store) insertInvite(ctx context.Context, id, owner []byte, expiresAt int64) error {
	_, err := s.w.ExecContext(ctx, `INSERT INTO invites (id, owner_id, expires_at) VALUES (?, ?, ?)`, id, owner, expiresAt)
	return err
}

func (s *Store) insertBlobRow(ctx context.Context, id, to []byte, size, expiresAt int64) error {
	_, err := s.w.ExecContext(ctx, `INSERT INTO blobs (id, to_id, size, expires_at) VALUES (?, ?, ?, ?)`, id, to, size, expiresAt)
	return err
}
