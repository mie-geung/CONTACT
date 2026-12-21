package store

import (
	"context"
	"log/slog"
	"sync"
	"time"

	"github.com/mie-geung/contact/server/internal/clock"
)

// 청소 주기(PROTOCOL 3.2, S1 명세).
const (
	CleanupEvery    = 30 * time.Second // 만료 봉투 지우기
	CheckpointEvery = 10 * time.Minute // WAL 정리
	InactiveDays    = 90               // 이만큼 안 쓴 기기는 지움
)

// Cleaner 는 만료된 것을 지우는 청소부다. 시각은 모두 Clock 에서 읽는다.
type Cleaner struct {
	Store *Store
	Clock clock.Clock
	// OnDeviceDeleted 는 오래 안 쓴 기기를 지운 뒤(커밋 뒤) 기기마다 불린다(S1b: ws 닫기·blob 파일 삭제).
	OnDeviceDeleted func(id []byte, blobIDs [][]byte)
	// OnBlobsDeleted 는 만료 blob 행을 지운 뒤(커밋 뒤) 불린다: 파일을 지운다(S1b).
	OnBlobsDeleted func(blobIDs [][]byte)
	Log            *slog.Logger

	mu             sync.Mutex
	lastCheckpoint time.Time
	lastPurgeDay   int64
	purgedOnce     bool
}

// CleanupResult 는 한 번 청소한 결과(개수만)다.
type CleanupResult struct {
	Envelopes    int64
	Blobs        int
	Invites      int64
	Devices      int
	Checkpointed bool
}

// CleanupOnce 는 지금(now) 해야 할 청소를 한 번 한다. 테스트는 루프 대신 이것을 직접 부른다.
//   - 늘: 만료 봉투 삭제, 만료 blob 행 삭제(커밋 뒤 파일 삭제), 만료 초대 삭제
//   - 날짜가 바뀌었으면(처음 한 번 포함): last_seen_day 가 90일 지난 기기 삭제
//   - 마지막 checkpoint 뒤 10분이 지났으면(처음 한 번 포함): wal_checkpoint(TRUNCATE)
func (c *Cleaner) CleanupOnce(ctx context.Context, now time.Time) (CleanupResult, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var res CleanupResult
	n, err := c.Store.DeleteExpiredEnvelopes(ctx, now.UnixMilli())
	if err != nil {
		return res, err
	}
	res.Envelopes = n

	blobIDs, err := c.Store.DeleteExpiredBlobs(ctx, now.UnixMilli())
	if err != nil {
		return res, err
	}
	res.Blobs = len(blobIDs)
	if len(blobIDs) > 0 && c.OnBlobsDeleted != nil {
		c.OnBlobsDeleted(blobIDs)
	}
	inv, err := c.Store.DeleteExpiredInvites(ctx, now.UnixMilli())
	if err != nil {
		return res, err
	}
	res.Invites = inv

	day := Day(now)
	if !c.purgedOnce || day != c.lastPurgeDay {
		before := day - InactiveDays
		ids, err := c.Store.InactiveDevices(ctx, before)
		if err != nil {
			return res, err
		}
		for _, id := range ids {
			// 고른 뒤 그 사이 활동한 기기는 지우지 않는다(트랜잭션 안에서 다시 확인).
			deleted, blobIDs, err := c.Store.DeleteInactiveDevice(ctx, id, before)
			if err != nil {
				return res, err
			}
			if deleted {
				res.Devices++
				if c.OnDeviceDeleted != nil {
					c.OnDeviceDeleted(id, blobIDs)
				}
			}
		}
		c.purgedOnce = true
		c.lastPurgeDay = day
	}

	if c.lastCheckpoint.IsZero() || now.Sub(c.lastCheckpoint) >= CheckpointEvery || now.Before(c.lastCheckpoint) {
		if err := c.Store.Checkpoint(ctx); err == nil {
			res.Checkpointed = true
			c.lastCheckpoint = now
		} else if c.Log != nil {
			// 읽는 중인 연결이 있으면 끝까지 못 할 수 있다. 다음 차례에 다시 한다.
			c.Log.Warn("청소: checkpoint 를 끝내지 못함")
		}
	}
	return res, nil
}

// Run 은 ctx 가 끝날 때까지 30초마다 CleanupOnce 를 부른다. 시작하자마자 한 번 한다.
func (c *Cleaner) Run(ctx context.Context) {
	t := time.NewTicker(CleanupEvery)
	defer t.Stop()
	for {
		c.runOnce(ctx)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func (c *Cleaner) runOnce(ctx context.Context) {
	if ctx.Err() != nil {
		return
	}
	res, err := c.CleanupOnce(ctx, c.Clock.Now())
	if c.Log == nil {
		return
	}
	if err != nil {
		if ctx.Err() == nil {
			c.Log.Error("청소 오류")
		}
		return
	}
	if res.Envelopes > 0 || res.Devices > 0 || res.Blobs > 0 || res.Invites > 0 {
		// 개수만 남긴다(ID·내용 없음).
		c.Log.Info("청소", "envelopes", res.Envelopes, "blobs", res.Blobs, "invites", res.Invites, "devices", res.Devices)
	}
}
