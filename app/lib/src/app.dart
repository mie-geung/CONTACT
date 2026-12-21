// 앱의 뼈대: 테마, 언어, 그리고 시작 상태([AppController])에 따라 고르는 첫 화면.
//
// 화면은 길(route)을 쌓지 않고 상태에 따라 바꿔 끼운다. 그래서 등록이 끝나 대화 목록이 되면
// 뒤로 가기로 이름 화면에 돌아갈 수 없다(스택 교체와 같음).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'core/clock.dart';
import 'features/chats/chats_screen.dart';
import 'features/onboarding/boot_failure_screen.dart';
import 'features/onboarding/name_screen.dart';
import 'features/onboarding/splash_screen.dart';
import 'l10n/app_localizations.dart';
import 'platform/screen_guard.dart';
import 'ui/theme.dart';
import 'ui/widgets/capture_cover.dart';

class ContactApp extends StatefulWidget {
  const ContactApp({
    super.key,
    required this.controller,
    this.clock = const SystemClock(),
    this.locale,
    this.screenGuard,
  });

  /// 시작 상태 기계. 이 위젯이 시작하고, 사라질 때 닫는다.
  final AppController controller;

  /// 기기 시계(테스트는 FakeClock). 부팅 뒤에는 앱 시계(되감기 막기)를 따로 쓴다.
  final Clock clock;

  /// 언어를 강제로 정할 때만 쓴다(테스트). null 이면 기기 언어를 따른다.
  final Locale? locale;

  /// 캡처·녹화 감시(S9a). null 이면 실제 채널 구현(iOS 에서만 채널을 씀, 그 밖은 아무것도 안 함).
  /// 테스트는 FakeScreenGuard 를 넣는다.
  final ScreenGuard? screenGuard;

  @override
  State<ContactApp> createState() => _ContactAppState();
}

class _ContactAppState extends State<ContactApp> {
  late final ScreenGuard _defaultGuard = MethodChannelScreenGuard();

  ScreenGuard get _guard => widget.screenGuard ?? _defaultGuard;

  @override
  void initState() {
    super.initState();
    widget.controller.start();
  }

  @override
  void dispose() {
    // 최고 시각 저장 멈춤·관찰 해제·만료 엔진 끄기·DB 닫기.
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Provider<Clock>.value(
      value: widget.clock,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        theme: buildAppTheme(),
        // 다크 모드 없음: 기기가 어두운 모드여도 밝은 테마를 쓴다.
        themeMode: ThemeMode.light,
        locale: widget.locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // 녹화·미러링 중에는 어느 화면이든 앱 전체를 가린다(S9a).
        builder: (context, child) => CaptureCover(
          guard: _guard,
          child: child ?? const SizedBox.shrink(),
        ),
        home: AppRoot(controller: widget.controller),
      ),
    );
  }
}

/// 상태에 맞는 화면을 고른다.
class AppRoot extends StatelessWidget {
  const AppRoot({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return switch (controller.phase) {
          Booting() => const SplashScreen(),
          BootFailed(:final kind) => BootFailureScreen(
            kind: kind,
            busy: controller.wiping,
            wipeFailed: controller.wipeFailed,
            onRetry: controller.retryBoot,
            onStartOver: controller.startOver,
          ),
          NeedsName(:final prefill) => NameScreen(
            prefill: prefill,
            busy: controller.registering || controller.registerWaiting,
            error: controller.registerError,
            onSubmit: controller.register,
          ),
          Ready() => const ChatsScreen(),
        };
      },
    );
  }
}
