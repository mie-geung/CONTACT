// contact-server 는 CONTACT 앱의 우체통 서버다.
// 실제 일은 run 에 있고(테스트할 수 있게), main 은 run 을 부르고 끝난 결과로 종료 코드만 정한다.
package main

import (
	"context"
	"os"
)

func main() {
	err := run(context.Background(), os.Args[1:], os.Stdout, os.Stderr)
	os.Exit(report(err, os.Stderr))
}
