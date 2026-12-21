package api

import (
	"errors"
	"io"
	"mime"
	"net/http"
	"strconv"
	"time"

	"github.com/mie-geung/contact/server/internal/auth"
	"github.com/mie-geung/contact/server/internal/blob"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/strict"
)

// isOctetStream 은 Content-Type 이 정확히 하나이고 application/octet-stream(매개변수 없음, 대소문자 무시)인지 본다.
func isOctetStream(h http.Header) bool {
	v := h.Values("Content-Type")
	if len(v) != 1 {
		return false
	}
	mt, params, err := mime.ParseMediaType(v[0])
	return err == nil && mt == "application/octet-stream" && len(params) == 0
}

// extendIODeadlines 는 blob 올리기·받기의 읽기·쓰기 기한을 늘린다(http.Server 의 30·60초로는 느린 회선에서 끊김).
// 기한은 소켓 기한이라 실제 시계로 정한다. httptest 기록기처럼 지원하지 않으면 그냥 넘어간다.
func (s *Server) extendIODeadlines(w http.ResponseWriter) {
	rc := http.NewResponseController(w)
	d := time.Now().Add(s.cfg.BlobIOTimeout)
	_ = rc.SetReadDeadline(d)
	_ = rc.SetWriteDeadline(d)
}

// handleBlobUpload 는 POST /v1/blobs?to=<id>&ttl=<ttl> (배달 토큰 인증, PROTOCOL 3.2·3.6).
// 순서: 429(IP 횟수) → 415(octet-stream 만) → 411/400/413(Content-Length) → 400(쿼리·토큰 헤더 형식)
// → 429(IP blob 바이트, Content-Length 로 미리 셈, 토큰이 틀려도 셈) → 404 unknown_recipient
// → 429(받는 사람: 봉투와 같은 버킷) → 예약: 507 mailbox_full → 507 server_full → 본문 읽기 → 저장.
func (s *Server) handleBlobUpload(w http.ResponseWriter, r *http.Request) {
	now := s.clk.Now()
	if ok, ra := s.limBlob.Allow(s.ipKey(r), now); !ok {
		writeRateLimited(w, ra)
		return
	}
	if !isOctetStream(r.Header) {
		WriteError(w, http.StatusUnsupportedMediaType, "unsupported_media_type")
		return
	}
	size := r.ContentLength
	switch {
	case size < 0: // Content-Length 없음(chunked 등)
		WriteError(w, http.StatusLengthRequired, "length_required")
		return
	case size == 0:
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	case size > blob.MaxSize:
		WriteError(w, http.StatusRequestEntityTooLarge, "too_large")
		return
	}
	q, err := strict.Query(r.URL.RawQuery, "to", "ttl")
	if err != nil {
		writeStrictError(w, err)
		return
	}
	to, err := strict.B64u(q["to"], 16)
	if err != nil {
		writeStrictError(w, err)
		return
	}
	ttl, err := strict.Uint(q["ttl"])
	if err != nil || !allowedTTL[ttl] {
		WriteError(w, http.StatusBadRequest, "bad_request")
		return
	}
	token, err := auth.ParseDeliveryToken(r.Header)
	if err != nil {
		writeStrictError(w, err)
		return
	}

	// IP blob 바이트(429): 본문을 읽기 전에 Content-Length 로 센다. 토큰이 틀려도 센다(보내는 IP 의 몫).
	if ok, ra := s.allowIPTiers(r, now, size, s.limBlobBytes48, s.limBlobBytes, nil); !ok {
		writeRateLimited(w, ra)
		return
	}

	dev, err := s.getDevice(r.Context(), to)
	if err != nil {
		s.internalError(w, "get_device")
		return
	}
	var hash []byte
	if dev != nil {
		hash = dev.DeliveryHash
	}
	if !auth.DeliveryMatches(token, hash) {
		WriteError(w, http.StatusNotFound, "unknown_recipient")
		return
	}
	if ok, ra := s.limEnvTo.Allow(s.keyer.Key(ratelimit.KindTo, to), now); !ok {
		writeRateLimited(w, ra)
		return
	}

	// 예약(본문을 읽기 전에, 메모리에서): 동시에 올려도 한도를 넘지 못한다.
	nowMs := now.UnixMilli()
	res, err := s.cfg.Blobs.Reserve(to, size, s.cfg.MaxBlobPerRecipient, s.cfg.DiskLimitBytes, func() (int64, int64, error) {
		committed, err := s.st.BlobBytesFor(r.Context(), to, nowMs)
		if err != nil {
			return 0, 0, err
		}
		used, err := s.st.UsedBytes(r.Context())
		return committed, used, err
	})
	switch {
	case errors.Is(err, blob.ErrMailboxFull):
		WriteError(w, http.StatusInsufficientStorage, "mailbox_full")
		return
	case errors.Is(err, blob.ErrServerFull):
		WriteError(w, http.StatusInsufficientStorage, "server_full")
		return
	case err != nil:
		s.internalError(w, "blob_reserve")
		return
	}
	defer res.Release() // Commit 했으면 아무 일도 안 함

	s.extendIODeadlines(w)
	id := randomID()
	if err := s.cfg.Blobs.Write(id, r.Body, size); err != nil {
		if errors.Is(err, blob.ErrLengthMismatch) {
			WriteError(w, http.StatusBadRequest, "bad_request")
			return
		}
		s.internalError(w, "blob_write")
		return
	}
	expiresAt := nowMs + ttl*1000
	// 행 저장은 예약 잠금 안에서(다른 올리기의 한도 계산과 엇갈리지 않게).
	if err := res.Commit(func() error { return s.st.InsertBlob(r.Context(), id, to, size, expiresAt) }); err != nil {
		s.cfg.Blobs.Discard(id)
		if errors.Is(err, store.ErrUnknownRecipient) { // 그 사이 지워진 기기
			WriteError(w, http.StatusNotFound, "unknown_recipient")
			return
		}
		s.internalError(w, "blob_insert")
		return
	}
	writeJSON(w, http.StatusCreated, struct {
		ID        string `json:"id"`
		ExpiresAt int64  `json:"expires_at"`
	}{strict.B64uEncode(id), expiresAt})
}

// blobID 는 경로의 {id} 를 16바이트로 푼다. 모양이 틀리면 ok=false(→ 404, 없는 것과 같게).
func blobID(r *http.Request) ([]byte, bool) {
	id, err := strict.B64u(r.PathValue("id"), 16)
	return id, err == nil
}

// handleBlobGet 은 GET /v1/blobs/{id} (서명). 받는 사람만, 아니면 404 not_found(남의 것·없음·만료 구분 안 함).
func (s *Server) handleBlobGet(w http.ResponseWriter, r *http.Request, req signedReq) {
	id, ok := blobID(r)
	if !ok {
		WriteError(w, http.StatusNotFound, "not_found")
		return
	}
	size, _, found, err := s.st.GetBlob(r.Context(), id, req.dev.ID, req.now.UnixMilli())
	if err != nil {
		s.internalError(w, "blob_get")
		return
	}
	if !found {
		WriteError(w, http.StatusNotFound, "not_found")
		return
	}
	f, err := s.cfg.Blobs.Open(id)
	if err != nil {
		// 행은 있는데 파일이 없음(그 사이 지워짐 등): 없는 것과 같게.
		WriteError(w, http.StatusNotFound, "not_found")
		return
	}
	defer f.Close()
	if fi, err := f.Stat(); err != nil || !fi.Mode().IsRegular() || fi.Size() != size {
		WriteError(w, http.StatusNotFound, "not_found")
		return
	}
	s.extendIODeadlines(w)
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	w.WriteHeader(http.StatusOK)
	_, _ = io.Copy(w, io.LimitReader(f, size)) // 상대가 끊었으면 더 할 일이 없다.
}

// handleBlobDelete 는 DELETE /v1/blobs/{id} (서명). 받는 사람만 지운다. 없어도 204.
// 순서: 행 삭제 커밋 → 파일 삭제(중간에 꺼지면 다음 시작 때 고아 파일로 지워짐).
func (s *Server) handleBlobDelete(w http.ResponseWriter, r *http.Request, req signedReq) {
	if id, ok := blobID(r); ok {
		deleted, err := s.st.DeleteBlob(r.Context(), id, req.dev.ID)
		if err != nil {
			s.internalError(w, "blob_delete")
			return
		}
		if deleted {
			s.cfg.Blobs.Remove([][]byte{id})
		}
	}
	w.WriteHeader(http.StatusNoContent)
}
