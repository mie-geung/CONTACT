// Package strict 는 요청을 "엄격하게" 읽는 함수들을 모아 둔다(PROTOCOL 1·3.1장).
//
// 모든 핸들러는 요청 값을 이 패키지로만 읽는다. Go 표준 함수만 쓰면 생기는 빈틈을 막는다:
//   - base64.RawURLEncoding.Strict() 는 '\r'·'\n' 을 조용히 무시한다 → 글자를 먼저 검사한다.
//   - encoding/json 은 키를 대소문자 무시로 맞추고("TO" 가 to 에 들어감), 같은 키 두 번을 허용한다
//     → 토큰 단위로 미리 훑어 키 모양을 정확히 확인한다.
package strict

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"unicode/utf8"
)

// 오류 종류. 핸들러는 이것을 상태 코드로 바꾼다.
var (
	// ErrBadRequest 는 형식이 틀렸다는 뜻이다(400 bad_request).
	ErrBadRequest = errors.New("strict: 형식 오류")
	// ErrTooLarge 는 본문이 한도를 넘었다는 뜻이다(413 too_large).
	ErrTooLarge = errors.New("strict: 너무 큼")
	// ErrMediaType 은 Content-Type 이 틀렸다는 뜻이다(415 unsupported_media_type).
	ErrMediaType = errors.New("strict: Content-Type 틀림")
)

// MaxDepth 는 JSON 에서 허용하는 겹침 깊이다(최상위 객체 = 1).
const MaxDepth = 3

// ---------------------------------------------------------------------------
// b64u (RFC 4648 §5 base64url, 패딩 없음)

// isB64uChar 는 b64u 글자([A-Za-z0-9_-])인지 본다.
func isB64uChar(c byte) bool {
	return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_'
}

// IsB64uChars 는 s 의 모든 글자가 b64u 글자인지 본다(빈 문자열은 false).
func IsB64uChars(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if !isB64uChar(s[i]) {
			return false
		}
	}
	return true
}

// EncodedLen 은 n 바이트를 패딩 없는 b64u 로 썼을 때의 글자 수다(16 → 22, 32 → 43, 64 → 86).
func EncodedLen(n int) int { return base64.RawURLEncoding.EncodedLen(n) }

// decodeB64u 는 글자를 먼저 검사한 뒤 정규형(남는 비트가 0)만 받아 푼다.
func decodeB64u(s string) ([]byte, error) {
	if !IsB64uChars(s) {
		return nil, ErrBadRequest
	}
	out, err := base64.RawURLEncoding.Strict().DecodeString(s)
	if err != nil {
		return nil, ErrBadRequest
	}
	return out, nil
}

// B64u 는 정확히 n 바이트가 되는 b64u 만 푼다. 길이를 먼저 보고 거른다.
func B64u(s string, n int) ([]byte, error) {
	if n <= 0 || len(s) != EncodedLen(n) {
		return nil, ErrBadRequest
	}
	out, err := decodeB64u(s)
	if err != nil || len(out) != n {
		return nil, ErrBadRequest
	}
	return out, nil
}

// B64uRange 는 풀었을 때 minN~maxN 바이트인 b64u 만 푼다.
// 길이가 maxN 을 넘으면 ErrTooLarge 를 돌려준다(봉투 body 65,536 초과 → 413).
func B64uRange(s string, minN, maxN int) ([]byte, error) {
	if len(s) > EncodedLen(maxN) {
		return nil, ErrTooLarge
	}
	if minN < 1 || len(s) < EncodedLen(minN) {
		return nil, ErrBadRequest
	}
	out, err := decodeB64u(s)
	if err != nil || len(out) < minN || len(out) > maxN {
		return nil, ErrBadRequest
	}
	return out, nil
}

// B64uEncode 는 바이트를 패딩 없는 b64u 로 쓴다.
func B64uEncode(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// ---------------------------------------------------------------------------
// 정수

// Uint 는 앞자리 0 없는("0" 하나는 허용) 부호 없는 10진수를 int64 로 읽는다.
func Uint(s string) (int64, error) {
	if s == "" || len(s) > 19 {
		return 0, ErrBadRequest
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return 0, ErrBadRequest
		}
	}
	if len(s) > 1 && s[0] == '0' {
		return 0, ErrBadRequest
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil {
		return 0, ErrBadRequest
	}
	return n, nil
}

// ---------------------------------------------------------------------------
// 쿼리

// Query 는 원래 쿼리 문자열(r.URL.RawQuery)을 읽는다.
// 이름은 allowed 에 있는 것만, 각 한 번만, 값은 비어 있지 않고 [0-9A-Za-z_-] 글자만.
// 퍼센트 인코딩·'+'·';' 같은 글자는 모두 거절한다(서명한 문자열과 해석 결과가 어긋나지 않게).
func Query(raw string, allowed ...string) (map[string]string, error) {
	out := map[string]string{}
	if raw == "" {
		return out, nil
	}
	for _, part := range strings.Split(raw, "&") {
		name, value, ok := strings.Cut(part, "=")
		if !ok || value == "" || !IsB64uChars(value) {
			return nil, ErrBadRequest
		}
		known := false
		for _, a := range allowed {
			if name == a {
				known = true
				break
			}
		}
		if !known {
			return nil, ErrBadRequest
		}
		if _, dup := out[name]; dup {
			return nil, ErrBadRequest
		}
		out[name] = value
	}
	return out, nil
}

// ---------------------------------------------------------------------------
// 요청 대상·Content-Type·본문

// RequestTarget 은 요청 줄의 대상이 "/"로 시작하는 경로 형식인지 본다(절대 주소 형식이면 오류).
func RequestTarget(r *http.Request) error {
	if !strings.HasPrefix(r.RequestURI, "/") {
		return ErrBadRequest
	}
	return nil
}

// ContentType 은 Content-Type 헤더가 정확히 하나이고 want 인지 본다.
// 매개변수는 charset=utf-8(대소문자 무시) 하나만 허용한다(Dart http 가 붙이는 값).
func ContentType(h http.Header, want string) error {
	vals := h.Values("Content-Type")
	if len(vals) != 1 {
		return ErrMediaType
	}
	// mime.ParseMediaType 은 같은 매개변수 두 번을 하나로 합치므로 ';' 개수로 먼저 거른다.
	if strings.Count(vals[0], ";") > 1 {
		return ErrMediaType
	}
	mt, params, err := mime.ParseMediaType(vals[0])
	if err != nil || mt != want {
		return ErrMediaType
	}
	switch len(params) {
	case 0:
		return nil
	case 1:
		if cs, ok := params["charset"]; ok && strings.EqualFold(cs, "utf-8") {
			return nil
		}
	}
	return ErrMediaType
}

// ReadBody 는 본문을 최대 max 바이트까지 읽는다. 넘으면 ErrTooLarge(413).
// Content-Length 가 이미 한도를 넘으면 읽지 않고 바로 돌려준다.
func ReadBody(w http.ResponseWriter, r *http.Request, max int64) ([]byte, error) {
	if r.ContentLength > max {
		return nil, ErrTooLarge
	}
	if r.Body == nil {
		return nil, nil
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, max))
	if err != nil {
		var mbe *http.MaxBytesError
		if errors.As(err, &mbe) {
			return nil, ErrTooLarge
		}
		return nil, ErrBadRequest
	}
	return body, nil
}

// ---------------------------------------------------------------------------
// JSON

// DecodeJSON 은 data 를 dst(구조체 포인터)에 엄격하게 푼다.
//  1. UTF-8 이 올바른지
//  2. 토큰 단위 사전 검사: 최상위는 객체, 깊이 ≤ MaxDepth, 같은 키 두 번 없음,
//     키는 구조체 태그와 대소문자까지 정확히 같음
//  3. DisallowUnknownFields 로 디코드(형 검사)
//  4. 뒤에 남은 데이터 없음
func DecodeJSON(data []byte, dst any) error {
	rv := reflect.ValueOf(dst)
	if rv.Kind() != reflect.Pointer || rv.IsNil() {
		return ErrBadRequest
	}
	if !utf8.Valid(data) {
		return ErrBadRequest
	}
	if err := prescan(data, rv.Type().Elem()); err != nil {
		return err
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return ErrBadRequest
	}
	if _, err := dec.Token(); err != io.EOF {
		return ErrBadRequest
	}
	return nil
}

// prescan 은 토큰을 하나씩 읽으며 모양을 확인한다(값을 만들지 않음).
func prescan(data []byte, t reflect.Type) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	tok, err := dec.Token()
	if err != nil {
		return ErrBadRequest
	}
	if d, ok := tok.(json.Delim); !ok || d != '{' {
		return ErrBadRequest
	}
	if err := scanObject(dec, t, 1); err != nil {
		return err
	}
	if _, err := dec.Token(); err != io.EOF {
		return ErrBadRequest
	}
	return nil
}

func scanValue(dec *json.Decoder, t reflect.Type, tok json.Token, depth int) error {
	d, ok := tok.(json.Delim)
	if !ok {
		return nil // 숫자·문자열·참거짓·null: 형은 디코드 단계에서 본다.
	}
	switch d {
	case '{':
		return scanObject(dec, t, depth)
	case '[':
		return scanArray(dec, t, depth)
	}
	return ErrBadRequest
}

func scanObject(dec *json.Decoder, t reflect.Type, depth int) error {
	if depth > MaxDepth {
		return ErrBadRequest
	}
	fields := fieldsOf(t)
	seen := map[string]bool{}
	for dec.More() {
		tok, err := dec.Token()
		if err != nil {
			return ErrBadRequest
		}
		key, ok := tok.(string)
		if !ok || seen[key] {
			return ErrBadRequest
		}
		seen[key] = true
		ft, ok := fields[key]
		if !ok {
			return ErrBadRequest
		}
		vt, err := dec.Token()
		if err != nil {
			return ErrBadRequest
		}
		if err := scanValue(dec, ft, vt, depth+1); err != nil {
			return err
		}
	}
	if tok, err := dec.Token(); err != nil || tok != json.Delim('}') {
		return ErrBadRequest
	}
	return nil
}

func scanArray(dec *json.Decoder, t reflect.Type, depth int) error {
	if depth > MaxDepth {
		return ErrBadRequest
	}
	var elem reflect.Type
	if t != nil && (t.Kind() == reflect.Slice || t.Kind() == reflect.Array) {
		elem = t.Elem()
	}
	for dec.More() {
		tok, err := dec.Token()
		if err != nil {
			return ErrBadRequest
		}
		if err := scanValue(dec, elem, tok, depth+1); err != nil {
			return err
		}
	}
	if tok, err := dec.Token(); err != nil || tok != json.Delim(']') {
		return ErrBadRequest
	}
	return nil
}

var fieldCache sync.Map // reflect.Type → map[string]reflect.Type

// fieldsOf 는 구조체의 JSON 키 이름 → 필드 형 표를 만든다(구조체가 아니면 빈 표).
func fieldsOf(t reflect.Type) map[string]reflect.Type {
	for t != nil && t.Kind() == reflect.Pointer {
		t = t.Elem()
	}
	if t == nil || t.Kind() != reflect.Struct {
		return nil
	}
	if v, ok := fieldCache.Load(t); ok {
		return v.(map[string]reflect.Type)
	}
	m := map[string]reflect.Type{}
	for i := 0; i < t.NumField(); i++ {
		f := t.Field(i)
		if !f.IsExported() {
			continue
		}
		name := f.Name
		if tag, ok := f.Tag.Lookup("json"); ok {
			n, _, _ := strings.Cut(tag, ",")
			if n == "-" {
				continue
			}
			if n != "" {
				name = n
			}
		}
		m[name] = f.Type
	}
	fieldCache.Store(t, m)
	return m
}
