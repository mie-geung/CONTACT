// 앱이 뜨고 시작 화면이 보이는지(영어·한국어 각각).
import 'dart:async';

import 'package:contact/src/app.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/features/onboarding/splash_screen.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'onboarding/fakes.dart';

void main() {
  for (final locale in const [Locale('en'), Locale('ko')]) {
    testWidgets('시작 화면: CONNECT 와 Make talk easy (${locale.languageCode})', (
      tester,
    ) async {
      final clock = FakeClock(DateTime.utc(2026, 1, 1));
      // 부팅을 붙잡아 두어 시작 화면(부팅 중에만 보임)을 본다.
      final h = Harness();
      final gate = h.bootGate = Completer<void>();
      await tester.pumpWidget(
        ContactApp(controller: h.controller, clock: clock, locale: locale),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.text('CONNECT'), findsOneWidget);
      expect(find.text('Make talk easy'), findsOneWidget);
      // 로고 밑줄은 로고 글자 바로 아래에 있다.
      final logo = tester.getRect(find.byKey(const Key('splash.logo')));
      final line = tester.getRect(find.byKey(const Key('splash.underline')));
      expect(line.top, greaterThanOrEqualTo(logo.bottom));
      expect(line.height, SplashScreen.underlineThickness);
      // 안내 한 줄은 로고보다 아래(화면 아래쪽).
      final tag = tester.getRect(find.byKey(const Key('splash.tagline')));
      expect(tag.top, greaterThan(line.bottom));

      // 앱 어디서든 같은 시계를 꺼내 쓸 수 있다.
      final ctx = tester.element(find.byType(SplashScreen));
      expect(Provider.of<Clock>(ctx, listen: false), same(clock));
      expect(Localizations.localeOf(ctx).languageCode, locale.languageCode);
      // 시작 화면 글자는 두 언어가 같으므로, 실제로 그 언어의 번역이 실렸는지
      // 두 언어에서 다른 글자로 확인한다(번역 연결이 깨지면 여기서 잡힌다).
      expect(
        AppLocalizations.of(ctx).getStarted,
        locale.languageCode == 'ko' ? '시작하기' : 'Get started',
      );
      gate.complete();
      await Harness.settle(tester);
    });
  }

  test('FakeClock: 앞으로만 보낼 수 있고 UTC 로 돌려준다', () {
    final clock = FakeClock(DateTime.utc(2026, 1, 1));
    clock.advance(const Duration(hours: 24));
    expect(clock.now(), DateTime.utc(2026, 1, 2));
    expect(clock.now().isUtc, isTrue);
    expect(
      () => clock.advance(const Duration(seconds: -1)),
      throwsArgumentError,
    );
    clock.set(DateTime.utc(2025, 12, 31));
    expect(clock.now(), DateTime.utc(2025, 12, 31));
  });

  test('SystemClock 은 UTC 로 돌려준다', () {
    expect(const SystemClock().now().isUtc, isTrue);
  });
}
