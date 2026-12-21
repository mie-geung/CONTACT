package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"log/slog"
	"net"
	"net/http"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/mie-geung/contact/server/internal/api"
	"github.com/mie-geung/contact/server/internal/blob"
	"github.com/mie-geung/contact/server/internal/clock"
	"github.com/mie-geung/contact/server/internal/config"
	"github.com/mie-geung/contact/server/internal/push"
	"github.com/mie-geung/contact/server/internal/ratelimit"
	"github.com/mie-geung/contact/server/internal/store"
	"github.com/mie-geung/contact/server/internal/web"
	"github.com/mie-geung/contact/server/internal/ws"
)

// 종료 신호를 받은 뒤 처리 중인 요청을 기다려 주는 최대 시간.
const shutdownTimeout = 10 * time.Second

// 강제 종료 뒤 아직 도는 처리 함수가 끝나기를 DB 닫기 전에 기다리는 최대 시간.
const inflightWait = 5 * time.Second

// inflightCounter 는 지금 처리 중인 요청 수를 센다.
type inflightCounter struct {
	mu sync.Mutex
	n  int
}

// wrap 은 h 를 감싸 처리 중인 동안 수를 하나 올린다(panic 이 나도 defer 로 내림).
func (c *inflightCounter) wrap(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c.mu.Lock()
		c.n++
		c.mu.Unlock()
		defer func() {
			c.mu.Lock()
			c.n--
			c.mu.Unlock()
		}()
		h.ServeHTTP(w, r)
	})
}

// count 는 지금 처리 중인 요청 수다.
func (c *inflightCounter) count() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.n
}

// wait 는 처리 중인 요청이 0 이 될 때까지 timeout 까지 기다린다(10ms 간격으로 확인). 0 이 되면 true.
func (c *inflightCounter) wait(timeout time.Duration) bool {
	deadline := time.Now().Add(timeout)
	for c.count() > 0 {
		if time.Now().After(deadline) {
			return false
		}
		time.Sleep(10 * time.Millisecond)
	}
	return true
}

// errUsage 는 플래그·주소·설정 파일이 잘못됐다는 뜻이다(종료 코드 2).
var errUsage = config.ErrUsage

// defaultBuildTime 은 "적어도 이 시각 뒤에 만들어졌다"는 값이다. 빌드할 때
// -ldflags "-X main.buildTime=2026-12-21T00:00:00Z" 로 바꿀 수 있다.
// 라즈베리파이는 시계 칩(RTC)이 없어 부팅 직후 시계가 1970년 등으로 틀릴 수 있다.
// 그대로 시작하면 expires_at 이 틀리고 청소가 엉뚱하게 돌므로, 이보다 이르면 시작하지 않는다.
const defaultBuildTime = "2026-12-01T00:00:00Z"

var buildTime = ""

// minClock 은 시계가 적어도 이 시각 이후여야 한다는 값이다.
func minClock() time.Time {
	for _, v := range []string{buildTime, defaultBuildTime} {
		if t, err := time.Parse(time.RFC3339, v); err == nil {
			return t
		}
	}
	return time.Time{}
}

// listensOnAll 은 주소가 이 컴퓨터의 모든 네트워크(0.0.0.0, ::, 빈 호스트)를 뜻하는지 본다.
func listensOnAll(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return false
	}
	if host == "" {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsUnspecified()
}

// newServer 는 느린·큰 요청으로 서버가 묶이지 않게 시간·크기 제한을 건 http.Server 를 만든다.
func newServer(handler http.Handler, errorLog *log.Logger) *http.Server {
	return &http.Server{
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      60 * time.Second,
		IdleTimeout:       120 * time.Second,
		// 16KiB. Go 가 4KiB 여유를 더해 실제 한도는 약 20KiB 이고, 넘으면 Go 가 직접 431 을 보낸다
		// (이처럼 처리 함수까지 오지 않는 응답에는 공통 헤더가 없다 — PROTOCOL 3.1 예외).
		MaxHeaderBytes: 16 << 10,
		// Go 가 내부 오류를 찍는 곳. 상대 IP 가 섞일 수 있으므로 fixedErrorLog 로 고정 문구만 남긴다.
		ErrorLog: errorLog,
	}
}

// fixedErrorWriter 는 http.Server.ErrorLog 의 내용을 버리고 고정 문구 하나만 남긴다
// (Go 의 메시지에는 "http: TLS handshake error from 1.2.3.4:5678" 처럼 IP 가 들어 있을 수 있다).
type fixedErrorWriter struct{ logger *slog.Logger }

func (w fixedErrorWriter) Write(p []byte) (int, error) {
	w.logger.Warn("http 내부 오류")
	return len(p), nil
}

func fixedErrorLog(logger *slog.Logger) *log.Logger {
	return log.New(fixedErrorWriter{logger}, "", 0)
}

// runOpts 는 시험에서 바꿀 수 있는 것들이다.
type runOpts struct {
	clock    clock.Clock    // 비어 있으면 실제 시계
	ready    func(net.Addr) // 실제로 받기 시작한 주소를 알려 줌(빈 포트를 쓰는 시험용)
	notifier push.Notifier  // 비어 있으면 설정대로 push.New(알림 값이 없으면 NoopNotifier)
}

// run 은 서버를 띄우고, ctx 가 끝나거나 SIGINT·SIGTERM 을 받으면 깔끔히 멈춘다.
func run(ctx context.Context, args []string, stdout, stderr io.Writer) error {
	return runWith(ctx, args, stdout, stderr, runOpts{})
}

// runWithReady 는 run 과 같고, 실제로 받기 시작한 주소를 ready 로 알려 준다.
func runWithReady(ctx context.Context, args []string, stdout, stderr io.Writer, ready func(net.Addr)) error {
	return runWith(ctx, args, stdout, stderr, runOpts{ready: ready})
}

// runWith 는 설정 → 시계 확인 → umask 0077 → 폴더 확인 → store 열기 → blob 폴더 맞추기 → 청소 시작 → http 서버 순서로 띄운다.
// 종료 순서: 신호 → srv.Shutdown(처리 중 요청을 10초까지 기다림, RegisterOnShutdown 으로 실시간 연결 모두 닫기)
// → OnEnvelope 배달 고루틴 멈춤 → 알림 일꾼 멈춤 → 청소 루프 멈춤 → wal_checkpoint(TRUNCATE) → DB 닫기.
func runWith(ctx context.Context, args []string, stdout, stderr io.Writer, opts runOpts) error {
	cfg, err := config.Load(args, stderr)
	if err != nil {
		return err
	}
	clk := opts.clock
	if clk == nil {
		clk = clock.Real{}
	}
	logger := slog.New(slog.NewTextHandler(stderr, &slog.HandlerOptions{Level: slog.LevelInfo}))

	if now, min := clk.Now(), minClock(); now.Before(min) {
		return fmt.Errorf("시계가 맞지 않음: 지금 %s 는 빌드 시각 %s 보다 이릅니다. 시계 동기화(NTP)를 확인하세요",
			now.UTC().Format(time.RFC3339), min.UTC().Format(time.RFC3339))
	}

	// 이후 만드는 파일·폴더는 이 사용자만 읽고 쓸 수 있다(DB·WAL·SHM 0600, 폴더 0700).
	syscall.Umask(0o077)
	for _, dir := range []string{cfg.DBDir(), cfg.BlobDir} {
		if err := config.EnsureDir(dir); err != nil {
			return err
		}
		if config.LooseDir(dir) {
			// 경로는 찍지 않는다(설정 값이라 비밀은 아니지만 로그에는 시작·종료 문구만 둔다).
			logger.Warn("경고: DB 또는 blob 폴더를 다른 사용자가 읽을 수 있습니다. chmod 700 을 권합니다(systemd 는 StateDirectoryMode=0700).")
		}
	}

	ctx, stop := signal.NotifyContext(ctx, syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	if listensOnAll(cfg.Addr) {
		logger.Warn(fmt.Sprintf("경고: -addr %s 는 모든 네트워크에서 접속을 받습니다. 보통은 Cloudflare Tunnel 뒤 127.0.0.1 만 씁니다.", cfg.Addr))
	}

	st, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return fmt.Errorf("DB 를 열 수 없습니다: %w", err)
	}
	// 어떤 길로 끝나든 DB 는 닫는다(정상 종료 길에서는 아래에서 먼저 닫고 nil 로 바꿈).
	closeStore := func() error {
		if st == nil {
			return nil
		}
		err := st.Close(context.WithoutCancel(ctx))
		st = nil
		return err
	}
	defer closeStore()

	// blob 폴더: tmp 비우기 → 행과 파일 맞추기(고아 파일 삭제, 파일이 없거나 크기가 다른 행 삭제).
	blobs, err := blob.Open(cfg.BlobDir, logger)
	if err != nil {
		return err
	}
	if err := reconcileBlobs(ctx, st, blobs); err != nil {
		return err
	}

	// 알림(S10a): 설정에 APNs·FCM 값이 있을 때만 켠다. 비밀 파일 권한·형식이 틀리면 시작하지 않는다(종료 코드 2).
	// 배달 고루틴(handler.StopDispatcher)을 먼저 멈춘 뒤 멈춘다: defer 는 거꾸로 돌므로 api.New 보다 먼저 등록한다.
	// 받기 시작(Listen) 전에 만들어, 설정이 틀리면 포트를 열지 않고 끝낸다.
	notifier := opts.notifier
	if notifier == nil {
		svc, err := push.New(push.Options{
			Settings: push.Settings{
				APNSKeyPath: cfg.APNSKeyPath, APNSKeyID: cfg.APNSKeyID, APNSTeamID: cfg.APNSTeamID, APNSTopic: cfg.APNSTopic,
				FCMProjectID: cfg.FCMProjectID, FCMCredentialsPath: cfg.FCMCredentialsPath,
			},
			Store: st, Clock: clk, Log: logger, MaxDevices: cfg.MaxDevices,
		})
		if err != nil {
			return fmt.Errorf("%w: %v", errUsage, err)
		}
		if svc != nil {
			defer svc.Stop()
			notifier = svc
		}
		logger.Info(fmt.Sprintf("알림: APNs %s, FCM %s", onOff(svc.APNsEnabled()), onOff(svc.FCMEnabled())))
	}
	stopPush := func() {
		if s, ok := notifier.(*push.Service); ok {
			s.Stop()
		}
	}

	ln, err := net.Listen("tcp", cfg.Addr)
	if err != nil {
		// 플래그 모양은 맞지만 환경 문제(포트를 이미 씀·권한 없음)이므로 "잘못된 사용"(2)이 아닌 일반 오류(1).
		return fmt.Errorf("-addr %s 에서 받을 수 없습니다: %w", cfg.Addr, err)
	}

	// -web-dir(호스팅 B, S5): 켰으면 폴더를 os.Root 로 연다. 설정 확인 뒤 사라졌으면 잘못된 사용(2).
	var webHandler http.Handler
	if cfg.WebDir != "" {
		wh, err := web.Open(cfg.WebDir)
		if err != nil {
			return fmt.Errorf("%w: -web-dir: %v", errUsage, err)
		}
		defer wh.Close()
		webHandler = wh
	}

	handler := api.New(api.Config{
		Clock:           clk,
		Store:           st,
		Log:             logger,
		TrustCFHeader:   cfg.TrustCFHeader,
		Limits:          limitsFrom(cfg),
		MaxDevices:      cfg.MaxDevices,
		DiskLimitBytes:  cfg.DiskLimitBytes,
		MaxPendingBytes: cfg.MaxPendingBytes,
		Blobs:           blobs,
		Notifier:        notifier,
		WS:              ws.Options{MaxTotal: cfg.MaxWSTotal},
		Web:             webHandler,
	})
	// 배달 고루틴은 api.New 가 시작했다. 어떤 길로 끝나든 DB 를 닫기 전에 멈춘다(여러 번 불러도 됨).
	defer handler.StopDispatcher()
	cleaner := &store.Cleaner{
		Store: st, Clock: clk, Log: logger,
		// 90일 미사용 기기 삭제 뒤: 실시간 연결 닫기·blob 파일 삭제.
		OnDeviceDeleted: handler.DeviceDeleted,
		// 만료 blob 행 삭제 뒤: 파일 삭제.
		OnBlobsDeleted: blobs.Remove,
	}
	// 처리 중인 요청 수를 센다: 강제 종료(srv.Close)는 처리 함수가 끝나기를 기다리지 않으므로
	// DB 를 닫기 전에 따로 기다린다(S1a 넓은 검정 10번).
	inflight := &inflightCounter{}
	srv := newServer(inflight.wrap(handler), fixedErrorLog(logger))
	// 가로챈(hijack) 실시간 연결은 Shutdown 이 기다리지도 닫지도 않으므로 따로 닫는다.
	srv.RegisterOnShutdown(handler.CloseRealtime)

	cleanCtx, stopCleaner := context.WithCancel(context.WithoutCancel(ctx))
	cleanerDone := make(chan struct{})
	go func() {
		defer close(cleanerDone)
		cleaner.Run(cleanCtx)
	}()
	stopCleaning := func() {
		stopCleaner()
		<-cleanerDone
	}

	// 시작·종료 로그에는 주소만 찍는다(요청 내용·IP 는 찍지 않음).
	fmt.Fprintf(stdout, "contact-server: %s 에서 시작\n", ln.Addr())
	logger.Info("시작")
	if opts.ready != nil {
		opts.ready(ln.Addr())
	}

	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	select {
	case err := <-serveErr:
		// 멈추라고 하지 않았는데 끝났다 = 오류.
		handler.CloseRealtime()
		handler.StopDispatcher()
		stopPush()
		stopCleaning()
		return fmt.Errorf("서버가 멈췄습니다: %w", err)
	case <-ctx.Done():
	}

	shutdownErr := shutdownServer(context.WithoutCancel(ctx), srv, shutdownTimeout)
	logger.Info("종료 단계", "step", "http 멈춤")
	if err := <-serveErr; err != nil && !errors.Is(err, http.ErrServerClosed) && shutdownErr == nil {
		shutdownErr = fmt.Errorf("서버 오류: %w", err)
	}
	if !inflight.wait(inflightWait) {
		logger.Warn("종료 단계: 끝나지 않은 요청이 남은 채로 DB 를 닫음")
	}
	// 배달 고루틴을 청소 루프·DB 보다 먼저 멈춘다(Notifier 가 닫힌 DB 를 읽지 않게).
	handler.StopDispatcher()
	logger.Info("종료 단계", "step", "배달 멈춤")
	// 알림 일꾼을 멈춘다(보내는 중인 요청은 취소). DB 를 닫기 전에.
	stopPush()
	logger.Info("종료 단계", "step", "알림 멈춤")
	stopCleaning()
	logger.Info("종료 단계", "step", "청소 멈춤")
	if err := closeStore(); err != nil {
		logger.Error("종료 단계: DB 닫기 오류")
		return errors.Join(shutdownErr, fmt.Errorf("DB 닫기: %w", err))
	}
	logger.Info("종료 단계", "step", "checkpoint 뒤 DB 닫음")
	if shutdownErr != nil {
		return shutdownErr
	}
	fmt.Fprintln(stdout, "contact-server: 종료")
	return nil
}

// onOff 는 시작 로그용 낱말이다.
func onOff(on bool) string {
	if on {
		return "켬"
	}
	return "꺼짐"
}

// limitsFrom 은 설정 파일의 제한 값을 api.Limits 로 바꾼다.
func limitsFrom(c config.Config) api.Limits {
	return api.Limits{
		Register:          ratelimit.Rule{Count: c.RateDevicesPerHour, Window: time.Hour},
		EnvelopeIP:        ratelimit.Rule{Count: c.RateEnvelopesPerMinute, Window: time.Minute},
		EnvelopeRecipient: ratelimit.Rule{Count: c.RateEnvelopesRecipientPerHr, Window: time.Hour},
		Blob:              ratelimit.Rule{Count: c.RateBlobsPer10Min, Window: 10 * time.Minute},
		Invite:            ratelimit.Rule{Count: c.RateInvitesPerDay, Window: 24 * time.Hour},
		Claim:             ratelimit.Rule{Count: c.RateClaimsPerHour, Window: time.Hour},
		Signed:            ratelimit.Rule{Count: c.RateSignedPerMinute, Window: time.Minute},
		ConcurrentPerIP:   c.MaxConcurrentPerIP,
		WSPerIP:           c.MaxWSPerIP,
		RegisterIP48:      ratelimit.Rule{Count: c.RateDevicesPerHour48, Window: time.Hour},
		RegisterGlobal:    ratelimit.Rule{Count: c.RateDevicesTotalPerHour, Window: time.Hour},
		EnvelopeBytesIP:   ratelimit.Rule{Count: c.RateEnvelopeBytesPerHour, Window: time.Hour},
		EnvelopeBytesIP48: ratelimit.Rule{Count: c.RateEnvelopeBytesPerHour48, Window: time.Hour},
		AuthFailures:      ratelimit.Rule{Count: c.RateAuthFailuresPerMinute, Window: time.Minute},
		BlobBytesIP:       ratelimit.Rule{Count: c.RateBlobBytesPerHour, Window: time.Hour},
		BlobBytesIP48:     ratelimit.Rule{Count: c.RateBlobBytesPerHour48, Window: time.Hour},
	}
}

// reconcileBlobs 는 시작 때 blob 행과 파일을 맞춘다(파일이 없거나 크기가 다른 행은 지움).
func reconcileBlobs(ctx context.Context, st *store.Store, blobs *blob.Store) error {
	rows, err := st.ListBlobs(ctx)
	if err != nil {
		return fmt.Errorf("blob 행 읽기: %w", err)
	}
	in := make([]blob.Row, len(rows))
	for i, r := range rows {
		in[i] = blob.Row{ID: r.ID, Size: r.Size}
	}
	drop, err := blobs.Reconcile(in)
	if err != nil {
		return err
	}
	if err := st.DeleteBlobRows(ctx, drop); err != nil {
		return fmt.Errorf("blob 행 정리: %w", err)
	}
	return nil
}

// shutdownServer 는 새 요청을 받지 않고 처리 중인 요청을 timeout 까지 기다린다.
// 그때까지 못 끝나면 남은 연결을 강제로 닫고(srv.Close) 오류를 돌려준다.
// 가로챈(hijack) WebSocket 연결은 Shutdown 이 기다리지도 닫지도 않으므로 runWith 가
// srv.RegisterOnShutdown(handler.CloseRealtime) 으로 닫기를 등록해 둔다.
func shutdownServer(ctx context.Context, srv *http.Server, timeout time.Duration) error {
	shutdownCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		closeErr := srv.Close()
		return errors.Join(fmt.Errorf("종료 중 오류(남은 연결을 강제로 닫음): %w", err), closeErr)
	}
	return nil
}

// exitCode 는 run 의 결과를 종료 코드로 바꾼다.
// 0 정상, 2 잘못된 사용(플래그·주소 모양이 틀림), 1 그 밖의 오류(포트를 이미 씀 등 환경 문제 포함).
func exitCode(err error) int {
	switch {
	case err == nil, errors.Is(err, flag.ErrHelp):
		return 0
	case errors.Is(err, errUsage):
		return 2
	default:
		return 1
	}
}

// report 는 오류가 있으면 stderr 에 한 줄 쓰고 종료 코드를 돌려준다.
func report(err error, stderr io.Writer) int {
	if err != nil && !errors.Is(err, flag.ErrHelp) {
		fmt.Fprintln(stderr, "contact-server:", err)
	}
	return exitCode(err)
}
