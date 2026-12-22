# S13 최종 검정 (PR #21, 브랜치 `envelope-padding`)

판정: **통과** — 머지한다.

확인한 커밋: 2a325f9 (main 258922e 를 합친 뒤 + 넓은 검정 고침 + 보고서). 이 판정 보고서 커밋의 CI 도 초록을 확인한 뒤 머지한다.

## (a) S13.md 완료 기준
- 명세의 시험이 모두 있다: `all_envelope_kinds_same_min_size`·`pairing_indistinguishable_by_size`·`inner_length_multiple_of_256_end_to_end`(`session_test.dart`), `padding_min_inner_512`·`padding_over_limit_rejected`·`inner_below_512_rejected`·`seal_old_329_body_rejected`(`seal_envelope_test.dart`), e2e `pairing_envelope_same_size_as_text`(`chat_e2e_test.dart`). 넓은 검정에서 `hello_size_buckets_by_name_bytes` 를 더했다.
- 최솟값이 코드·문서·시험에서 같다: `padding.dart` `minInnerLength = 512`·`maxPaddingZeros = 511`, `seal.dart` `minSealedLength` = 73 + 512 = 585(시험이 585 를 직접 확인), `envelope.dart` 만들 때·풀 때 512 미만 거부, PROTOCOL 6.4·7·14장.
- 서버 코드 변경 없음(`git diff origin/main...HEAD -- server` 비어 있음). 서버에 모양 검사를 넣지 않는 결정은 넓은 검정의 이유(새로 아는 것 없음·남용 방어 아님·형식 묶임)에 동의.

## (b) 넓은 검정 문제가 실제로 고쳐졌는지
높음·중간 없음. 낮음 3개 모두 코드·문서로 확인:
1. 분포 차이 — PROTOCOL 7장 "크기 분포까지 같지는 않다" 문단, THREAT_MODEL 3절 한 문장, 시험 `hello_size_buckets_by_name_bytes`(이름 1~120바이트, ttl 1시간·7일, 7일이면 110바이트부터 841) 있음·통과.
2. PROTOCOL 14장 표에 "앱이 만드는·받는 봉투 body 585~65,353" 줄 있음.
3. `docs/USER_TODO.md` 맨 위 "남은 결정"과 `docs/release.md` 0절에서 봉투 크기가 정해진 것으로 옮겨짐. 1.1절 4번 "정함 — 막기(같은 크기로 채우기), 2026-12-22 사용자가 맡긴 결정".

## (c) 로컬 검사 (직접 다시 돌림, 2a325f9)
- app: `flutter gen-l10n` 변경 없음, `dart format --set-exit-if-changed lib test integration_test` 0 변경, `flutter analyze` 문제 없음, `flutter test` **784 통과**·28 건너뜀(e2e).
- e2e: 실제 Go 서버(`-config app/test/e2e/server-config.json -web-dir web`)로 `flutter test test/e2e` **28 통과**.
- server: `gofmt -l` 없음, `go vet ./...`·`go test -race ./...` 통과. web: `node --test web/test/*.test.mjs` 통과.

## (d) CI (2a325f9)
`changes`·`app`·`e2e`·`android-build`·`ci-ok` success. `server`·`web`·`ios-build` 는 경로 거르개로 건너뜀(바뀐 파일 없음 — 정상).

## (e) 비밀·개인정보·디버그 코드
차이에 메일 주소·도메인·Team ID·열쇠 없음, `print`·`debugPrint` 없음. 시험용 임시 파일은 지웠다.

## (f) 사용자 확정 사항
바꾼 확정 사항 없음. 이번 결정은 USER_TODO 1.1절 4번(사용자가 맡긴 결정)에 따른 것이고, 서버 무변경은 (제안)으로 적혀 있다. 출시 전 변경이라 옛 329바이트 봉투와 호환을 두지 않는 것도 명세대로.

## 남는 것 (받아들임)
- 서버는 256바이트 단위 크기 칸을 안다. 841 칸 봉투는 조금 더 자주 연결 시작일 수 있다(확률만, PROTOCOL 7장). 새 연결은 크기보다 시각·받는 기기 패턴으로 더 잘 짐작된다(THREAT_MODEL 3절).
