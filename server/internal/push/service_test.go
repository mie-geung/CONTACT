package push

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// TestClearOnlySameToken: 보내는 사이 앱이 새 토큰을 넣었으면 410 이 와도 새 토큰은 남는다.
func TestClearOnlySameToken(t *testing.T) {
	id := devID(1)
	const newTok = "ffff0000ffff0000"
	var r *rig
	r = newRig(t, rigOpts{apns: func(int, *http.Request, []byte) (int, string) {
		r.st.set(id, "apns", newTok) // 보내는 중에 PUT /v1/devices/me/push
		return 410, `{"reason":"Unregistered","timestamp":1}`
	}})
	r.st.set(id, "apns", apnsTok)
	r.notifyAndWait(id, r.exp(time.Hour))
	if r.st.clearCount() != 1 {
		t.Fatalf("ClearPushIf 부른 수 = %d", r.st.clearCount())
	}
	if got := r.st.get(id); got != [2]string{"apns", newTok} {
		t.Fatalf("토큰 = %v, 새 토큰이 남아야 함", got)
	}
}

func TestPushCoalesce30s(t *testing.T) {
	r := newRig(t, rigOpts{})
	a, b := devID(1), devID(2)
	r.st.set(a, "apns", apnsTok)
	r.st.set(b, "fcm", fcmTok)
	exp := r.exp(7 * 24 * time.Hour)
	if !r.notifyAndWait(a, exp) {
		t.Fatal("처음 것이 들어가지 않음")
	}
	r.clk.Advance(29*time.Second + 900*time.Millisecond)
	if r.notifyAndWait(a, exp) {
		t.Fatal("29.9초 뒤 같은 기기 알림을 넣음")
	}
	// 다른 기기는 따로.
	if !r.notifyAndWait(b, exp) {
		t.Fatal("다른 기기 알림이 묶임")
	}
	r.clk.Advance(100 * time.Millisecond)
	if !r.notifyAndWait(a, exp) {
		t.Fatal("30초 뒤 알림을 넣지 않음")
	}
	if r.apns.count() != 2 || r.fcm.count() != 1 {
		t.Fatalf("apns %d fcm %d", r.apns.count(), r.fcm.count())
	}
}

func TestCoalesceMapBounded(t *testing.T) {
	r := newRig(t, rigOpts{maxDevices: 3})
	exp := r.exp(time.Hour)
	for i := range 10 {
		r.svc.Notify(context.Background(), devID(byte(i)), exp)
	}
	if n := r.svc.coalesceLen(); n != 3 {
		t.Fatalf("지도 크기 = %d, want 3", n)
	}
	// 가장 오래된 것부터 버렸다: 9 는 남아 묶이고, 0 은 다시 들어간다.
	q := r.svc.queued.Load()
	r.svc.Notify(context.Background(), devID(9), exp)
	if r.svc.queued.Load() != q {
		t.Fatal("남아 있어야 할 최근 항목이 없음")
	}
	r.svc.Notify(context.Background(), devID(0), exp)
	if r.svc.queued.Load() != q+1 {
		t.Fatal("버린 오래된 항목이 아직 묶음")
	}
	// 30초 지나면 넣을 때 오래된 항목을 지운다.
	r.clk.Advance(31 * time.Second)
	r.svc.Notify(context.Background(), devID(42), r.exp(time.Hour))
	if n := r.svc.coalesceLen(); n != 1 {
		t.Fatalf("30초 뒤 지도 크기 = %d, want 1", n)
	}
}

// TestNotifyDoesNotBlock: 가짜 APNs 가 응답을 붙잡아도 Notify 는 바로 돌아오고, 대기열이 차면 버리고 센다.
// (배달 고루틴의 실시간 "new" 가 늦지 않는지는 dispatch_ext_test.go 의 같은 이름 시험이 본다.)
func TestNotifyDoesNotBlock(t *testing.T) {
	hold := make(chan struct{})
	defer close(hold)
	r := newRig(t, rigOpts{queue: 4, workers: 1, apns: func(_ int, rq *http.Request, _ []byte) (int, string) {
		select {
		case <-hold:
		case <-rq.Context().Done():
		}
		return 200, ""
	}})
	exp := r.exp(time.Hour)
	start := time.Now()
	for i := range 50 {
		id := devID(byte(i))
		r.st.set(id, "apns", apnsTok)
		r.svc.Notify(context.Background(), id, exp)
	}
	if d := time.Since(start); d > time.Second {
		t.Fatalf("Notify 50번에 %v (막힘)", d)
	}
	if r.svc.Dropped() < 40 {
		t.Fatalf("버린 수 = %d", r.svc.Dropped())
	}
}

func TestNoPushWhenExpired(t *testing.T) {
	r := newRig(t, rigOpts{})
	id := devID(1)
	r.st.set(id, "apns", apnsTok)
	// 이미 만료: 넣지도 않는다.
	if r.notifyAndWait(id, r.clk.Now().UnixMilli()) {
		t.Fatal("만료된 봉투 알림을 넣음")
	}
	// 넣은 뒤 일꾼이 꺼내기 전에 만료되면 보내지 않는다.
	r2 := newRig(t, rigOpts{workers: 1, apns: func(n int, rq *http.Request, _ []byte) (int, string) {
		return 200, ""
	}})
	r2.svc.cancel() // 일꾼을 먼저 멈춰 두고 직접 처리한다.
	r2.svc.wg.Wait()
	r2.svc.ctx, r2.svc.cancel = context.WithCancel(context.Background())
	r2.st.set(id, "fcm", fcmTok)
	r2.svc.Notify(context.Background(), id, r2.exp(time.Second))
	j := <-r2.svc.jobs
	r2.clk.Advance(time.Second)
	r2.svc.handle(j)
	if r2.fcm.count() != 0 || r2.oauth.count() != 0 {
		t.Fatalf("만료 뒤 보냄: fcm %d oauth %d", r2.fcm.count(), r2.oauth.count())
	}
	// 토큰이 없으면 조용히 끝.
	r.notifyAndWait(devID(7), r.exp(time.Hour))
	if r.apns.count() != 0 || r.log.String() != "" {
		t.Fatalf("토큰 없는 기기: 요청 %d 로그 %q", r.apns.count(), r.log.String())
	}
}

func TestNoopWhenUnconfigured(t *testing.T) {
	svc, err := New(Options{Store: newMemStore()})
	if err != nil || svc != nil {
		t.Fatalf("설정 없음 = %v %v, want nil nil", svc, err)
	}
	// nil 서비스의 메서드도 안전하다.
	svc.Stop()
	if svc.APNsEnabled() || svc.FCMEnabled() {
		t.Fatal("nil 인데 켜짐")
	}
	if err := (NoopNotifier{}).Notify(context.Background(), devID(1), 1); err != nil {
		t.Fatal(err)
	}
}

// TestPartialConfigFails(파일 쪽): FCM project_id 가 JSON 과 다르면, 서비스 계정·열쇠 모양이 틀리면 시작 실패.
// 설정 필드 일부만 있는 경우는 config 패키지의 같은 이름 시험이 본다.
func TestPartialConfigFails(t *testing.T) {
	sa := writeSecret(t, "fcm.json", serviceAccountJSON(t, nil), 0o600)
	cases := map[string]Settings{
		"project 다름": {FCMCredentialsPath: sa, FCMProjectID: "other-project"},
		"type": {FCMCredentialsPath: writeSecret(t, "a.json", serviceAccountJSON(t, func(m map[string]any) {
			m["type"] = "authorized_user"
		}), 0o600)},
		"email 없음": {FCMCredentialsPath: writeSecret(t, "b.json", serviceAccountJSON(t, func(m map[string]any) {
			delete(m, "client_email")
		}), 0o600)},
		"project 없음": {FCMCredentialsPath: writeSecret(t, "c.json", serviceAccountJSON(t, func(m map[string]any) {
			delete(m, "project_id")
		}), 0o600)},
		"RSA 아님": {FCMCredentialsPath: writeSecret(t, "d.json", serviceAccountJSON(t, func(m map[string]any) {
			m["private_key"] = string(pkcs8PEM(t, testEC(t)))
		}), 0o600)},
		"JSON 아님": {FCMCredentialsPath: writeSecret(t, "e.json", []byte("nope"), 0o600)},
		"p8 EC 아님": {APNSKeyPath: writeSecret(t, "k1.p8", pkcs8PEM(t, testRSA(t)), 0o600),
			APNSKeyID: testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic},
		"p8 PEM 아님": {APNSKeyPath: writeSecret(t, "k2.p8", []byte("garbage"), 0o600),
			APNSKeyID: testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic},
		"p8 블록 둘": {APNSKeyPath: writeSecret(t, "k3.p8", append(pkcs8PEM(t, testEC(t)), pkcs8PEM(t, testEC(t))...), 0o600),
			APNSKeyID: testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic},
		"파일 없음": {APNSKeyPath: "/nonexistent/secret/apns.p8", APNSKeyID: testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic},
	}
	for name, s := range cases {
		svc, err := New(Options{Settings: s, Store: newMemStore()})
		if !errors.Is(err, ErrConfig) || svc != nil {
			t.Errorf("%s: err = %v", name, err)
			continue
		}
		if strings.Contains(err.Error(), "/") && !strings.Contains(err.Error(), "oauth2.googleapis.com") {
			t.Errorf("%s: 오류에 경로가 들어감: %q", name, err)
		}
	}
	// project_id 가 같으면 된다.
	svc, err := New(Options{Settings: Settings{FCMCredentialsPath: sa, FCMProjectID: testProj}, Store: newMemStore()})
	if err != nil || !svc.FCMEnabled() || svc.APNsEnabled() {
		t.Fatalf("같은 project = %v", err)
	}
	svc.Stop()
}

func TestSecretFileModeChecked(t *testing.T) {
	key := pkcs8PEM(t, testEC(t))
	base := Settings{APNSKeyID: testKeyID, APNSTeamID: testTeamID, APNSTopic: testTopic}
	for _, mode := range []os.FileMode{0o604, 0o602, 0o601, 0o644, 0o666} {
		s := base
		s.APNSKeyPath = writeSecret(t, "apns.p8", key, mode)
		if _, err := New(Options{Settings: s, Store: newMemStore()}); !errors.Is(err, ErrConfig) || !strings.Contains(err.Error(), "다른 사용자") {
			t.Errorf("권한 %o: err = %v, 시작 실패여야 함", mode, err)
		}
	}
	// 그룹 비트는 경고만.
	var buf syncBuf
	s := base
	s.APNSKeyPath = writeSecret(t, "apns.p8", key, 0o640)
	svc, err := New(Options{Settings: s, Store: newMemStore(), Log: slog.New(slog.NewTextHandler(&buf, nil))})
	if err != nil || !svc.APNsEnabled() {
		t.Fatalf("그룹 비트 = %v", err)
	}
	svc.Stop()
	if !strings.Contains(buf.String(), "그룹 권한") || !strings.Contains(buf.String(), "apns_key_path") || strings.Contains(buf.String(), s.APNSKeyPath) {
		t.Fatalf("경고 로그 = %q", buf.String())
	}
	// 폴더·너무 큰 파일은 실패.
	s.APNSKeyPath = t.TempDir()
	if _, err := New(Options{Settings: s, Store: newMemStore()}); !errors.Is(err, ErrConfig) {
		t.Errorf("폴더 = %v", err)
	}
	s.APNSKeyPath = writeSecret(t, "big.p8", make([]byte, 64<<10+1), 0o600)
	if _, err := New(Options{Settings: s, Store: newMemStore()}); !errors.Is(err, ErrConfig) || !strings.Contains(err.Error(), "너무 큽") {
		t.Errorf("큰 파일 = %v", err)
	}
	// 0600 은 된다(다른 시험들이 씀). topic 이 다르면 경고만(값은 찍지 않음).
	buf = syncBuf{}
	s = base
	s.APNSTopic = "com.example.other"
	s.APNSKeyPath = writeSecret(t, "apns.p8", key, 0o600)
	svc, err = New(Options{Settings: s, Store: newMemStore(), Log: slog.New(slog.NewTextHandler(&buf, nil))})
	if err != nil {
		t.Fatal(err)
	}
	svc.Stop()
	if !strings.Contains(buf.String(), "apns_topic") || strings.Contains(buf.String(), "com.example.other") {
		t.Fatalf("topic 경고 = %q", buf.String())
	}
}

func TestTokenURIMustBeGoogle(t *testing.T) {
	for _, uri := range []string{"https://evil.example.com/token", "http://oauth2.googleapis.com/token", "https://oauth2.googleapis.com/token/"} {
		p := writeSecret(t, "fcm.json", serviceAccountJSON(t, func(m map[string]any) { m["token_uri"] = uri }), 0o600)
		if _, err := New(Options{Settings: Settings{FCMCredentialsPath: p}, Store: newMemStore()}); !errors.Is(err, ErrConfig) {
			t.Errorf("token_uri %q: err = %v", uri, err)
		}
	}
	// 없으면 된다(고정 주소를 씀).
	p := writeSecret(t, "fcm.json", serviceAccountJSON(t, func(m map[string]any) { delete(m, "token_uri") }), 0o600)
	svc, err := New(Options{Settings: Settings{FCMCredentialsPath: p}, Store: newMemStore()})
	if err != nil {
		t.Fatal(err)
	}
	defer svc.Stop()
	if svc.fcm.oauthURL != "https://oauth2.googleapis.com/token" || !strings.HasPrefix(svc.fcm.sendURL, "https://fcm.googleapis.com/v1/projects/") {
		t.Fatalf("주소 = %q %q", svc.fcm.oauthURL, svc.fcm.sendURL)
	}
}

func TestNoRedirectFollowed(t *testing.T) {
	target := newFake(t, nil)
	r := newRig(t, rigOpts{})
	// 가짜 APNs 가 다른 서버(같은 인증서를 믿게 해도)로 307 을 보낸다.
	r.apns.srv.Config.Handler = redirectTo(r.apns, target.srv.URL)
	id := devID(1)
	r.st.set(id, "apns", apnsTok)
	r.notifyAndWait(id, r.exp(time.Hour))
	if target.count() != 0 {
		t.Fatal("리다이렉트를 따라감")
	}
	if r.st.get(id)[1] != apnsTok {
		t.Fatal("리다이렉트로 토큰을 지움")
	}
	if !strings.Contains(r.log.String(), "apns_redirect") {
		t.Fatalf("로그 = %q", r.log.String())
	}
}

func redirectTo(f *fakeServer, to string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, rq *http.Request) {
		f.mu.Lock()
		f.reqs = append(f.reqs, captured{path: rq.URL.Path})
		f.mu.Unlock()
		http.Redirect(w, rq, to+rq.URL.Path, http.StatusTemporaryRedirect)
	})
}

// idForms 는 기기 ID 가 나타날 수 있는 모양들이다.
func idForms(id []byte) []string {
	return []string{string(id), hex.EncodeToString(id), base64.RawURLEncoding.EncodeToString(id), base64.StdEncoding.EncodeToString(id)}
}

func TestPushPayloadHasNoIDs(t *testing.T) {
	r := newRig(t, rigOpts{})
	// 눈에 띄는 기기 ID.
	a := []byte("DEVICE-ID-AAAAAA")
	b := []byte("DEVICE-ID-BBBBBB")
	r.st.set(a, "apns", apnsTok)
	r.st.set(b, "fcm", fcmTok)
	r.notifyAndWait(a, r.exp(time.Hour))
	r.notifyAndWait(b, r.exp(time.Hour))
	var all []captured
	all = append(all, r.apns.requests()...)
	all = append(all, r.fcm.requests()...)
	all = append(all, r.oauth.requests()...)
	if len(all) != 3 {
		t.Fatalf("요청 수 = %d", len(all))
	}
	for _, q := range all {
		var sb strings.Builder
		sb.WriteString(q.path)
		sb.Write(q.body)
		for k, vs := range q.header {
			sb.WriteString(k + ":" + strings.Join(vs, ","))
		}
		dump := sb.String()
		for _, id := range [][]byte{a, b} {
			for _, f := range idForms(id) {
				if strings.Contains(dump, f) {
					t.Fatalf("%s 요청에 기기 ID(%q)가 들어감", q.path, f)
				}
			}
		}
	}
	// APNs 헤더는 정해진 것뿐(apns-id 등 없음).
	allowed := map[string]bool{"Authorization": true, "Apns-Topic": true, "Apns-Push-Type": true, "Apns-Priority": true,
		"Apns-Collapse-Id": true, "Apns-Expiration": true, "Content-Type": true, "Content-Length": true, "Accept-Encoding": true, "User-Agent": true}
	for k := range r.apns.requests()[0].header {
		if !allowed[k] {
			t.Errorf("모르는 APNs 헤더 %q", k)
		}
	}
}

func TestPushLogsNoSecrets(t *testing.T) {
	// 모든 길에서 실패를 일으켜 로그를 남긴다.
	var calls atomic.Int32
	r := newRig(t, rigOpts{
		apns: func(int, *http.Request, []byte) (int, string) {
			calls.Add(1)
			return 410, `{"reason":"Unregistered` + "\n" + `fake=1 ` + apnsTok + `"}`
		},
		fcm: func(int, *http.Request, []byte) (int, string) {
			return 400, fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT")
		},
	})
	a, b := []byte("DEVICE-ID-AAAAAA"), []byte("DEVICE-ID-BBBBBB")
	r.st.set(a, "apns", apnsTok)
	r.st.set(b, "fcm", fcmTok)
	r.notifyAndWait(a, r.exp(time.Hour))
	r.notifyAndWait(b, r.exp(time.Hour))
	jwt, _ := r.svc.apns.token()
	access := r.svc.fcm.cached()
	logs := r.log.String()
	if !strings.Contains(logs, "fcm_rejected") || !strings.Contains(logs, "INVALID_ARGUMENT") {
		t.Fatalf("로그에 종류가 없음: %q", logs)
	}
	secrets := []string{apnsTok, fcmTok, jwt, access, testKeyID, testTeamID, testEmail, "PRIVATE KEY", "fake=1", "\nfake"}
	for _, id := range [][]byte{a, b} {
		secrets = append(secrets, idForms(id)...)
	}
	for _, s := range secrets {
		if s != "" && strings.Contains(logs, s) {
			t.Fatalf("로그에 비밀 %q 가 들어감:\n%s", s, logs)
		}
	}
	// 같은 종류는 1분에 한 번만.
	before := strings.Count(r.log.String(), "fcm_rejected")
	r.clk.Advance(31 * time.Second)
	r.notifyAndWait(b, r.exp(time.Hour))
	if strings.Count(r.log.String(), "fcm_rejected") != before {
		t.Fatal("1분 안에 같은 종류를 또 찍음")
	}
	r.clk.Advance(31 * time.Second)
	r.notifyAndWait(b, r.exp(time.Hour))
	if strings.Count(r.log.String(), "fcm_rejected") != before+1 {
		t.Fatal("1분 뒤에 다시 찍지 않음")
	}
}

func TestStopCancelsInflight(t *testing.T) {
	arrived := make(chan struct{}, 1)
	canceled := make(chan struct{}, 1)
	r := newRig(t, rigOpts{apns: func(_ int, rq *http.Request, _ []byte) (int, string) {
		arrived <- struct{}{}
		select {
		case <-rq.Context().Done():
			canceled <- struct{}{}
		case <-time.After(20 * time.Second):
		}
		return 200, ""
	}})
	r.st.set(devID(1), "apns", apnsTok)
	r.svc.Notify(context.Background(), devID(1), r.exp(time.Hour))
	<-arrived
	start := time.Now()
	r.svc.Stop()
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("Stop 에 %v 걸림", d)
	}
	select {
	case <-canceled:
	case <-time.After(5 * time.Second):
		t.Fatal("보내는 중인 요청이 취소되지 않음")
	}
	// 멈춘 뒤 Notify 는 버리고 막히지 않는다.
	r.svc.Notify(context.Background(), devID(2), r.exp(time.Hour))
	if r.svc.Dropped() != 1 {
		t.Fatalf("멈춘 뒤 버린 수 = %d", r.svc.Dropped())
	}
	r.svc.Stop() // 두 번 불러도 됨
}

// TestCoalesceFutureEntriesPruned: 벽시계가 앞으로 튀었다 돌아오면 묶기 지도에 "미래" 항목이 남는다.
// 정리가 그 시각까지 멈추지 않고 미래 항목을 지난 것으로 보고 지운다(S10a 넓은 검정 4번).
func TestCoalesceFutureEntriesPruned(t *testing.T) {
	r := newRig(t, rigOpts{})
	exp := r.exp(72 * time.Hour)
	r.clk.Advance(24 * time.Hour)
	for i := range 50 {
		r.svc.Notify(context.Background(), devID(byte(i)), exp)
	}
	if n := r.svc.coalesceLen(); n != 50 {
		t.Fatalf("지도 크기 = %d", n)
	}
	r.clk.Set(t0.Add(time.Second)) // 시계가 다시 뒤로
	for i := 100; i < 110; i++ {
		r.svc.Notify(context.Background(), devID(byte(i)), exp)
	}
	if n := r.svc.coalesceLen(); n != 10 {
		t.Fatalf("미래 항목이 남음: 지도 크기 = %d, want 10", n)
	}
	// 미래 항목이던 기기도 바로 다시 넣는다(알림을 잃지 않음).
	q := r.svc.queued.Load()
	r.svc.Notify(context.Background(), devID(0), exp)
	if r.svc.queued.Load() != q+1 {
		t.Fatal("미래 항목 기기가 묶임")
	}
	r.clk.Advance(31 * time.Second)
	r.svc.Notify(context.Background(), devID(200), exp)
	if n := r.svc.coalesceLen(); n != 1 {
		t.Fatalf("30초 뒤 지도 크기 = %d, want 1", n)
	}
}

// TestQueueFullLoggedWhileRunning: 대기열이 꽉 차 버리면 돌아가는 동안에도 로그 한 줄(1분에 한 번)이 남는다.
// 종료 로그의 개수는 꽉 차 버린 것만 센다(멈춘 뒤 버린 것은 빼고)(S10a 넓은 검정 5번).
func TestQueueFullLoggedWhileRunning(t *testing.T) {
	hold := make(chan struct{})
	r := newRig(t, rigOpts{queue: 1, workers: 1, apns: func(_ int, rq *http.Request, _ []byte) (int, string) {
		select {
		case <-hold:
		case <-rq.Context().Done():
		}
		return 200, ""
	}})
	exp := r.exp(time.Hour)
	for i := range 20 {
		id := devID(byte(i))
		r.st.set(id, "apns", apnsTok)
		r.svc.Notify(context.Background(), id, exp)
	}
	full := r.svc.full.Load()
	if full < 10 || full != r.svc.Dropped() {
		t.Fatalf("꽉 차 버린 수 %d, 버린 수 %d", full, r.svc.Dropped())
	}
	if n := strings.Count(r.log.String(), "queue_full"); n != 1 {
		t.Fatalf("queue_full 로그 %d 줄, want 1:\n%s", n, r.log.String())
	}
	// 1분 뒤 또 넘치면 한 줄 더.
	r.clk.Advance(61 * time.Second)
	for i := 100; i < 110; i++ {
		r.svc.Notify(context.Background(), devID(byte(i)), r.exp(time.Hour))
	}
	if n := strings.Count(r.log.String(), "queue_full"); n != 2 {
		t.Fatalf("queue_full 로그 %d 줄, want 2", n)
	}
	close(hold)
	r.svc.Stop()
	before := r.svc.full.Load()
	r.svc.Notify(context.Background(), devID(250), r.exp(time.Hour))
	if r.svc.full.Load() != before || r.svc.Dropped() != before+1 {
		t.Fatalf("멈춘 뒤 버림이 꽉 참으로 셈: full %d dropped %d", r.svc.full.Load(), r.svc.Dropped())
	}
	if !strings.Contains(r.log.String(), "개수="+strconv.FormatInt(before, 10)) {
		t.Fatalf("종료 로그 = %s", r.log.String())
	}
}

// TestAuthPauseClockBackwards: 쉬는 중 시계가 크게 뒤로 가도 쉬기가 그만큼 길어지지 않는다.
func TestAuthPauseClockBackwards(t *testing.T) {
	var p authPause
	p.fail(t0)
	if !p.active(t0.Add(59*time.Second)) || p.active(t0.Add(61*time.Second)) {
		t.Fatal("1분 쉬기가 아님")
	}
	if p.active(t0.Add(-24 * time.Hour)) {
		t.Fatal("시계가 하루 뒤로 가자 하루 넘게 쉼")
	}
	// 실패가 이어지면 두 배, 최대 20분.
	now := t0
	for range 10 {
		now = now.Add(21 * time.Minute)
		p.fail(now)
	}
	if p.length != authPauseMax {
		t.Fatalf("쉬기 길이 = %v", p.length)
	}
	// 쉬는 중 다른 일꾼의 실패는 길이를 늘리지 않는다.
	p.ok()
	p.fail(t0)
	p.fail(t0.Add(time.Second))
	if p.length != authPauseMin {
		t.Fatalf("겹친 실패에 길이 = %v", p.length)
	}
}
