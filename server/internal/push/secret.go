package push

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"strings"

	"github.com/mie-geung/contact/server/internal/config"
)

// maxSecretFile 은 비밀 파일 최대 크기다.
const maxSecretFile = 64 << 10

// readSecretFile 은 비밀 파일을 시작할 때 한 번 읽는다(나중에 바뀌어도 다시 읽지 않음 — 바꾸면 서비스 다시 시작).
// 일반 파일, 64KiB 이하. 다른 사용자(o) 권한 비트가 하나라도 있으면 실패, 그룹(g) 비트는 경고만
// (systemd 자격 증명 폴더는 ACL 을 써서 그룹 비트가 보일 수 있다). 오류·경고에는 필드 이름만 넣는다(경로 없음).
func readSecretFile(path, field string, warn func(string)) ([]byte, error) {
	fi, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("%w: %s 파일을 찾을 수 없거나 읽을 수 없습니다(%s)", ErrConfig, field, fsReason(err))
	}
	if !fi.Mode().IsRegular() {
		return nil, fmt.Errorf("%w: %s 가 일반 파일이 아닙니다", ErrConfig, field)
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("%w: %s 파일을 열 수 없습니다(%s)", ErrConfig, field, fsReason(err))
	}
	defer f.Close()
	fi2, err := f.Stat()
	if err != nil || !os.SameFile(fi, fi2) || !fi2.Mode().IsRegular() {
		return nil, fmt.Errorf("%w: %s 파일이 확인하는 사이 바뀌었습니다", ErrConfig, field)
	}
	if fi2.Size() > maxSecretFile {
		return nil, fmt.Errorf("%w: %s 파일이 너무 큽니다(64KiB 이하)", ErrConfig, field)
	}
	perm := fi2.Mode().Perm()
	if perm&0o007 != 0 {
		return nil, fmt.Errorf("%w: %s 파일을 다른 사용자가 읽거나 쓸 수 있습니다(권한 %o). chmod 600 으로 바꾸세요", ErrConfig, field, perm)
	}
	if perm&0o070 != 0 {
		warn(fmt.Sprintf("경고: %s 파일에 그룹 권한이 있습니다(권한 %o). 가능하면 chmod 600", field, perm))
	}
	data, err := io.ReadAll(io.LimitReader(f, maxSecretFile+1))
	if err != nil {
		return nil, fmt.Errorf("%w: %s 파일을 읽을 수 없습니다", ErrConfig, field)
	}
	if len(data) > maxSecretFile {
		return nil, fmt.Errorf("%w: %s 파일이 너무 큽니다(64KiB 이하)", ErrConfig, field)
	}
	return data, nil
}

// fsReason 은 파일 오류를 경로 없는 짧은 낱말로 바꾼다(os 오류 문자열에는 경로가 들어 있다).
func fsReason(err error) string {
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return "없음"
	case errors.Is(err, fs.ErrPermission):
		return "권한 없음"
	default:
		return "오류"
	}
}

// onePEM 은 정확히 PEM 블록 하나(종류 want)만 있는지 보고 내용을 돌려준다.
func onePEM(data []byte, want string) ([]byte, bool) {
	block, rest := pem.Decode(data)
	if block == nil || block.Type != want || len(block.Headers) != 0 {
		return nil, false
	}
	if len(bytes.TrimSpace(rest)) != 0 {
		return nil, false
	}
	return block.Bytes, true
}

// parseAPNsKey 는 Apple .p8(PEM "PRIVATE KEY" 하나, PKCS#8 EC P-256)을 읽는다.
func parseAPNsKey(data []byte) (*ecdsa.PrivateKey, error) {
	der, ok := onePEM(data, "PRIVATE KEY")
	if !ok {
		return nil, fmt.Errorf("%w: apns_key_path 파일이 PEM PRIVATE KEY 블록 하나가 아닙니다", ErrConfig)
	}
	k, err := x509.ParsePKCS8PrivateKey(der)
	if err != nil {
		return nil, fmt.Errorf("%w: apns_key_path 열쇠를 읽을 수 없습니다(PKCS#8)", ErrConfig)
	}
	ec, ok := k.(*ecdsa.PrivateKey)
	if !ok || ec.Curve != elliptic.P256() {
		return nil, fmt.Errorf("%w: apns_key_path 열쇠가 EC P-256 이 아닙니다", ErrConfig)
	}
	return ec, nil
}

// serviceAccount 는 FCM 서비스 계정 JSON 에서 쓰는 값이다.
type serviceAccount struct {
	clientEmail string
	projectID   string
	key         *rsa.PrivateKey
}

// parseServiceAccount 는 Google 서비스 계정 JSON 을 읽는다. 모르는 필드는 무시(Google 이 필드를 더 넣으므로).
// token_uri 가 있으면 고정 주소와 같아야 한다 — 서버는 그 값을 따라가지 않고 늘 고정 주소를 쓴다
// (설정 파일이 서버를 엉뚱한 주소로 보내지 못하게).
func parseServiceAccount(data []byte) (serviceAccount, error) {
	var raw struct {
		Type        string `json:"type"`
		ProjectID   string `json:"project_id"`
		ClientEmail string `json:"client_email"`
		PrivateKey  string `json:"private_key"`
		TokenURI    string `json:"token_uri"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 파일이 JSON 이 아닙니다", ErrConfig)
	}
	if raw.Type != "service_account" {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 type 이 service_account 가 아닙니다", ErrConfig)
	}
	if !validEmail(raw.ClientEmail) {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 client_email 이 없거나 틀렸습니다", ErrConfig)
	}
	if !config.ValidFCMProjectID(raw.ProjectID) {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 project_id 가 없거나 틀렸습니다", ErrConfig)
	}
	if raw.TokenURI != "" && raw.TokenURI != googleTokenURI {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 token_uri 가 %s 가 아닙니다", ErrConfig, googleTokenURI)
	}
	der, ok := onePEM([]byte(raw.PrivateKey), "PRIVATE KEY")
	if !ok {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 private_key 가 PEM PRIVATE KEY 블록 하나가 아닙니다", ErrConfig)
	}
	k, err := x509.ParsePKCS8PrivateKey(der)
	if err != nil {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 private_key 를 읽을 수 없습니다(PKCS#8)", ErrConfig)
	}
	rk, ok := k.(*rsa.PrivateKey)
	if !ok || rk.N.BitLen() < 2048 {
		return serviceAccount{}, fmt.Errorf("%w: fcm_credentials_path 의 private_key 가 RSA 2048비트 이상이 아닙니다", ErrConfig)
	}
	return serviceAccount{clientEmail: raw.ClientEmail, projectID: raw.ProjectID, key: rk}, nil
}

// validEmail 은 JWT iss 로 넣을 서비스 계정 주소 모양(출력 가능한 ASCII, 공백 없음, @ 하나, 254자 이하)인지 본다.
func validEmail(s string) bool {
	if len(s) < 3 || len(s) > 254 || strings.Count(s, "@") != 1 || s[0] == '@' || s[len(s)-1] == '@' {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] <= 0x20 || s[i] >= 0x7f {
			return false
		}
	}
	return true
}
