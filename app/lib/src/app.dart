// 앱의 뼈대: 테마, 언어, 그리고 시작 상태([AppController])에 따라 고르는 첫 화면.
//
// 화면은 길(route)을 쌓지 않고 상태에 따라 바꿔 끼운다. 그래서 등록이 끝나 대화 목록이 되면
// 뒤로 가기로 이름 화면에 돌아갈 수 없다(스택 교체와 같음). 대화 목록 위의 화면(친구 연결·방)만 쌓는다.
//
// 앱 링크(S5): [LinkRouter] 가 들어온 링크를 메모리에 하나 들고 있다. 이름 화면이면 I2(초대 칩이 붙은 이름
// 화면), 준비가 끝나면 대화 목록 위에 I3 을 연다. 시작 실패면 버린다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'core/clock.dart';
import 'features/chats/chats_screen.dart';
import 'features/onboarding/boot_failure_screen.dart';
import 'features/onboarding/name_screen.dart';
import 'features/onboarding/splash_screen.dart';
import 'features/pairing/invite_intro_screen.dart';
import 'features/pairing/link_router.dart';
import 'features/pairing/pairing_scope.dart';
import 'features/pairing/pairing_service.dart';
import 'features/pairing/plugins.dart';
import 'features/room/screenshot_reporter.dart';
import 'features/room/visible_room.dart';
import 'features/safety/app_lock.dart';
import 'features/settings/settings_scope.dart';
import 'l10n/app_localizations.dart';
import 'platform/app_lock_auth.dart';
import 'platform/screen_guard.dart';
import 'ui/theme.dart';
import 'ui/widgets/capture_cover.dart';

class ContactApp extends StatefulWidget {
  const ContactApp({
    super.key,
    required this.controller,
    this.clock = const SystemClock(),
    this.locale,
    this.plugins,
    this.screenGuard,
    this.links,
    this.appVersion,
    this.appLockAuth,
  });

  /// 시작 상태 기계. 이 위젯이 시작하고, 사라질 때 닫는다.
  final AppController controller;

  /// 기기 시계(테스트는 FakeClock). 부팅 뒤에는 앱 시계(되감기 막기)를 따로 쓴다.
  final Clock clock;

  /// 언어를 강제로 정할 때만 쓴다(테스트). null 이면 기기 언어를 따른다.
  final Locale? locale;

  /// 카메라·앱 링크·공유 창(S5). null 이면 링크 받기 없음·친구 연결 화면 없음(S4 시험).
  final PairingPlugins? plugins;

  /// 캡처·녹화 감시(S9a). null 이면 실제 채널 구현(iOS 에서만 채널을 씀, 그 밖은 아무것도 안 함).
  /// 테스트는 FakeScreenGuard 를 넣는다.
  final ScreenGuard? screenGuard;

  /// 바깥 앱으로 링크 열기(S11a, 처리방침). null 이면 url_launcher. 시험은 가짜.
  final LinkOpener? links;

  /// 앱 판 읽기(S11a, 설정 맨 아래). null 이면 package_info_plus. 시험은 가짜.
  final AppVersion? appVersion;

  /// 앱 잠금 인증(S11b). null 이면 local_auth. 시험은 가짜.
  final AppLockAuth? appLockAuth;

  @override
  State<ContactApp> createState() => _ContactAppState();
}

class _ContactAppState extends State<ContactApp> {
  late final ScreenGuard _defaultGuard = MethodChannelScreenGuard();

  ScreenGuard get _guard => widget.screenGuard ?? _defaultGuard;

  LinkRouter? _router;

  // 캡처 알림(S9b): 맨 위 화면이 어느 방인지 따라가고, 캡처되면 그 방 상대에게 알린다.
  // 앱 잠금 덮개(S11b)는 Navigator 길이 아니므로, 덮개가 가리는 동안은 보내지 않는다(아래 방이 보이지 않으므로).
  final VisibleRoom _visible = VisibleRoom();
  late ScreenshotReporter _reporter = _newReporter();

  ScreenshotReporter _newReporter() => ScreenshotReporter(
    guard: _guard,
    visible: _visible,
    chat: () => _scope?.chat,
    covered: () => _lock.covering,
  );

  // 앱 잠금(S11b). 준비가 끝나 안전 기능이 생기면 그 저장소를 붙이고, 사라지면(모두 지우기 등) 뗀다.
  late final AppLockController _lock = AppLockController(
    auth: widget.appLockAuth ?? LocalAuthAppLock(),
  );

  // 앱 잠금은 준비(Ready)된 동안만 붙인다. 시작 화면·이름 정하기·모두 지우기 중(시작 화면)에는 덮개도 인증도
  // 없다(S11b 넓은 검정 8번 — 지우는 동안 백엔드가 남아 있어도 붙이지 않음).
  void _syncLock() => _lock.attach(
    widget.controller.phase is Ready
        ? widget.controller.backend?.safety?.appLock
        : null,
  );

  @override
  void initState() {
    super.initState();
    _reporter.start();
    widget.controller.addListener(_syncLock);
    _syncLock();
    final plugins = widget.plugins;
    if (plugins != null) {
      final r = _router = LinkRouter(
        source: plugins.links,
        webBase: widget.controller.config.config?.webBase,
      );
      r.start();
    }
    widget.controller.start();
  }

  @override
  void didUpdateWidget(ContactApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 감시가 바뀌면 캡처 알림도 새 감시를 듣는다(가림 [CaptureCover] 처럼 — S9b 넓은 검정 5번).
    if (!identical(oldWidget.screenGuard, widget.screenGuard)) {
      unawaited(_reporter.dispose());
      _reporter = _newReporter()..start();
    }
  }

  PairingScope? _scope;

  /// 준비가 끝나 백엔드가 생기면 그때 한 번 만든다(같은 백엔드면 같은 것).
  PairingScope? _scopeOf(PairingBackend? backend) {
    final p = widget.plugins;
    if (backend == null || p == null) return _scope = null;
    final s = _scope;
    if (s != null && identical(s.backend, backend)) return s;
    return _scope = PairingScope(backend: backend, plugins: p);
  }

  SettingsScope? _settings;

  /// 설정 화면들이 쓰는 것(S11a). 백엔드에 안전·설정 기능이 있을 때만, 같은 백엔드면 같은 것.
  SettingsScope? _settingsOf(PairingBackend? backend) {
    final safety = backend?.safety;
    final cfg = widget.controller.config.config;
    if (safety == null || cfg == null) return _settings = null;
    final s = _settings;
    if (s != null && identical(s.safety, safety)) return s;
    return _settings = SettingsScope(
      safety: safety,
      webBase: cfg.webBase,
      deleteEverything: widget.controller.deleteEverything,
      links: widget.links ?? const UrlLauncherLinks(),
      version: widget.appVersion ?? const PackageInfoVersion(),
      appLock: _lock,
      supportEmail: cfg.supportEmail,
      openNotificationSettings: widget.controller.push?.openSettings,
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncLock);
    _lock.dispose();
    _router?.dispose();
    unawaited(_reporter.dispose());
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
        // 녹화·미러링 중에는 어느 화면이든 앱 전체를 가린다(S9a). 가림은 맨 바깥에 둔다.
        // 친구 연결 기능은 Navigator 바깥(builder)에 둔다. 그래야 대화 목록 위에 쌓는 화면(친구 연결·방)도 찾는다(S5).
        navigatorObservers: [_visible],
        // 앱 잠금 덮개(S11b)도 Navigator 바깥이다(대화 상자·시트까지 함께 가림). 녹화 가림 안쪽.
        builder: (context, child) => CaptureCover(
          guard: _guard,
          child: AppLockCover(
            controller: _lock,
            child: VisibleRoomScope(
              visible: _visible,
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => Provider<PairingScope?>.value(
                  value: _scopeOf(widget.controller.backend),
                  child: Provider<SettingsScope?>.value(
                    value: _settingsOf(widget.controller.backend),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
        home: AppRoot(
          controller: widget.controller,
          router: _router,
          plugins: widget.plugins,
        ),
      ),
    );
  }
}

/// 상태에 맞는 화면을 고른다.
class AppRoot extends StatelessWidget {
  const AppRoot({
    super.key,
    required this.controller,
    this.router,
    this.plugins,
  });

  final AppController controller;
  final LinkRouter? router;
  final PairingPlugins? plugins;

  @override
  Widget build(BuildContext context) {
    final r = router;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, ?r]),
      builder: (context, _) {
        final pending = r?.pending;
        return switch (controller.phase) {
          Booting() => const SplashScreen(),
          BootFailed(:final kind) => _discardThen(
            r,
            BootFailureScreen(
              kind: kind,
              busy: controller.wiping,
              wipeFailed: controller.wipeFailed,
              onRetry: controller.retryBoot,
              onStartOver: controller.startOver,
            ),
          ),
          NeedsName(:final prefill) when pending?.card != null =>
            InviteIntroScreen(
              inviterName: pending!.card!.name,
              prefill: prefill,
              busy: controller.registering || controller.registerWaiting,
              error: controller.registerError,
              onSubmit: controller.register,
            ),
          NeedsName(:final prefill) => NameScreen(
            prefill: prefill,
            busy: controller.registering || controller.registerWaiting,
            error: controller.registerError,
            onSubmit: controller.register,
          ),
          Ready() => _ready(),
        };
      },
    );
  }

  static Widget _discardThen(LinkRouter? r, Widget w) {
    r?.discard();
    return w;
  }

  Widget _ready() {
    final backend = controller.backend;
    final p = plugins;
    if (backend == null || p == null) return const ChatsScreen();
    // PairingScope 는 ContactApp 의 builder 가 Navigator 바깥에 넣어 둔다.
    return _LinkOpener(router: router, child: const ChatsScreen());
  }
}

/// 준비가 끝난 뒤 들고 있는 링크가 있으면 대화 목록 위에 연다(한 번에 하나).
class _LinkOpener extends StatefulWidget {
  const _LinkOpener({required this.router, required this.child});

  final LinkRouter? router;
  final Widget child;

  @override
  State<_LinkOpener> createState() => _LinkOpenerState();
}

class _LinkOpenerState extends State<_LinkOpener> {
  @override
  void initState() {
    super.initState();
    widget.router?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.router?.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted) return;
    final link = widget.router?.take();
    if (link == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openPendingLink(context, link);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
