// Package config 는 서버 설정을 읽는다.
//
// -config <파일>(선택)의 JSON 을 먼저 읽고, 명령줄 플래그가 있으면 덮어쓴다.
// JSON 은 요청과 같은 엄격 해석(모르는 필드·중복 키·대소문자 다른 키 → 오류)이다.
package config

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/mie-geung/contact/server/internal/strict"
)

// ErrUsage 는 플래그·설정 파일이 잘못됐다는 뜻이다(종료 코드 2).
var ErrUsage = errors.New("잘못된 사용")

// DefaultAddr 는 기본 주소다: 같은 컴퓨터 안에서만 받는다(바깥은 Cloudflare Tunnel 이 넘겨 줌).
const DefaultAddr = "127.0.0.1:8080"

// Config 는 서버 설정 전체다. JSON 이름은 설정 파일의 키다.
type Config struct {
	Addr          string `json:"addr"`
	DBPath        string `json:"db_path"`
	BlobDir       string `json:"blob_dir"`
	TrustCFHeader bool   `json:"trust_cf_header"`
	// WebDir 는 web/ 폴더(초대 페이지·.well-known)를 서버가 직접 내줄 때의 경로다(호스팅 B, S5).
	// 비어 있으면 꺼짐. 켰는데 없거나 폴더가 아니면 시작하지 않는다(종료 코드 2).
	WebDir string `json:"web_dir"`

	DiskLimitBytes int64 `json:"disk_limit_bytes"` // DB + blob 합계
	MaxDevices     int   `json:"max_devices"`
	MaxWSTotal     int   `json:"max_ws_total"` // 실시간 연결, 서버 전체

	// 요청 제한(PROTOCOL 3.6). 이름의 단위가 창(window)이다.
	RateDevicesPerHour          int `json:"rate_devices_per_hour"`
	RateEnvelopesPerMinute      int `json:"rate_envelopes_per_minute"`
	RateEnvelopesRecipientPerHr int `json:"rate_envelopes_recipient_per_hour"`
	RateBlobsPer10Min           int `json:"rate_blobs_per_10min"`
	RateInvitesPerDay           int `json:"rate_invites_per_day"`
	RateClaimsPerHour           int `json:"rate_claims_per_hour"`
	RateSignedPerMinute         int `json:"rate_signed_per_minute"`
	MaxConcurrentPerIP          int `json:"max_concurrent_per_ip"`
	// S1a 넓은 검정 2·3번에서 보탬(제안).
	RateDevicesPerHour48       int   `json:"rate_devices_per_hour_48"`        // IPv6 /48 묶음당
	RateDevicesTotalPerHour    int   `json:"rate_devices_total_per_hour"`     // 서버 전체
	RateEnvelopeBytesPerHour   int   `json:"rate_envelope_bytes_per_hour"`    // IP(/64)당 body 바이트
	RateEnvelopeBytesPerHour48 int   `json:"rate_envelope_bytes_per_hour_48"` // IPv6 /48 묶음당 body 바이트
	MaxPendingBytes            int64 `json:"max_pending_bytes"`               // 받는 사람별 대기 body 합계
	// S1b 계획 확인에서 보탬(제안).
	RateAuthFailuresPerMinute int `json:"rate_auth_failures_per_minute"` // 서명 실패, IP(/64)당
	RateBlobBytesPerHour      int `json:"rate_blob_bytes_per_hour"`      // blob 바이트, IP(/64)당
	RateBlobBytesPerHour48    int `json:"rate_blob_bytes_per_hour_48"`   // blob 바이트, IPv6 /48 묶음당
	// S1b 넓은 검정 1번에서 보탬(제안): 열린 실시간 연결 수, IP(/64)당. 요청 동시 처리 수와 따로 센다.
	MaxWSPerIP int `json:"max_ws_per_ip"`

	// 알림 발송 자격 증명(S10a, PROTOCOL 3.5). APNs 네 값은 모두 비면 꺼짐·모두 있으면 켬·일부만 있으면 시작 실패.
	// FCM 은 fcm_credentials_path 가 있으면 켬(fcm_project_id 는 비면 서비스 계정 JSON 의 project_id).
	// 경로 값 맨 앞의 ${CREDENTIALS_DIRECTORY} 는 systemd LoadCredential 폴더로 바뀐다(ExpandCredentials).
	// 파일 내용 확인(권한·형식)은 push 패키지가 시작할 때 한다.
	APNSKeyPath        string `json:"apns_key_path"`
	APNSKeyID          string `json:"apns_key_id"`
	APNSTeamID         string `json:"apns_team_id"`
	APNSTopic          string `json:"apns_topic"`
	FCMProjectID       string `json:"fcm_project_id"`
	FCMCredentialsPath string `json:"fcm_credentials_path"`
}

// Default 는 기본값이다(systemd StateDirectory=contact 기준 경로).
func Default() Config {
	return Config{
		Addr:                        DefaultAddr,
		DBPath:                      "/var/lib/contact/contact.db",
		BlobDir:                     "/var/lib/contact/blobs",
		DiskLimitBytes:              8 << 30, // 8GiB
		MaxDevices:                  100_000,
		MaxWSTotal:                  2_000,
		RateDevicesPerHour:          10,
		RateEnvelopesPerMinute:      120,
		RateEnvelopesRecipientPerHr: 600,
		RateBlobsPer10Min:           30,
		RateInvitesPerDay:           30,
		RateClaimsPerHour:           20,
		RateSignedPerMinute:         300,
		MaxConcurrentPerIP:          20,
		RateDevicesPerHour48:        30,
		RateDevicesTotalPerHour:     1_000,
		RateEnvelopeBytesPerHour:    32 << 20,  // 32MiB
		RateEnvelopeBytesPerHour48:  128 << 20, // 128MiB
		MaxPendingBytes:             64 << 20,  // 64MiB
		RateAuthFailuresPerMinute:   60,
		RateBlobBytesPerHour:        256 << 20, // 256MiB
		RateBlobBytesPerHour48:      1 << 30,   // 1GiB
		MaxWSPerIP:                  50,
	}
}

// Load 는 명령줄 인자(와 -config 파일)를 읽는다. 오류 설명은 stderr 로 나간다.
// 도움말(-h)이면 flag.ErrHelp 를 그대로 돌려준다.
func Load(args []string, stderr io.Writer) (Config, error) {
	def := Default()
	var (
		configPath string
		flagVals   = def
	)
	fs := flag.NewFlagSet("contact-server", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.StringVar(&configPath, "config", "", "설정 파일(JSON) 경로")
	fs.StringVar(&flagVals.Addr, "addr", def.Addr, "받을 주소(호스트:포트)")
	fs.StringVar(&flagVals.DBPath, "db-path", def.DBPath, "SQLite DB 파일 경로")
	fs.StringVar(&flagVals.BlobDir, "blob-dir", def.BlobDir, "사진 blob 폴더")
	fs.StringVar(&flagVals.WebDir, "web-dir", def.WebDir, "web/ 폴더를 /contact/·/.well-known/ 으로 직접 내줌(비우면 꺼짐)")
	fs.BoolVar(&flagVals.TrustCFHeader, "trust-cf-header", def.TrustCFHeader, "CF-Connecting-IP 헤더를 믿음(Cloudflare Tunnel 뒤에서만)")
	fs.Int64Var(&flagVals.DiskLimitBytes, "disk-limit-bytes", def.DiskLimitBytes, "DB+blob 최대 바이트")
	fs.IntVar(&flagVals.MaxDevices, "max-devices", def.MaxDevices, "등록 기기 최대 수")
	fs.IntVar(&flagVals.MaxWSTotal, "max-ws-total", def.MaxWSTotal, "실시간 연결 최대 수(서버 전체)")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return def, err
		}
		return def, fmt.Errorf("%w: %v", ErrUsage, err)
	}
	if fs.NArg() > 0 {
		return def, fmt.Errorf("%w: 알 수 없는 인자 %q", ErrUsage, fs.Arg(0))
	}

	cfg := def
	if configPath != "" {
		data, err := os.ReadFile(configPath)
		if err != nil {
			return def, fmt.Errorf("%w: 설정 파일을 읽을 수 없습니다: %v", ErrUsage, err)
		}
		if len(data) > 1<<20 {
			return def, fmt.Errorf("%w: 설정 파일이 너무 큽니다", ErrUsage)
		}
		if err := strict.DecodeJSON(data, &cfg); err != nil {
			return def, fmt.Errorf("%w: 설정 파일 %s 형식 오류(모르는 필드·중복 키·대소문자 다른 키·형 오류)", ErrUsage, configPath)
		}
	}
	// 명령줄에 실제로 준 플래그만 덮어쓴다.
	fs.Visit(func(f *flag.Flag) {
		switch f.Name {
		case "addr":
			cfg.Addr = flagVals.Addr
		case "db-path":
			cfg.DBPath = flagVals.DBPath
		case "blob-dir":
			cfg.BlobDir = flagVals.BlobDir
		case "web-dir":
			cfg.WebDir = flagVals.WebDir
		case "trust-cf-header":
			cfg.TrustCFHeader = flagVals.TrustCFHeader
		case "disk-limit-bytes":
			cfg.DiskLimitBytes = flagVals.DiskLimitBytes
		case "max-devices":
			cfg.MaxDevices = flagVals.MaxDevices
		case "max-ws-total":
			cfg.MaxWSTotal = flagVals.MaxWSTotal
		}
	})
	if err := cfg.Validate(); err != nil {
		return def, err
	}
	if err := cfg.ExpandCredentials(os.Getenv); err != nil {
		return def, err
	}
	return cfg, nil
}

// CredentialsDirVar 는 systemd 가 LoadCredential 로 넣은 비밀 파일 폴더를 알려 주는 환경 변수다.
const CredentialsDirVar = "CREDENTIALS_DIRECTORY"

// credentialsPrefix 는 경로 값 맨 앞에서만 바꾸는 글자다(다른 변수 확장은 하지 않는다).
const credentialsPrefix = "${" + CredentialsDirVar + "}"

// ExpandCredentials 는 apns_key_path·fcm_credentials_path 맨 앞의 ${CREDENTIALS_DIRECTORY} 를
// 환경 변수 값으로 바꾼다. 그 글자로 시작하는데 변수가 비어 있으면 잘못된 사용(경로 값은 오류에 넣지 않음).
func (c *Config) ExpandCredentials(getenv func(string) string) error {
	for _, f := range []struct {
		name string
		p    *string
	}{{"apns_key_path", &c.APNSKeyPath}, {"fcm_credentials_path", &c.FCMCredentialsPath}} {
		rest, ok := strings.CutPrefix(*f.p, credentialsPrefix)
		if !ok {
			continue
		}
		dir := getenv(CredentialsDirVar)
		if dir == "" {
			return fmt.Errorf("%w: %s 가 ${%s} 를 쓰는데 그 환경 변수가 비어 있습니다(systemd LoadCredential 로 띄우세요)", ErrUsage, f.name, CredentialsDirVar)
		}
		*f.p = dir + rest
	}
	return nil
}

// APNSEnabled 는 APNs 네 값이 모두 있는지다(Validate 를 통과한 설정에서만 뜻이 있음).
func (c Config) APNSEnabled() bool { return c.APNSKeyPath != "" }

// FCMEnabled 는 FCM 서비스 계정 파일이 있는지다.
func (c Config) FCMEnabled() bool { return c.FCMCredentialsPath != "" }

// appleID 는 Apple Key ID·Team ID 모양(영문 대문자·숫자 정확히 10자)이다.
func appleID(s string) bool {
	if len(s) != 10 {
		return false
	}
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if !(ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9') {
			return false
		}
	}
	return true
}

// ValidFCMProjectID 는 Firebase(Google Cloud) 프로젝트 ID 모양인지 본다:
// 소문자로 시작, 소문자·숫자·하이픈 6~30자, 하이픈으로 끝나지 않음. 주소 경로에 들어가므로 엄격히 본다.
func ValidFCMProjectID(s string) bool {
	if len(s) < 6 || len(s) > 30 || s[0] < 'a' || s[0] > 'z' || s[len(s)-1] == '-' {
		return false
	}
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if !(ch >= 'a' && ch <= 'z' || ch >= '0' && ch <= '9' || ch == '-') {
			return false
		}
	}
	return true
}

// validatePush 는 알림 설정 모양을 본다(파일은 읽지 않음). 오류에는 필드 이름만 넣는다(값 없음).
func (c Config) validatePush() error {
	apns := []struct {
		name, v string
	}{{"apns_key_path", c.APNSKeyPath}, {"apns_key_id", c.APNSKeyID}, {"apns_team_id", c.APNSTeamID}, {"apns_topic", c.APNSTopic}}
	var missing []string
	for _, f := range apns {
		if f.v == "" {
			missing = append(missing, f.name)
		}
	}
	if len(missing) > 0 && len(missing) < len(apns) {
		return fmt.Errorf("%w: APNs 설정 일부가 비어 있습니다: %s (알림을 쓰지 않으면 네 값을 모두 비우세요)", ErrUsage, strings.Join(missing, ", "))
	}
	if len(missing) == 0 {
		if !appleID(c.APNSKeyID) {
			return fmt.Errorf("%w: apns_key_id 는 영문 대문자·숫자 10자여야 합니다", ErrUsage)
		}
		if !appleID(c.APNSTeamID) {
			return fmt.Errorf("%w: apns_team_id 는 영문 대문자·숫자 10자여야 합니다", ErrUsage)
		}
		if !validTopic(c.APNSTopic) {
			return fmt.Errorf("%w: apns_topic 모양이 틀렸습니다(번들 ID, 예: app.mie.connect)", ErrUsage)
		}
	}
	if c.FCMProjectID != "" && c.FCMCredentialsPath == "" {
		return fmt.Errorf("%w: FCM 설정 일부가 비어 있습니다: fcm_credentials_path", ErrUsage)
	}
	if c.FCMProjectID != "" && !ValidFCMProjectID(c.FCMProjectID) {
		return fmt.Errorf("%w: fcm_project_id 모양이 틀렸습니다(소문자·숫자·하이픈 6~30자)", ErrUsage)
	}
	for name, p := range map[string]string{"apns_key_path": c.APNSKeyPath, "fcm_credentials_path": c.FCMCredentialsPath} {
		if strings.ContainsRune(p, 0) {
			return fmt.Errorf("%w: %s 는 쓸 수 없습니다", ErrUsage, name)
		}
	}
	return nil
}

// validTopic 은 APNs topic(= iOS 번들 ID) 모양: 영문·숫자·점·하이픈 1~155자, 점·하이픈으로 시작하지 않음.
// 헤더 값으로 나가므로 줄바꿈 등은 막는다.
func validTopic(s string) bool {
	if len(s) == 0 || len(s) > 155 || s[0] == '.' || s[0] == '-' {
		return false
	}
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if !(ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9' || ch == '.' || ch == '-') {
			return false
		}
	}
	return true
}

// Validate 는 값이 쓸 수 있는 범위인지 본다.
func (c Config) Validate() error {
	if err := checkAddr(c.Addr); err != nil {
		return err
	}
	// CF-Connecting-IP 를 믿는 것은 Cloudflare Tunnel(cloudflared)만 이 포트에 붙을 수 있을 때만 안전하다.
	// 루프백이 아닌 주소에서 받으면 누구나 바로 붙어 헤더를 바꿔 IP 제한을 모두 피하므로 시작하지 않는다
	// (S1a 넓은 검정 9번).
	if c.TrustCFHeader && !IsLoopbackAddr(c.Addr) {
		return fmt.Errorf("%w: trust_cf_header 는 -addr 가 루프백(127.0.0.1·::1·localhost)일 때만 켤 수 있습니다(지금 %q)", ErrUsage, c.Addr)
	}
	for name, p := range map[string]string{"db_path": c.DBPath, "blob_dir": c.BlobDir} {
		if p == "" || strings.ContainsAny(p, "?#\x00") || strings.HasPrefix(p, "file:") {
			return fmt.Errorf("%w: %s %q 는 쓸 수 없습니다", ErrUsage, name, p)
		}
	}
	if c.WebDir != "" {
		if strings.ContainsAny(c.WebDir, "\x00") {
			return fmt.Errorf("%w: web_dir 는 쓸 수 없습니다", ErrUsage)
		}
		if fi, err := os.Stat(c.WebDir); err != nil || !fi.IsDir() {
			return fmt.Errorf("%w: web_dir %q 가 없거나 폴더가 아닙니다", ErrUsage, c.WebDir)
		}
	}
	positive := map[string]int64{
		"disk_limit_bytes":                  c.DiskLimitBytes,
		"max_devices":                       int64(c.MaxDevices),
		"max_ws_total":                      int64(c.MaxWSTotal),
		"rate_devices_per_hour":             int64(c.RateDevicesPerHour),
		"rate_envelopes_per_minute":         int64(c.RateEnvelopesPerMinute),
		"rate_envelopes_recipient_per_hour": int64(c.RateEnvelopesRecipientPerHr),
		"rate_blobs_per_10min":              int64(c.RateBlobsPer10Min),
		"rate_invites_per_day":              int64(c.RateInvitesPerDay),
		"rate_claims_per_hour":              int64(c.RateClaimsPerHour),
		"rate_signed_per_minute":            int64(c.RateSignedPerMinute),
		"max_concurrent_per_ip":             int64(c.MaxConcurrentPerIP),
		"rate_devices_per_hour_48":          int64(c.RateDevicesPerHour48),
		"rate_devices_total_per_hour":       int64(c.RateDevicesTotalPerHour),
		"rate_envelope_bytes_per_hour":      int64(c.RateEnvelopeBytesPerHour),
		"rate_envelope_bytes_per_hour_48":   int64(c.RateEnvelopeBytesPerHour48),
		"max_pending_bytes":                 c.MaxPendingBytes,
		"rate_auth_failures_per_minute":     int64(c.RateAuthFailuresPerMinute),
		"rate_blob_bytes_per_hour":          int64(c.RateBlobBytesPerHour),
		"rate_blob_bytes_per_hour_48":       int64(c.RateBlobBytesPerHour48),
		"max_ws_per_ip":                     int64(c.MaxWSPerIP),
	}
	for name, v := range positive {
		if v <= 0 {
			return fmt.Errorf("%w: %s 는 1 이상이어야 합니다", ErrUsage, name)
		}
	}
	return c.validatePush()
}

// checkAddr 는 S0 규칙 그대로: 호스트:포트, 포트 0~65535, 호스트는 IP 나 localhost 또는 빈 값.
func checkAddr(addr string) error {
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("%w: -addr %q: %v", ErrUsage, addr, err)
	}
	if n, err := strconv.Atoi(port); err != nil || n < 0 || n > 65535 {
		return fmt.Errorf("%w: -addr %q: 포트는 0~65535 숫자여야 합니다", ErrUsage, addr)
	}
	if host != "" && net.ParseIP(host) == nil && host != "localhost" {
		return fmt.Errorf("%w: -addr %q: 호스트는 IP 주소나 localhost 여야 합니다", ErrUsage, addr)
	}
	return nil
}

// IsLoopbackAddr 는 호스트:포트의 호스트가 이 컴퓨터 안(127.0.0.0/8, ::1, localhost)인지 본다.
// 빈 호스트·0.0.0.0·:: 는 모든 네트워크라 false.
func IsLoopbackAddr(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return false
	}
	if host == "localhost" {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// LooseDir 는 폴더를 그룹·다른 사용자가 읽거나 들어갈 수 있는지(권한 &0o077 ≠ 0) 본다.
// 쓰기는 EnsureDir 이 이미 막으므로 여기서는 경고용이다(DB 파일 자체는 0600 이라 내용은 못 읽음).
func LooseDir(dir string) bool {
	fi, err := os.Stat(dir)
	return err == nil && fi.IsDir() && fi.Mode().Perm()&0o077 != 0
}

// ErrUnsafeDir 은 폴더 권한이 안전하지 않다는 뜻이다(종료 코드 1).
var ErrUnsafeDir = errors.New("안전하지 않은 폴더 권한")

// EnsureDir 은 폴더가 없으면 0700 으로 만들고, 있으면 다른 사용자가 쓸 수 있는지(그룹·기타 쓰기) 본다.
func EnsureDir(dir string) error {
	fi, err := os.Stat(dir)
	if errors.Is(err, os.ErrNotExist) {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return fmt.Errorf("폴더 %s 를 만들 수 없습니다: %w", dir, err)
		}
		return nil
	}
	if err != nil {
		return fmt.Errorf("폴더 %s: %w", dir, err)
	}
	if !fi.IsDir() {
		return fmt.Errorf("%s 는 폴더가 아닙니다", dir)
	}
	if fi.Mode().Perm()&0o022 != 0 {
		return fmt.Errorf("%w: %s 를 다른 사용자가 쓸 수 있습니다(권한 %o). chmod 700 으로 바꾸세요", ErrUnsafeDir, dir, fi.Mode().Perm())
	}
	return nil
}

// DBDir 는 DB 파일이 들어갈 폴더다.
func (c Config) DBDir() string { return filepath.Dir(c.DBPath) }
