package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/mie-geung/contact/server/internal/api"
	"github.com/mie-geung/contact/server/internal/clock"
)

// 기본 주소: 같은 컴퓨터 안에서만 받는다. 바깥에서는 Cloudflare Tunnel 이 이 주소로 넘겨 준다.
const defaultAddr = "127.0.0.1:8080"

// 종료 신호를 받은 뒤 처리 중인 요청을 기다려 주는 최대 시간.
const shutdownTimeout = 10 * time.Second

// errUsage 는 플래그·주소가 잘못됐다는 뜻이다(종료 코드 2).
var errUsage = errors.New("잘못된 사용")

// config 는 명령줄에서 읽은 설정이다.
type config struct {
	addr string
}

// parseFlags 는 명령줄 인자를 읽는다. 오류 설명은 stderr 로 나간다.
func parseFlags(args []string, stderr io.Writer) (config, error) {
	var cfg config
	fs := flag.NewFlagSet("contact-server", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.StringVar(&cfg.addr, "addr", defaultAddr, "받을 주소(호스트:포트)")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return cfg, err
		}
		return cfg, fmt.Errorf("%w: %v", errUsage, err)
	}
	if fs.NArg() > 0 {
		return cfg, fmt.Errorf("%w: 알 수 없는 인자 %q", errUsage, fs.Arg(0))
	}
	host, port, err := net.SplitHostPort(cfg.addr)
	if err != nil {
		return cfg, fmt.Errorf("%w: -addr %q: %v", errUsage, cfg.addr, err)
	}
	if n, err := strconv.Atoi(port); err != nil || n < 0 || n > 65535 {
		return cfg, fmt.Errorf("%w: -addr %q: 포트는 0~65535 숫자여야 합니다", errUsage, cfg.addr)
	}
	if host != "" && net.ParseIP(host) == nil && host != "localhost" {
		return cfg, fmt.Errorf("%w: -addr %q: 호스트는 IP 주소나 localhost 여야 합니다", errUsage, cfg.addr)
	}
	return cfg, nil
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
		// Go 가 내부 오류를 찍는 곳. 요청 처리 중 panic 은 api 쪽에서 먼저 받아
		// 상대 IP 가 찍히지 않게 한다.
		ErrorLog: errorLog,
	}
}

// run 은 서버를 띄우고, ctx 가 끝나거나 SIGINT·SIGTERM 을 받으면 깔끔히 멈춘다.
func run(ctx context.Context, args []string, stdout, stderr io.Writer) error {
	return runWithReady(ctx, args, stdout, stderr, nil)
}

// runWithReady 는 run 과 같고, 실제로 받기 시작한 주소를 ready 로 알려 준다(테스트에서 빈 포트를 쓸 때).
func runWithReady(ctx context.Context, args []string, stdout, stderr io.Writer, ready func(net.Addr)) error {
	cfg, err := parseFlags(args, stderr)
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(ctx, syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	logger := log.New(stderr, "contact-server: ", log.LstdFlags)
	if listensOnAll(cfg.addr) {
		logger.Printf("경고: -addr %s 는 모든 네트워크에서 접속을 받습니다. 보통은 Cloudflare Tunnel 뒤 127.0.0.1 만 씁니다.", cfg.addr)
	}

	ln, err := net.Listen("tcp", cfg.addr)
	if err != nil {
		// 플래그 모양은 맞지만 환경 문제(포트를 이미 씀·권한 없음)이므로 "잘못된 사용"(2)이 아닌 일반 오류(1).
		return fmt.Errorf("-addr %s 에서 받을 수 없습니다: %w", cfg.addr, err)
	}

	srv := newServer(api.NewRouter(api.Config{Clock: clock.Real{}}), logger)

	// 시작·종료 로그에는 주소만 찍는다(요청 내용·IP 는 찍지 않음).
	fmt.Fprintf(stdout, "contact-server: %s 에서 시작\n", ln.Addr())
	if ready != nil {
		ready(ln.Addr())
	}

	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	select {
	case err := <-serveErr:
		// 멈추라고 하지 않았는데 끝났다 = 오류.
		return fmt.Errorf("서버가 멈췄습니다: %w", err)
	case <-ctx.Done():
	}

	if err := shutdownServer(context.WithoutCancel(ctx), srv, shutdownTimeout); err != nil {
		return err
	}
	if err := <-serveErr; err != nil && !errors.Is(err, http.ErrServerClosed) {
		return fmt.Errorf("서버 오류: %w", err)
	}
	fmt.Fprintln(stdout, "contact-server: 종료")
	return nil
}

// shutdownServer 는 새 요청을 받지 않고 처리 중인 요청을 timeout 까지 기다린다.
// 그때까지 못 끝나면 남은 연결을 강제로 닫고(srv.Close) 오류를 돌려준다.
// S9 WebSocket 을 붙일 때: 가로챈(hijack) 연결은 Shutdown 이 기다리지도 닫지도 않으므로
// srv.RegisterOnShutdown 으로 WebSocket 닫기를 꼭 등록한다.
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
