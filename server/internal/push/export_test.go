package push

import "crypto/x509"

// NewWithAPNsForTest 는 바깥 시험 패키지(push_test)가 가짜 APNs 주소로 서비스를 만들게 한다.
// _test.go 파일이라 시험할 때만 있다(운영 빌드에는 없음).
func NewWithAPNsForTest(o Options, apnsURL string, roots *x509.CertPool) (*Service, error) {
	ep := defaultEndpoints
	ep.apnsProd, ep.apnsSandbox, ep.rootCAs = apnsURL, apnsURL, roots
	return newService(o, ep)
}
