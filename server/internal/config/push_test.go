package config

import (
	"errors"
	"io"
	"strings"
	"testing"
)

// TestPartialConfigFails(설정 쪽): APNs 네 값 중 일부만 있으면 잘못된 사용이고, 오류에는 빠진 필드 이름만 있다.
// FCM project_id 가 서비스 계정 JSON 과 다른 경우는 push 패키지 시험(TestPartialConfigFails)이 본다.
func TestPartialConfigFails(t *testing.T) {
	full := `"apns_key_path":"/secret/k.p8","apns_key_id":"ABCDE12345","apns_team_id":"TEAM123456","apns_topic":"app.mie.connect"`
	// 모두 있으면 켬, 모두 비면 꺼짐.
	cfg, err := Load([]string{"-config", writeFile(t, "{"+full+"}")}, io.Discard)
	if err != nil || !cfg.APNSEnabled() || cfg.FCMEnabled() {
		t.Fatalf("네 값 모두 = %v apns=%v fcm=%v", err, cfg.APNSEnabled(), cfg.FCMEnabled())
	}
	cfg, err = Load(nil, io.Discard)
	if err != nil || cfg.APNSEnabled() || cfg.FCMEnabled() {
		t.Fatalf("기본 = %v", err)
	}
	cases := []struct {
		name, body, want string
	}{
		{"key_path 없음", `{"apns_key_id":"ABCDE12345","apns_team_id":"TEAM123456","apns_topic":"app.mie.connect"}`, "apns_key_path"},
		{"topic·team 없음", `{"apns_key_path":"/secret/k.p8","apns_key_id":"ABCDE12345"}`, "apns_team_id, apns_topic"},
		{"key_id 모양", `{"apns_key_path":"/s","apns_key_id":"abcde12345","apns_team_id":"TEAM123456","apns_topic":"app.mie.connect"}`, "apns_key_id"},
		{"team_id 길이", `{"apns_key_path":"/s","apns_key_id":"ABCDE12345","apns_team_id":"TEAM12345","apns_topic":"app.mie.connect"}`, "apns_team_id"},
		{"topic 줄바꿈", `{"apns_key_path":"/s","apns_key_id":"ABCDE12345","apns_team_id":"TEAM123456","apns_topic":"app.mie\ncontact"}`, "apns_topic"},
		{"FCM project 만", `{"fcm_project_id":"contact-123"}`, "fcm_credentials_path"},
		{"FCM project 모양", `{"fcm_project_id":"Contact/../x","fcm_credentials_path":"/s/f.json"}`, "fcm_project_id"},
	}
	for _, c := range cases {
		_, err := Load([]string{"-config", writeFile(t, c.body)}, io.Discard)
		if !errors.Is(err, ErrUsage) {
			t.Errorf("%s: err = %v, 잘못된 사용이어야 함", c.name, err)
			continue
		}
		if !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: 오류 %q 에 %q 없음", c.name, err, c.want)
		}
		// 값(경로·ID)은 오류에 넣지 않는다.
		for _, secret := range []string{"/secret/k.p8", "ABCDE12345", "TEAM123456", "abcde12345", "Contact/../x"} {
			if strings.Contains(err.Error(), secret) {
				t.Errorf("%s: 오류에 값 %q 가 들어감: %q", c.name, secret, err)
			}
		}
	}
	// FCM 은 서비스 계정 파일 하나만으로 켜진다.
	cfg, err = Load([]string{"-config", writeFile(t, `{"fcm_credentials_path":"/s/f.json"}`)}, io.Discard)
	if err != nil || !cfg.FCMEnabled() || cfg.APNSEnabled() {
		t.Fatalf("FCM 만 = %v", err)
	}
}

// TestCredentialsDirectoryExpansion: 맨 앞의 ${CREDENTIALS_DIRECTORY} 만 환경 변수 값으로 바뀐다.
// 비어 있으면 시작 실패, 다른 변수·중간의 글자는 그대로.
func TestCredentialsDirectoryExpansion(t *testing.T) {
	body := `{"apns_key_path":"${CREDENTIALS_DIRECTORY}/apns.p8","apns_key_id":"ABCDE12345","apns_team_id":"TEAM123456","apns_topic":"app.mie.connect","fcm_credentials_path":"${CREDENTIALS_DIRECTORY}/fcm.json"}`
	p := writeFile(t, body)
	t.Setenv(CredentialsDirVar, "/run/credentials/contact-server.service")
	cfg, err := Load([]string{"-config", p}, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.APNSKeyPath != "/run/credentials/contact-server.service/apns.p8" || cfg.FCMCredentialsPath != "/run/credentials/contact-server.service/fcm.json" {
		t.Fatalf("바뀐 경로 = %q %q", cfg.APNSKeyPath, cfg.FCMCredentialsPath)
	}

	t.Setenv(CredentialsDirVar, "")
	_, err = Load([]string{"-config", p}, io.Discard)
	if !errors.Is(err, ErrUsage) || !strings.Contains(err.Error(), "CREDENTIALS_DIRECTORY") {
		t.Fatalf("변수 비었을 때 = %v", err)
	}

	// 다른 변수·중간에 있는 글자는 바꾸지 않는다.
	t.Setenv(CredentialsDirVar, "/run/c")
	t.Setenv("HOME", "/home/x")
	c := Config{APNSKeyPath: "${HOME}/k.p8", FCMCredentialsPath: "/a/${CREDENTIALS_DIRECTORY}/f.json"}
	if err := c.ExpandCredentials(func(k string) string {
		if k == CredentialsDirVar {
			return "/run/c"
		}
		return "/home/x"
	}); err != nil {
		t.Fatal(err)
	}
	if c.APNSKeyPath != "${HOME}/k.p8" || c.FCMCredentialsPath != "/a/${CREDENTIALS_DIRECTORY}/f.json" {
		t.Fatalf("바꾸면 안 되는 값이 바뀜: %q %q", c.APNSKeyPath, c.FCMCredentialsPath)
	}
}
