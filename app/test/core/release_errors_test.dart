// 릴리스 오류 처리(S12 넓은 검정 13번): 릴리스에서는 잡히지 않은 오류를 아무 데도 찍지 않고,
// 디버그·시험에서는 원래 처리기를 그대로 둔다.
import 'dart:async';
import 'dart:io';

import 'package:contact/src/core/release_errors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('debug_keeps_original_handlers', () {
    final flutterBefore = FlutterError.onError;
    final asyncBefore = PlatformDispatcher.instance.onError;
    installReleaseErrorGuard(release: false);
    expect(FlutterError.onError, same(flutterBefore));
    expect(PlatformDispatcher.instance.onError, same(asyncBefore));
  });

  test('release_prints_nothing_for_uncaught_errors', () {
    final flutterBefore = FlutterError.onError;
    final asyncBefore = PlatformDispatcher.instance.onError;
    final debugPrintBefore = debugPrint;
    final printed = <String>[];
    debugPrint = (String? m, {int? wrapWidth}) => printed.add('$m');
    try {
      runZoned(
        () {
          installReleaseErrorGuard(release: true);
          expect(FlutterError.onError, isNot(same(flutterBefore)));
          // 원문 조각을 담은 오류도 찍히지 않는다.
          FlutterError.onError!(
            FlutterErrorDetails(
              exception: const FormatException('비밀 내용 조각'),
              stack: StackTrace.current,
            ),
          );
          final handled = PlatformDispatcher.instance.onError!(
            const FormatException('비밀 내용 조각'),
            StackTrace.current,
          );
          expect(handled, isTrue, reason: '처리했다고 알려야 엔진이 찍지 않는다');
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => printed.add(line),
        ),
      );
      expect(printed, isEmpty);
    } finally {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = asyncBefore;
      debugPrint = debugPrintBefore;
    }
  });

  test('main_installs_guard_with_release_mode', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('installReleaseErrorGuard(release: kReleaseMode);'));
  });
}
