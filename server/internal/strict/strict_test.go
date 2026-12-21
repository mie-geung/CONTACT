package strict

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
)

func TestB64uStrict(t *testing.T) {
	good := make([]byte, 16)
	for i := range good {
		good[i] = byte(i * 17)
	}
	enc := base64.RawURLEncoding.EncodeToString(good)
	if len(enc) != 22 || EncodedLen(16) != 22 || EncodedLen(32) != 43 || EncodedLen(64) != 86 {
		t.Fatalf("길이 계산이 틀림: %d", len(enc))
	}
	if got, err := B64u(enc, 16); err != nil || !bytes.Equal(got, good) {
		t.Fatalf("올바른 값을 거절: %v", err)
	}
	// 마지막 글자의 남는 비트가 0이 아닌 값(정규형 아님). 16바이트 = 22글자에서 마지막 글자는 2비트만 쓴다.
	nonCanon := enc[:21] + "B"
	if enc[21] == 'B' {
		nonCanon = enc[:21] + "C"
	}
	bad := []string{
		enc + "==",                   // 패딩
		enc[:21] + "=",               // 패딩으로 길이 맞춤
		enc[:11] + "\n" + enc[11:21], // 줄바꿈(길이는 맞음)
		enc[:11] + "\r" + enc[11:21], // CR
		enc[:21] + "+",               // 표준 base64 글자
		enc[:21] + "/",               // 표준 base64 글자
		enc[:21] + " ",               // 공백
		enc[:21] + ".",               // 다른 글자
		nonCanon,                     // 정규형 아님
		enc[:21],                     // 짧음
		enc + "A",                    // 김
		"",                           // 빈 값
	}
	for _, s := range bad {
		if _, err := B64u(s, 16); err == nil {
			t.Errorf("거절해야 함: %q", s)
		}
	}
	// 범위 판
	if _, err := B64uRange(B64uEncode([]byte{1}), 1, 10); err != nil {
		t.Errorf("1바이트 거절: %v", err)
	}
	if _, err := B64uRange("", 1, 10); !errors.Is(err, ErrBadRequest) {
		t.Errorf("빈 값 = %v", err)
	}
	if _, err := B64uRange(B64uEncode(make([]byte, 11)), 1, 10); !errors.Is(err, ErrTooLarge) {
		t.Errorf("11바이트 = %v, want ErrTooLarge", err)
	}
	if _, err := B64uRange("A", 1, 10); !errors.Is(err, ErrBadRequest) {
		t.Errorf("길이 1(나머지 1) = %v", err)
	}
	if _, err := B64uRange("AA\n", 1, 10); !errors.Is(err, ErrBadRequest) {
		t.Errorf("줄바꿈 = %v", err)
	}
}

type sample struct {
	To  string   `json:"to"`
	TTL int64    `json:"ttl"`
	IDs []string `json:"ids"`
}

func TestJSONDuplicateKeyRejected(t *testing.T) {
	var s sample
	if err := DecodeJSON([]byte(`{"to":"a","to":"b"}`), &s); !errors.Is(err, ErrBadRequest) {
		t.Fatalf("중복 키 = %v", err)
	}
	// 이스케이프로 같은 키를 다르게 쓴 경우도 같은 키다.
	if err := DecodeJSON([]byte(`{"to":"a","\u0074o":"b"}`), &s); !errors.Is(err, ErrBadRequest) {
		t.Fatalf("이스케이프 중복 키 = %v", err)
	}
}

func TestJSONKeyCaseMismatchRejected(t *testing.T) {
	var s sample
	for _, in := range []string{`{"TO":"a"}`, `{"To":"a"}`, `{"tTl":1}`} {
		if err := DecodeJSON([]byte(in), &s); !errors.Is(err, ErrBadRequest) {
			t.Errorf("%s = %v", in, err)
		}
	}
	if err := DecodeJSON([]byte(`{"to":"a","ttl":3600,"ids":["x"]}`), &s); err != nil {
		t.Fatalf("올바른 값 거절: %v", err)
	}
	if s.To != "a" || s.TTL != 3600 || len(s.IDs) != 1 {
		t.Fatalf("값 = %+v", s)
	}
}

func TestJSONDepthLimit(t *testing.T) {
	type deep struct {
		A [][]string `json:"a"`
		B [][][]any  `json:"b"`
	}
	var d deep
	if err := DecodeJSON([]byte(`{"a":[["x"]]}`), &d); err != nil {
		t.Fatalf("깊이 3 거절: %v", err)
	}
	if err := DecodeJSON([]byte(`{"b":[[[1]]]}`), &d); !errors.Is(err, ErrBadRequest) {
		t.Fatalf("깊이 4 = %v", err)
	}
	// 최상위가 객체가 아님
	for _, in := range []string{`[]`, `"x"`, `1`, `null`, ``, ` `} {
		var s sample
		if err := DecodeJSON([]byte(in), &s); !errors.Is(err, ErrBadRequest) {
			t.Errorf("%q = %v", in, err)
		}
	}
}

func TestUnknownFieldRejected(t *testing.T) {
	var s sample
	if err := DecodeJSON([]byte(`{"to":"a","x":1}`), &s); !errors.Is(err, ErrBadRequest) {
		t.Fatalf("모르는 필드 = %v", err)
	}
	// 형이 틀림
	for _, in := range []string{`{"ttl":"3600"}`, `{"ttl":3600.5}`, `{"ttl":1e3}`, `{"to":1}`, `{"ids":"x"}`, `{"ids":[1]}`} {
		if err := DecodeJSON([]byte(in), &s); !errors.Is(err, ErrBadRequest) {
			t.Errorf("%s = %v", in, err)
		}
	}
	// 잘못된 UTF-8
	if err := DecodeJSON([]byte("{\"to\":\"\xff\"}"), &s); !errors.Is(err, ErrBadRequest) {
		t.Errorf("잘못된 UTF-8 = %v", err)
	}
}

func TestTrailingDataRejected(t *testing.T) {
	var s sample
	for _, in := range []string{`{"to":"a"}{}`, `{"to":"a"} x`, `{"to":"a"}]`, `{"to":"a"} 1`} {
		if err := DecodeJSON([]byte(in), &s); !errors.Is(err, ErrBadRequest) {
			t.Errorf("%q = %v", in, err)
		}
	}
	if err := DecodeJSON([]byte("{\"to\":\"a\"}\n"), &s); err != nil {
		t.Errorf("끝 줄바꿈은 허용: %v", err)
	}
}

func TestContentType(t *testing.T) {
	ok := []string{"application/json", "application/json; charset=utf-8", "Application/JSON; Charset=UTF-8", "application/json;charset=utf-8"}
	for _, v := range ok {
		h := http.Header{"Content-Type": {v}}
		if err := ContentType(h, "application/json"); err != nil {
			t.Errorf("%q 거절: %v", v, err)
		}
	}
	bad := []string{"", "text/plain", "application/json; charset=latin1", "application/json; charset=utf-8; x=y", "application/jsonx", "application/json; boundary=x", "application/json; charset=utf-8; charset=utf-8"}
	for _, v := range bad {
		h := http.Header{"Content-Type": {v}}
		if err := ContentType(h, "application/json"); !errors.Is(err, ErrMediaType) {
			t.Errorf("%q = %v", v, err)
		}
	}
	if err := ContentType(http.Header{}, "application/json"); !errors.Is(err, ErrMediaType) {
		t.Error("헤더 없음 허용")
	}
	if err := ContentType(http.Header{"Content-Type": {"application/json", "application/json"}}, "application/json"); !errors.Is(err, ErrMediaType) {
		t.Error("헤더 두 개 허용")
	}
}

func TestQueryStrict(t *testing.T) {
	q, err := Query("after=12&limit=100", "after", "limit")
	if err != nil || q["after"] != "12" || q["limit"] != "100" {
		t.Fatalf("q=%v err=%v", q, err)
	}
	if q, err := Query("", "after"); err != nil || len(q) != 0 {
		t.Fatalf("빈 쿼리: %v %v", q, err)
	}
	bad := []string{"x=1", "after=1&after=2", "after=", "after", "after=1&", "&after=1", "after=%31", "after=+1", "after=1;limit=2", "After=1", "after=1&limit=a.b"}
	for _, raw := range bad {
		if _, err := Query(raw, "after", "limit"); err == nil {
			t.Errorf("거절해야 함: %q", raw)
		}
	}
	// 정수
	for s, want := range map[string]int64{"0": 0, "1": 1, "9223372036854775807": 9223372036854775807} {
		if n, err := Uint(s); err != nil || n != want {
			t.Errorf("Uint(%q) = %d %v", s, n, err)
		}
	}
	for _, s := range []string{"", "00", "01", "-1", "+1", "1a", "9223372036854775808", "99999999999999999999", " 1"} {
		if _, err := Uint(s); err == nil {
			t.Errorf("Uint(%q) 허용", s)
		}
	}
}

func TestAbsoluteFormRequestRejected(t *testing.T) {
	r := httptest.NewRequest(http.MethodGet, "/v1/envelopes", nil)
	if err := RequestTarget(r); err != nil {
		t.Fatal(err)
	}
	r.RequestURI = "http://example.com/v1/envelopes"
	if err := RequestTarget(r); err == nil {
		t.Fatal("절대 주소 형식 허용")
	}
	r.RequestURI = "*"
	if err := RequestTarget(r); err == nil {
		t.Fatal("* 허용")
	}
}

func TestReadBody(t *testing.T) {
	rec := httptest.NewRecorder()
	r := httptest.NewRequest(http.MethodPost, "/", strings.NewReader("abcd"))
	if b, err := ReadBody(rec, r, 4); err != nil || string(b) != "abcd" {
		t.Fatalf("%q %v", b, err)
	}
	r = httptest.NewRequest(http.MethodPost, "/", strings.NewReader("abcde"))
	if _, err := ReadBody(rec, r, 4); !errors.Is(err, ErrTooLarge) {
		t.Fatalf("Content-Length 초과 = %v", err)
	}
	// Content-Length 를 모르는 경우(-1)에도 읽다가 멈춘다.
	r = httptest.NewRequest(http.MethodPost, "/", strings.NewReader("abcde"))
	r.ContentLength = -1
	if _, err := ReadBody(rec, r, 4); !errors.Is(err, ErrTooLarge) {
		t.Fatalf("읽다가 초과 = %v", err)
	}
}

func FuzzB64u(f *testing.F) {
	f.Add("AAAAAAAAAAAAAAAAAAAAAA", 16)
	f.Add("AAAAAAAAAAAAAAAAAAAAAB", 16)
	f.Add("AAAA\nAAAAAAAAAAAAAAAAA", 16)
	f.Add("AA==", 1)
	f.Fuzz(func(t *testing.T, s string, n int) {
		if n < 0 || n > 200 {
			return
		}
		out, err := B64u(s, n)
		if err != nil {
			return
		}
		// 받아들였다면: 길이가 정확하고, 다시 쓰면 입력과 똑같아야 한다(정규형).
		if len(out) != n || B64uEncode(out) != s {
			t.Fatalf("정규형이 아닌 값을 받아들임: %q", s)
		}
	})
}

func FuzzStrictJSON(f *testing.F) {
	f.Add([]byte(`{"to":"a","ttl":3600,"ids":["x"]}`))
	f.Add([]byte(`{"to":"a","to":"b"}`))
	f.Add([]byte(`{"TO":"a"}`))
	f.Add([]byte(`{"ids":[[[]]]}`))
	f.Fuzz(func(t *testing.T, data []byte) {
		var s sample
		if err := DecodeJSON(data, &s); err != nil {
			if !errors.Is(err, ErrBadRequest) {
				t.Fatalf("다른 종류의 오류: %v", err)
			}
			return
		}
		// 받아들였다면: 다시 JSON 으로 쓴 것도 받아들이고 같은 값이 나와야 한다.
		again, err := json.Marshal(s)
		if err != nil {
			t.Fatal(err)
		}
		var s2 sample
		if err := DecodeJSON(again, &s2); err != nil || !reflect.DeepEqual(s, s2) {
			t.Fatalf("왕복 실패: %q → %q (%v)", data, again, err)
		}
	})
}
