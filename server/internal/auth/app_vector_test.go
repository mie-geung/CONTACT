package auth

// 앱(Dart)과 같은 서명 벡터 파일을 읽어 서버 쪽 결과가 같은지 확인한다(S4).
// 같은 파일을 앱 테스트(app/test/net/signer_test.dart)도 읽는다.
// 한쪽 구현만 바뀌면 다른 쪽 테스트가 깨진다.

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"os"
	"testing"
)

type appVector struct {
	SeedHex     string `json:"seed_hex"`
	SignPubB64u string `json:"sign_pub_b64u"`
	DeviceID    string `json:"device_id"`
	Cases       []struct {
		Name       string `json:"name"`
		Method     string `json:"method"`
		RequestURI string `json:"request_uri"`
		Ts         string `json:"ts"`
		Nonce      string `json:"nonce"`
		BodyB64u   string `json:"body_b64u"`
		SigningHex string `json:"signing_bytes_hex"`
		SigB64u    string `json:"sig_b64u"`
	} `json:"cases"`
}

func TestSignatureVectorFromApp(t *testing.T) {
	data, err := os.ReadFile("testdata/app_signature_vector.json")
	if err != nil {
		t.Fatal(err)
	}
	var v appVector
	if err := json.Unmarshal(data, &v); err != nil {
		t.Fatal(err)
	}
	b := base64.RawURLEncoding
	seed, err := hex.DecodeString(v.SeedHex)
	if err != nil || len(seed) != ed25519.SeedSize {
		t.Fatalf("seed: %v", err)
	}
	priv := ed25519.NewKeyFromSeed(seed)
	pub := priv.Public().(ed25519.PublicKey)
	if got := b.EncodeToString(pub); got != v.SignPubB64u {
		t.Fatalf("sign_pub = %s, 벡터 %s", got, v.SignPubB64u)
	}
	id := DeviceIDFromPub(pub)
	if got := b.EncodeToString(id[:]); got != v.DeviceID {
		t.Fatalf("device_id = %s, 벡터 %s", got, v.DeviceID)
	}
	if len(v.Cases) < 3 {
		t.Fatalf("경우가 너무 적음: %d", len(v.Cases))
	}
	for _, c := range v.Cases {
		body, err := b.DecodeString(c.BodyB64u)
		if err != nil {
			t.Fatalf("%s body: %v", c.Name, err)
		}
		want, err := hex.DecodeString(c.SigningHex)
		if err != nil {
			t.Fatalf("%s hex: %v", c.Name, err)
		}
		got := SigningBytes(c.Method, c.RequestURI, c.Ts, c.Nonce, body)
		if !bytes.Equal(got, want) {
			t.Fatalf("%s: 서명할 바이트가 다름\n got %q\nwant %q", c.Name, got, want)
		}
		sig, err := b.DecodeString(c.SigB64u)
		if err != nil {
			t.Fatalf("%s sig: %v", c.Name, err)
		}
		// Ed25519 는 같은 열쇠·같은 메시지면 서명이 늘 같다.
		if !bytes.Equal(ed25519.Sign(priv, got), sig) {
			t.Fatalf("%s: 서명이 다름", c.Name)
		}
		if !ed25519.Verify(pub, got, sig) {
			t.Fatalf("%s: 검증 실패", c.Name)
		}
	}
}
