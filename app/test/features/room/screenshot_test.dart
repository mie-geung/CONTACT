// 캡처 알림(S9b) 위젯 시험: 가짜 ScreenGuard·가짜 대화 엔진·가짜 시계.
// 보내는 쪽 — 방·사진 보기·시간 시트에서 찍으면 그 방에 보내고, 대화 목록·뒤에 있을 때는 보내지 않으며,
// 같은 방 10초 안에는 한 번만. 받는 쪽 — 방에 작은 한 줄(en/ko), 만료되면 사라짐, 대화 목록 미리보기.

import 'dart:async';
import 'dart:typed_data';

import 'package:contact/src/app.dart';
import 'package:contact/src/app_state.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/pairing/pairing_scope.dart';
import 'package:contact/src/features/photo/photo_picker.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:contact/src/features/photo/photo_service.dart';
import 'package:contact/src/features/photo/photo_view_screen.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/room/photo_bubble.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:contact/src/features/room/screenshot_line.dart';
import 'package:contact/src/features/room/screenshot_reporter.dart';
import 'package:contact/src/features/room/visible_room.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/platform/app_lock_auth.dart';
import 'package:contact/src/platform/screen_guard.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../onboarding/fakes.dart';
import '../../photo/photo_test_helpers.dart';
import '../../safety/safety_fakes.dart';
import '../chat_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

class _FakePhotos implements PhotoService {
  @override
  Future<SendResult> sendPhoto(String roomId, PreparedPhoto photo) async =>
      SendResult.queued;

  @override
  Future<Uint8List?> open(String messageId) async => testJpeg(30, 40);
}

/// 사진 고르기 창을 띄운 채 붙잡아 두는 가짜(시스템 창이 떠 있는 동안).
class _HeldPicker implements PhotoPicker {
  Completer<Uint8List?>? open;

  @override
  Future<Uint8List?> pick() => (open = Completer<Uint8List?>()).future;

  @override
  Future<void> cleanTemp() async {}
}

/// 앱 시계만 들고 캡처 알림 보낸 방을 적는 아주 작은 대화 엔진.
class _ClockChat implements ChatService {
  _ClockChat(this.clock);

  @override
  final Clock clock;
  final List<String> shots = [];

  @override
  Future<SendResult> sendScreenshot(String roomId) async {
    shots.add(roomId);
    return SendResult.queued;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late ChatHarness h;
  late FakeScreenGuard guard;
  late VisibleRoom visible;
  late ScreenshotReporter reporter;
  late AppLifecycleState life;
  late FakeElapsed ticks;

  setUp(() {
    h = ChatHarness();
    guard = FakeScreenGuard();
    visible = VisibleRoom();
    life = AppLifecycleState.resumed;
    ticks = FakeElapsed();
    h.chat.addRoom(summary('r', 'Mia'), [h.chat.msg('m1', body: 'hello')]);
    h.chat.addRoom(summary('r2', 'Leo'), [h.chat.msg('m2', body: 'yo')]);
  });

  tearDown(() async {
    await guard.close();
  });

  // 앱과 같은 모양: Navigator 관찰자 + VisibleRoomScope + PairingScope. 첫 화면은 "대화 목록" 자리.
  Future<void> show(WidgetTester tester) async {
    // 시험 영역(가짜 시간) 안에서 만들어야 이벤트 처리가 pump 와 함께 돈다.
    reporter = ScreenshotReporter(
      guard: guard,
      visible: visible,
      chat: () => h.chat,
      lifecycle: () => life,
      elapsed: ticks,
    )..start();
    addTearDown(reporter.dispose);
    await tester.pumpWidget(
      Provider<Clock>.value(
        value: h.clock,
        child: MaterialApp(
          theme: buildAppTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [visible],
          builder: (context, child) => VisibleRoomScope(
            visible: visible,
            child: Provider<PairingScope?>.value(
              value: PairingScope(
                backend: h.backend,
                plugins: h.plugins.plugins,
              ),
              child: child,
            ),
          ),
          home: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  key: const Key('open.r'),
                  onPressed: () => openRoom(context, 'r'),
                  child: const Text('r'),
                ),
                TextButton(
                  key: const Key('open.r2'),
                  onPressed: () => openRoom(context, 'r2'),
                  child: const Text('r2'),
                ),
                // 찍기·확인 화면 자리: 여기서 방으로 갈 때는 자기를 방으로 바꾼다(openRoom replace).
                TextButton(
                  key: const Key('open.scan'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (c) => Scaffold(
                        body: TextButton(
                          key: const Key('scan.toRoom'),
                          onPressed: () => openRoom(c, 'r', replace: true),
                          child: const Text('scan'),
                        ),
                      ),
                    ),
                  ),
                  child: const Text('scan'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> shoot(WidgetTester tester) async {
    guard.emit(const ScreenshotTaken());
    await tester.pump();
    await reporter.idle();
    await tester.pump();
  }

  Future<void> enter(WidgetTester tester, String room) async {
    await tester.tap(_k('open.$room'));
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
  }

  Future<void> back(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
  }

  group('보내기', () {
    testWidgets('screen_guard_fake_screenshot_sends_message_in_room', (
      tester,
    ) async {
      await show(tester);
      await enter(tester, 'r');
      expect(visible.current, 'r');
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
      // 보낸 쪽 방에는 줄이 생기지 않는다.
      expect(find.byType(ScreenshotLine), findsNothing);
    });

    testWidgets('screenshot_sent_from_photo_viewer', (tester) async {
      h.backend.photos = _FakePhotos();
      h.chat.roomMessages['r']!.add(
        h.chat.msg(
          'p1',
          kind: 'photo',
          body: '',
          photo: const ChatPhoto(width: 30, height: 40, ready: true),
        ),
      );
      await show(tester);
      await enter(tester, 'r');
      await tester.tap(find.byType(PhotoBubble));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(PhotoViewScreen), findsOneWidget);
      expect(visible.current, 'r');
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
    });

    testWidgets('screenshot_sent_with_timer_sheet_open', (tester) async {
      await show(tester);
      await enter(tester, 'r');
      await tester.tap(_k('room.ring'));
      await tester.pumpAndSettle();
      expect(_k('timer.send'), findsOneWidget);
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
    });

    testWidgets('screenshot_not_sent_from_chat_list', (tester) async {
      await show(tester);
      await shoot(tester);
      expect(h.chat.screenshots, isEmpty);
      // 방에 들어갔다 나온 뒤에도 목록에서는 보내지 않는다.
      await enter(tester, 'r');
      await back(tester);
      expect(visible.current, isNull);
      await shoot(tester);
      expect(h.chat.screenshots, isEmpty);
    });

    testWidgets('screenshot_not_sent_when_background', (tester) async {
      await show(tester);
      await enter(tester, 'r');
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
      ]) {
        life = s;
        await shoot(tester);
      }
      expect(h.chat.screenshots, isEmpty);
      life = AppLifecycleState.resumed;
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
    });

    testWidgets('screenshot_throttle_10s', (tester) async {
      await show(tester);
      await enter(tester, 'r');
      await shoot(tester);
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
      ticks.advance(const Duration(milliseconds: 9999));
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
      ticks.advance(const Duration(milliseconds: 1));
      await shoot(tester);
      expect(h.chat.screenshots, ['r', 'r']);
      // 다른 방은 따로 센다.
      await back(tester);
      await enter(tester, 'r2');
      await shoot(tester);
      expect(h.chat.screenshots, ['r', 'r', 'r2']);
      await shoot(tester);
      expect(h.chat.screenshots, ['r', 'r', 'r2']);
    });

    testWidgets('보내기 실패·예외가 나도 다음 캡처를 막지 않음', (tester) async {
      h.chat.screenshotResult = SendResult.recipientGone;
      await show(tester);
      await enter(tester, 'r');
      await shoot(tester);
      ticks.advance(screenshotThrottle);
      await shoot(tester);
      expect(h.chat.screenshots, ['r', 'r']);
    });

    // S9b 넓은 검정 2번: 기기 시계를 앞으로 옮겼다 되돌려도 알림을 막을 수 없다(앱 시계는 그때 멈춤).
    testWidgets('screenshot_throttle_ignores_device_clock_changes', (
      tester,
    ) async {
      final device = FakeClock(DateTime.utc(2026, 12, 22, 9));
      final chat = _ClockChat(MonotonicClock(device));
      final rep = ScreenshotReporter(
        guard: guard,
        visible: visible,
        chat: () => chat,
        lifecycle: () => AppLifecycleState.resumed,
        elapsed: ticks,
      )..start();
      addTearDown(rep.dispose);
      final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      visible.didPush(route, null);
      visible.register(route, 'r');
      Future<void> snap() async {
        guard.emit(const ScreenshotTaken());
        await tester.pump();
        await rep.idle();
      }

      // 시계를 하루 앞으로 → 캡처(감) → 시계를 바로잡음 → 11초 뒤 캡처도 감.
      device.set(DateTime.utc(2026, 12, 23, 9));
      await snap();
      expect(chat.shots, ['r']);
      device.set(DateTime.utc(2026, 12, 22, 9, 0, 5));
      ticks.advance(const Duration(seconds: 11));
      await snap();
      expect(chat.shots, ['r', 'r']);
      // 거꾸로 시계를 앞으로 옮겨도 10초 묶기를 건너뛰지 못한다.
      device.set(DateTime.utc(2027, 1, 22, 9));
      ticks.advance(const Duration(seconds: 1));
      await snap();
      expect(chat.shots, ['r', 'r']);
    });

    // S9b 넓은 검정 3번: 시스템 사진 고르기 창이 떠 있는 동안(맨 위 길은 그대로 방) 찍은 것은 알리지 않는다.
    testWidgets('screenshot_not_sent_while_photo_picker_open', (tester) async {
      final picker = _HeldPicker();
      h.plugins.photos = picker;
      h.backend.photos = _FakePhotos();
      await show(tester);
      await enter(tester, 'r');
      await tester.tap(_k('room.photo'));
      await tester.pump();
      expect(picker.open, isNotNull);
      expect(visible.current, isNull);
      await shoot(tester);
      expect(h.chat.screenshots, isEmpty);
      // 고르기를 취소하면 다시 방.
      picker.open!.complete(null);
      await tester.pumpAndSettle();
      expect(visible.current, 'r');
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
    });

    testWidgets('screenshot_picker_error_restores_visible_room', (
      tester,
    ) async {
      final picker = _HeldPicker();
      h.plugins.photos = picker;
      h.backend.photos = _FakePhotos();
      await show(tester);
      await enter(tester, 'r');
      await tester.tap(_k('room.photo'));
      await tester.pump();
      picker.open!.completeError(StateError('denied'));
      await tester.pumpAndSettle();
      expect(visible.current, 'r');
    });
  });

  // S9b 넓은 검정 4번: 길 바꾸기(pushReplacement·removeRoute·pushAndRemoveUntil)·첫 길.
  group('보이는 방 길', () {
    testWidgets('visible_room_after_push_replacement', (tester) async {
      await show(tester);
      await tester.tap(_k('open.scan'));
      await tester.pumpAndSettle();
      expect(visible.current, isNull);
      await tester.tap(_k('scan.toRoom'));
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(visible.current, 'r');
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
      await back(tester);
      expect(visible.current, isNull, reason: '목록으로 돌아오면 없음');
    });

    testWidgets('visible_room_remove_route_and_push_and_remove_until', (
      tester,
    ) async {
      await show(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      final room = MaterialPageRoute<void>(
        builder: (_) => const RoomScreen(roomId: 'r'),
      );
      nav.push(room);
      await tester.pumpAndSettle();
      expect(visible.current, 'r');
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('settings')));
      await tester.pumpAndSettle();
      expect(visible.current, isNull);
      nav.removeRoute(room);
      await tester.pumpAndSettle();
      expect(visible.current, isNull);
      nav.pop();
      await tester.pumpAndSettle();
      expect(visible.current, isNull);
      nav.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const RoomScreen(roomId: 'r')),
        (_) => false,
      );
      await tester.pumpAndSettle();
      expect(visible.current, 'r');
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
    });

    testWidgets('visible_room_when_room_is_first_route', (tester) async {
      await tester.pumpWidget(
        Provider<Clock>.value(
          value: h.clock,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            navigatorObservers: [visible],
            builder: (context, child) => VisibleRoomScope(
              visible: visible,
              child: Provider<PairingScope?>.value(
                value: PairingScope(
                  backend: h.backend,
                  plugins: h.plugins.plugins,
                ),
                child: child,
              ),
            ),
            home: const RoomScreen(roomId: 'r'),
          ),
        ),
      );
      await tester.pump();
      expect(visible.current, 'r');
    });
  });

  // S9b 넓은 검정 4·5번: 실제 ContactApp 연결(관찰자·VisibleRoomScope·reporter 시작), 감시 바꾸기.
  group('ContactApp 연결', () {
    Future<Harness> appHarness(WidgetTester tester) async {
      final store = MemoryProfileStore();
      await tester.runAsync(() async {
        await store.saveKeys(await IdentityKeys.generate());
      });
      store.profile = MyProfile(
        name: 'Mina',
        deliveryToken: randomBytes(32),
        registered: true,
      );
      return Harness(
        session: FakeSession(profile: store),
        backend: h.backend,
        plugins: h.plugins.plugins,
      );
    }

    Widget app(Harness ah, FakeScreenGuard g) => ContactApp(
      controller: ah.controller,
      clock: ah.session.clock,
      locale: const Locale('en'),
      plugins: h.plugins.plugins,
      screenGuard: g,
    );

    testWidgets('contact_app_reports_only_in_room', (tester) async {
      final ah = await appHarness(tester);
      // 시험 바인딩의 생명주기는 null 로 시작한다 → 실제 iPhone 처럼 resumed 로 맞춘다(아니면 "안 보냄"이
      // 거짓으로 통과할 수 있음).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(app(ah, guard));
      await Harness.settle(tester);
      expect(find.byType(ChatsScreen), findsOneWidget);
      guard.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, isEmpty, reason: '목록에서는 보내지 않음');
      await tester.tap(find.text('Mia'));
      await Harness.settle(tester);
      expect(find.byType(RoomScreen), findsOneWidget);
      guard.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, ['r']);
    });

    // S11b: 앱 잠금 덮개는 Navigator 길이 아니라 그 아래 방이 "보이는 방"으로 남는다. 덮개가 가리는 동안은
    // 캡처 알림을 보내지 않고, 풀면 다시 보낸다.
    testWidgets('app_lock_cover_blocks_screenshot_notice', (tester) async {
      final ah = await appHarness(tester);
      final safety = FakeSafety();
      safety.appLock.on = true;
      h.backend.safety = safety;
      final auth = FakeAppLockAuth()..answers.addAll([true, false]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        ContactApp(
          controller: ah.controller,
          clock: ah.session.clock,
          locale: const Locale('en'),
          plugins: h.plugins.plugins,
          screenGuard: guard,
          appLockAuth: auth,
        ),
      );
      await Harness.settle(tester);
      expect(auth.calls, 1, reason: '켜져 있으면 처음에 한 번 인증');
      expect(find.byType(ChatsScreen), findsOneWidget);
      await tester.tap(find.text('Mia'));
      await Harness.settle(tester);
      expect(find.byType(RoomScreen), findsOneWidget);
      // 뒤로 갔다 돌아옴 → 인증 실패 → 방 위에 잠금 덮개.
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(st);
        await Harness.settle(tester);
      }
      expect(auth.calls, 2);
      expect(find.byKey(const Key('appLockCover')), findsOneWidget);
      guard.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, isEmpty, reason: '덮개가 가리는 동안은 보내지 않음');
      // 풀면 다시 보낸다.
      await tester.tap(find.byKey(const Key('appLockCover.unlock')));
      await Harness.settle(tester);
      expect(find.byKey(const Key('appLockCover')), findsNothing);
      guard.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, ['r']);
    });

    // S11b 넓은 검정 7번: 실제 앱에서 잠긴 동안 Android 뒤로 버튼이 덮개 아래 방을 닫지 않는다
    // (잠금 관찰자가 MaterialApp 보다 먼저 불림).
    testWidgets('app_lock_back_button_keeps_room', (tester) async {
      final ah = await appHarness(tester);
      final safety = FakeSafety();
      safety.appLock.on = true;
      h.backend.safety = safety;
      final auth = FakeAppLockAuth()..answers.addAll([true, false, true]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        ContactApp(
          controller: ah.controller,
          clock: ah.session.clock,
          locale: const Locale('en'),
          plugins: h.plugins.plugins,
          screenGuard: guard,
          appLockAuth: auth,
        ),
      );
      await Harness.settle(tester);
      await tester.tap(find.text('Mia'));
      await Harness.settle(tester);
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(st);
        await Harness.settle(tester);
      }
      expect(find.byKey(const Key('appLockCover')), findsOneWidget);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await Harness.settle(tester);
      await tester.tap(find.byKey(const Key('appLockCover.unlock')));
      await Harness.settle(tester);
      expect(find.byKey(const Key('appLockCover')), findsNothing);
      expect(find.byType(RoomScreen), findsOneWidget, reason: '보던 방이 그대로');
    });

    // S11b 넓은 검정 8번: 모두 지우기 중(시작 화면)에는 뒤로 갔다 와도 잠금 덮개·인증이 없다.
    testWidgets('app_lock_not_during_delete_everything', (tester) async {
      final ah = await appHarness(tester);
      final safety = FakeSafety();
      safety.appLock.on = true;
      h.backend.safety = safety;
      final auth = FakeAppLockAuth();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        ContactApp(
          controller: ah.controller,
          clock: ah.session.clock,
          locale: const Locale('en'),
          plugins: h.plugins.plugins,
          screenGuard: guard,
          appLockAuth: auth,
        ),
      );
      await Harness.settle(tester);
      expect(auth.calls, 1);
      expect(find.byType(ChatsScreen), findsOneWidget);
      // 지우기를 백엔드 닫기에서 붙잡는다(아직 백엔드가 남아 있는 순간).
      final gate = h.backend.closeGate = Completer<void>();
      unawaited(ah.controller.deleteEverything());
      await Harness.settle(tester);
      expect(ah.controller.phase, isA<Booting>());
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(st);
        await Harness.settle(tester);
        expect(find.byKey(const Key('appLockCover')), findsNothing);
      }
      expect(auth.calls, 1, reason: '시작 화면에서는 묻지 않음');
      gate.complete();
      await Harness.settle(tester);
    });

    testWidgets('contact_app_reporter_follows_new_guard', (tester) async {
      final ah = await appHarness(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(app(ah, guard));
      await Harness.settle(tester);
      await tester.tap(find.text('Mia'));
      await Harness.settle(tester);
      final g2 = FakeScreenGuard();
      addTearDown(g2.close);
      await tester.pumpWidget(app(ah, g2));
      await Harness.settle(tester);
      expect(find.byType(RoomScreen), findsOneWidget);
      guard.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, isEmpty, reason: '옛 감시는 듣지 않음');
      g2.emit(const ScreenshotTaken());
      await Harness.settle(tester);
      expect(h.chat.screenshots, ['r']);
    });
  });

  group('받은 줄', () {
    ChatMessage shot(String id, {int? expiresAt}) =>
        h.chat.msg(id, kind: 'screenshot', body: '', expiresAt: expiresAt);

    testWidgets('screenshot_line_texts_en_ko', (tester) async {
      h.chat.roomMessages['r']!.add(shot('s1'));
      await h.show(tester, const RoomScreen(roomId: 'r'));
      expect(find.text('Mia took a screenshot'), findsOneWidget);
      await h.show(
        tester,
        const RoomScreen(roomId: 'r'),
        locale: const Locale('ko'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mia님이 화면을 캡처했어요'), findsOneWidget);
    });

    testWidgets('screenshot_line_shown_in_room', (tester) async {
      h.chat.roomMessages['r']!.add(shot('s1'));
      await h.show(tester, const RoomScreen(roomId: 'r'));
      final line = _k('room.msg.s1');
      expect(line, findsOneWidget);
      expect(tester.widget(line), isA<ScreenshotLine>());
      expect(
        find.descendant(
          of: line,
          matching: find.byIcon(Icons.photo_camera_outlined),
        ),
        findsOneWidget,
      );
      // 말풍선이 아니다(빈 말풍선을 그리지 않음).
      expect(
        find.descendant(of: line, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      // 읽기 도구에는 글만 읽힌다.
      expect(find.bySemanticsLabel('Mia took a screenshot'), findsOneWidget);
    });

    testWidgets('screenshot_line_expires', (tester) async {
      final exp = h.chat.nowMs + 3600 * 1000;
      h.chat.roomMessages['r']!.add(shot('s1', expiresAt: exp));
      await h.show(tester, const RoomScreen(roomId: 'r'));
      expect(find.text('Mia took a screenshot'), findsOneWidget);
      await h.advance(tester, const Duration(minutes: 59));
      expect(find.text('Mia took a screenshot'), findsOneWidget);
      await h.advance(tester, const Duration(minutes: 1));
      expect(find.text('Mia took a screenshot'), findsNothing);
      expect(find.byType(ScreenshotLine), findsNothing);
    });

    // S9b 넓은 검정 1번: 받는 쪽 도배 막기 — 이어진 캡처 줄은 가장 최근 하나만(제안).
    testWidgets('screenshot_lines_in_a_row_collapse_to_one', (tester) async {
      final base = h.chat.nowMs;
      for (var i = 0; i < 200; i++) {
        h.chat.roomMessages['r']!.add(
          h.chat.msg(
            's$i',
            kind: 'screenshot',
            body: '',
            sortAt: base + i,
            expiresAt: base + 3600 * 1000 + i,
          ),
        );
      }
      await h.show(tester, const RoomScreen(roomId: 'r'));
      expect(find.byType(ScreenshotLine), findsOneWidget);
      expect(_k('room.msg.s199'), findsOneWidget);
    });

    testWidgets('screenshot_lines_split_by_message_stay_apart', (tester) async {
      final base = h.chat.nowMs;
      ChatMessage at(String id, int d, {String kind = 'screenshot'}) =>
          h.chat.msg(
            id,
            kind: kind,
            body: kind == 'text' ? 'after' : '',
            sortAt: base + d,
            expiresAt: base + 3600 * 1000 + d,
          );
      h.chat.roomMessages['r']!.addAll([
        at('s1', 1),
        at('s2', 2),
        at('t1', 3, kind: 'text'),
        at('s3', 4),
      ]);
      await h.show(tester, const RoomScreen(roomId: 'r'));
      expect(find.byType(ScreenshotLine), findsNWidgets(2));
      expect(_k('room.msg.s1'), findsNothing);
      expect(_k('room.msg.s2'), findsOneWidget);
      expect(_k('room.msg.s3'), findsOneWidget);
    });

    testWidgets('대화 목록 미리보기: 마지막이 캡처 줄이면 같은 글(제안)', (tester) async {
      h.chat.summaries
        ..clear()
        ..add(
          summary(
            'r',
            'Mia',
            lastKind: 'screenshot',
            lastSortAt: h.chat.nowMs,
            earliestExpiresAt: h.chat.nowMs + 3600 * 1000,
            earliestTtl: 86400,
          ),
        );
      await h.show(tester, const ChatsScreen());
      expect(find.text('Mia took a screenshot'), findsOneWidget);
    });
  });
}
