// 앱의 뼈대: 테마, 언어, 첫 화면.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/clock.dart';
import 'features/onboarding/splash_screen.dart';
import 'l10n/app_localizations.dart';
import 'ui/theme.dart';

class ContactApp extends StatelessWidget {
  const ContactApp({super.key, this.clock = const SystemClock(), this.locale});

  /// 앱 전체가 쓰는 시계. 테스트는 FakeClock 을 넣는다.
  final Clock clock;

  /// 언어를 강제로 정할 때만 쓴다(테스트). null 이면 기기 언어를 따른다.
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    return Provider<Clock>.value(
      value: clock,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        theme: buildAppTheme(),
        // 다크 모드 없음: 기기가 어두운 모드여도 밝은 테마를 쓴다.
        themeMode: ThemeMode.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SplashScreen(),
      ),
    );
  }
}
