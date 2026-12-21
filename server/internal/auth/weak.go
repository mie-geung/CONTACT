package auth

import (
	"bytes"
	"encoding/hex"
)

// 약한 Ed25519 공개 열쇠(PROTOCOL 4.3·6.1, S2 넓은 검정 1번).
//
// Go crypto/ed25519.Verify 는 작은 위수 점(위수 1·2·4·8)이나 정규형이 아닌 인코딩(y ≥ p)도
// 공개 열쇠로 받아들인다. 이런 "열쇠"는 비밀 열쇠 없이도 아무 메시지에나 맞는 서명을 만들 수 있다
// (예: 항등원 열쇠 01 00…00 + 서명 01 00…00 ‖ 0…0). 그래서 기기 등록에서 서명을 보기 전에 막는다.
// 목록은 앱 isWeakEd25519PublicKey(primitives.dart)와 같다.

// smallOrderY 는 위수 8 이하 점 8개의 y 좌표(리틀엔디언 32바이트, 맨 위 비트 = x 부호 비트를 뺀 값)다.
// 점 8개 = y 값 5개 × x 부호(y=1 은 x=0, y=−1 은 x=0 이라 부호 비트만 다른 인코딩이 있음).
var smallOrderY = func() [][]byte {
	hexes := []string{
		"0000000000000000000000000000000000000000000000000000000000000000", // y = 0 (위수 4)
		"0100000000000000000000000000000000000000000000000000000000000000", // y = 1 (항등원)
		"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", // y = −1 (위수 2)
		"26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05", // 위수 8
		"c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a", // 위수 8
	}
	out := make([][]byte, len(hexes))
	for i, h := range hexes {
		b, err := hex.DecodeString(h)
		if err != nil || len(b) != 32 {
			panic("auth: 약한 열쇠 목록이 틀림")
		}
		out[i] = b
	}
	return out
}()

// fieldP 는 2^255 − 19 (리틀엔디언).
var fieldP = func() []byte {
	b, _ := hex.DecodeString("edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
	return b
}()

// IsWeakEd25519PublicKey 는 pub 이 작은 위수 점이거나 정규형이 아닌 인코딩(y ≥ p)이면 true.
// 길이가 32가 아니어도 true(쓸 수 없는 열쇠).
func IsWeakEd25519PublicKey(pub []byte) bool {
	if len(pub) != 32 {
		return true
	}
	y := make([]byte, 32)
	copy(y, pub)
	y[31] &= 0x7f // x 부호 비트를 뺀다(두 부호 모두 같은 y)
	for _, w := range smallOrderY {
		if bytes.Equal(y, w) {
			return true
		}
	}
	// y ≥ p 인지 리틀엔디언으로 위 바이트부터 비교한다.
	for i := 31; i >= 0; i-- {
		if y[i] != fieldP[i] {
			return y[i] > fieldP[i]
		}
	}
	return true // y == p
}
