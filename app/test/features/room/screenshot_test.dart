// 캡처 알림(S9b) 위젯 시험: 가짜 ScreenGuard·가짜 대화 엔진·가짜 시계.
// 보내는 쪽 — 방·사진 보기·시간 시트에서 찍으면 그 방에 보내고, 대화 목록·뒤에 있을 때는 보내지 않으며,
// 같은 방 10초 안에는 한 번만. 받는 쪽 — 방에 작은 한 줄(en/ko), 만료되면 사라짐, 대화 목록 미리보기.

import 'dart:typed_data';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/pairing/pairing_scope.dart';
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
import 'package:contact/src/platform/screen_guard.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../photo/photo_test_helpers.dart';
import '../chat_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

class _FakePhotos implements PhotoService {
  @override
  Future<SendResult> sendPhoto(String roomId, PreparedPhoto photo) async =>
      SendResult.queued;

  @override
  Future<Uint8List?> open(String messageId) async => testJpeg(30, 40);
}

void main() {
  late ChatHarness h;
  late FakeScreenGuard guard;
  late VisibleRoom visible;
  late ScreenshotReporter reporter;
  late AppLifecycleState life;

  setUp(() {
    h = ChatHarness();
    guard = FakeScreenGuard();
    visible = VisibleRoom();
    life = AppLifecycleState.resumed;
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
      await h.advance(tester, const Duration(milliseconds: 9999));
      await shoot(tester);
      expect(h.chat.screenshots, ['r']);
      await h.advance(tester, const Duration(milliseconds: 1));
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
      await h.advance(tester, screenshotThrottle);
      await shoot(tester);
      expect(h.chat.screenshots, ['r', 'r']);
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
