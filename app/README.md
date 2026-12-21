# CONTACT 앱 (Flutter)

정한 시간이 지나면 흔적이 남지 않는 메시지 앱. Android·iOS만 지원한다.

- 실행: `flutter run`
- 검사: `dart format --set-exit-if-changed lib test integration_test && flutter analyze && flutter test`
- 화면 글자: `lib/src/l10n/app_en.arb`(기본)·`app_ko.arb`. 고친 뒤 `flutter gen-l10n` 으로 생성 파일을 다시 만들어 함께 커밋한다.
- 디자인 값: `lib/src/ui/tokens.dart`. 계획·명세는 저장소 루트 `docs/`.
