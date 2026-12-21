// 시간 바꾸기 화면(S8) 위젯 시험: 시트(화면 8), 요청 작은 한 줄, 방 머리 링 누르기, 새 대화 기본 시간 화면.

import 'dart:async';

import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:contact/src/features/settings/default_timer_screen.dart';
import 'package:contact/src/features/timer/timer_request_line.dart';
import 'package:contact/src/features/timer/timer_sheet.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:contact/src/ui/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/chat_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

class _MemStore implements DefaultTimerStore {
  int value = 86400;
  bool fail = false;
  final List<int> saved = [];

  @override
  Future<int> load() async => value;

  @override
  Future<void> save(int ttl) async {
    if (fail) throw StateError('x');
    saved.add(ttl);
    value = ttl;
  }
}

// 저장마다 문을 열어야 끝나는 저장소(빠르게 두 번 고르기 시험).
class _GatedStore implements DefaultTimerStore {
  int value = 86400;
  final List<Completer<void>> gates = [];

  @override
  Future<int> load() async => value;

  @override
  Future<void> save(int ttl) async {
    final g = Completer<void>();
    gates.add(g);
    await g.future;
    value = ttl;
  }
}

void main() {
  group('시트', () {
    Future<List<int>> showSheet(
      WidgetTester tester, {
      int current = 86400,
      bool busy = false,
      TimerResult result = TimerResult.queued,
      Locale locale = const Locale('en'),
    }) async {
      final calls = <int>[];
      await tester.pumpWidget(
        _app(
          TimerSheet(
            peerName: 'Mia',
            currentTtl: current,
            busy: busy,
            onRequest: (to) async {
              calls.add(to);
              return result;
            },
          ),
          locale: locale,
        ),
      );
      return calls;
    }

    PrimaryButton button(WidgetTester tester) =>
        tester.widget<PrimaryButton>(_k('timer.send'));

    testWidgets('timer_sheet_current_marked', (tester) async {
      final calls = await showSheet(tester, current: 86400);
      expect(_k('timer.current.86400'), findsOneWidget);
      expect(_k('timer.current.3600'), findsNothing);
      expect(find.text('Current'), findsOneWidget);
      // 처음에는 아무것도 고르지 않아 버튼이 꺼져 있다.
      expect(button(tester).enabled, isFalse);
      // 지금 것은 누를 수 없다.
      await tester.tap(_k('timer.option.86400'));
      await tester.pump();
      expect(button(tester).enabled, isFalse);
      // 고르면 진한 바탕 + 버튼 켜짐 → 보내기.
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      final box = tester.widget<Container>(
        find
            .descendant(
              of: _k('timer.option.3600'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect((box.decoration! as BoxDecoration).color, AppColors.ink);
      expect(button(tester).enabled, isTrue);
      await tester.tap(_k('timer.send'));
      await tester.pump();
      expect(calls, [3600]);
    });

    testWidgets('timer_sheet_texts_en_ko', (tester) async {
      await showSheet(tester);
      expect(find.text('Change disappearing time'), findsOneWidget);
      expect(
        find.text('If Mia accepts, it applies to messages sent after that.'),
        findsOneWidget,
      );
      expect(find.text('1 hour'), findsOneWidget);
      expect(find.text('24 hours'), findsOneWidget);
      expect(find.text('7 days'), findsOneWidget);
      expect(find.text('Send request'), findsOneWidget);
      await showSheet(tester, locale: const Locale('ko'));
      await tester.pumpAndSettle();
      expect(find.text('사라지는 시간 바꾸기'), findsOneWidget);
      expect(find.text('Mia님이 수락하면, 그 뒤에 보내는 메시지부터 바뀌어요.'), findsOneWidget);
      expect(find.text('1시간'), findsOneWidget);
      expect(find.text('24시간'), findsOneWidget);
      expect(find.text('7일'), findsOneWidget);
      expect(find.text('지금'), findsOneWidget);
      expect(find.text('변경 요청 보내기'), findsOneWidget);
    });

    testWidgets('timer_sheet_disabled_while_pending', (tester) async {
      await showSheet(tester, busy: true);
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      expect(button(tester).enabled, isFalse);
      expect(
        find.text('A change is already waiting for an answer.'),
        findsOneWidget,
      );
    });

    testWidgets('timer_sheet_busy_result_and_failure_line', (tester) async {
      await showSheet(tester, result: TimerResult.unavailable);
      await tester.tap(_k('timer.option.604800'));
      await tester.pump();
      await tester.tap(_k('timer.send'));
      await tester.pump();
      expect(find.text("Couldn't send. Try again."), findsOneWidget);
      expect(button(tester).enabled, isTrue, reason: '다시 시도할 수 있음');
      await showSheet(tester, result: TimerResult.busy);
      await tester.pump();
      await tester.tap(_k('timer.option.604800'));
      await tester.pump();
      await tester.tap(_k('timer.send'));
      await tester.pump();
      expect(
        find.text('A change is already waiting for an answer.'),
        findsOneWidget,
      );
      expect(button(tester).enabled, isFalse);
    });
  });

  group('요청 한 줄', () {
    testWidgets('request_line_received_buttons', (tester) async {
      var accepted = 0;
      var declined = 0;
      await tester.pumpWidget(
        _app(
          TimerRequestLine(
            to: 3600,
            fromMe: false,
            peerName: 'Mia',
            onAccept: () => accepted++,
            onDecline: () => declined++,
          ),
        ),
      );
      expect(find.text('Mia wants to change it to 1 hour'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      await tester.tap(_k('timer.line.accept'));
      await tester.tap(_k('timer.line.decline'));
      expect((accepted, declined), (1, 1));
      // 한국어: 디자인 꼴("지훈님이 7일로 바꾸자고 해요").
      await tester.pumpWidget(
        _app(
          const TimerRequestLine(to: 604800, fromMe: false, peerName: '지훈'),
          locale: const Locale('ko'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('지훈님이 7일로 바꾸자고 해요'), findsOneWidget);
      expect(find.text('거절'), findsOneWidget);
      expect(find.text('수락'), findsOneWidget);
    });

    testWidgets('request_line_sent_cancel', (tester) async {
      var cancelled = 0;
      await tester.pumpWidget(
        _app(
          TimerRequestLine(
            to: 604800,
            fromMe: true,
            peerName: 'Mia',
            onCancel: () => cancelled++,
          ),
          locale: const Locale('ko'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('7일로 바꾸자고 요청했어요'), findsOneWidget);
      expect(find.text('수락'), findsNothing);
      await tester.tap(_k('timer.line.cancel'));
      expect(cancelled, 1);
    });

    testWidgets('request_line_tap_target_48', (tester) async {
      await tester.pumpWidget(
        _app(
          TimerRequestLine(
            to: 3600,
            fromMe: false,
            peerName: 'Mia',
            onAccept: () {},
            onDecline: () {},
          ),
        ),
      );
      for (final k in ['timer.line.accept', 'timer.line.decline']) {
        final s = tester.getSize(_k(k));
        expect(s.height, greaterThanOrEqualTo(AppShape.minTap));
        expect(s.width, greaterThanOrEqualTo(AppShape.minTap));
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    });

    testWidgets('request_line_large_text_no_overflow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _app(
          TimerRequestLine(
            to: 86400,
            fromMe: false,
            peerName: 'Maximilian Alexander',
            onAccept: () {},
            onDecline: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('대화방', () {
    late ChatHarness h;
    setUp(() => h = ChatHarness());

    Future<void> open(WidgetTester tester) =>
        h.show(tester, const RoomScreen(roomId: 'r'));

    testWidgets('ring_opens_sheet', (tester) async {
      h.chat.addRoom(summary('r', 'Mia'));
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      expect(find.byType(TimerSheet), findsOneWidget);
      expect(_k('timer.current.86400'), findsOneWidget);
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      await tester.tap(_k('timer.send'));
      await tester.pumpAndSettle();
      expect(h.chat.timerCalls, ['request:3600']);
      expect(find.byType(TimerSheet), findsNothing, reason: '보내면 닫힘');
    });

    testWidgets('ring_does_not_open_when_peer_gone', (tester) async {
      h.chat.addRoom(summary('r', 'Mia', peerGone: true));
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      expect(find.byType(TimerSheet), findsNothing);
    });

    testWidgets('header_text_updates_after_accept', (tester) async {
      final exp = h.chat.nowMs + 3600 * 1000;
      h.chat.addRoom(
        summary('r', 'Mia', pendingTo: 3600, pendingExpiresAt: exp),
      );
      await open(tester);
      expect(find.text('Disappears after 24 hours'), findsOneWidget);
      expect(find.text('Mia wants to change it to 1 hour'), findsOneWidget);
      await tester.tap(_k('timer.line.accept'));
      // 엔진이 시간을 바꾸고 변화를 알린다.
      h.chat.replaceRoom(summary('r', 'Mia', roomTtl: 3600));
      h.chat.emit('r');
      await tester.pump();
      await tester.pump();
      expect(h.chat.timerCalls, ['accept']);
      expect(find.text('Disappears after 1 hour'), findsOneWidget);
      expect(_k('room.timerLine'), findsNothing);
    });

    testWidgets('ring_has_screen_reader_label', (tester) async {
      final handle = tester.ensureSemantics();
      h.chat.addRoom(summary('r', 'Mia'));
      await open(tester);
      expect(
        find.bySemanticsLabel(RegExp('Change disappearing time')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('request_line_failure_shows_notice', (tester) async {
      final exp = h.chat.nowMs + 3600 * 1000;
      h.chat.addRoom(
        summary('r', 'Mia', pendingTo: 3600, pendingExpiresAt: exp),
      );
      h.chat.timerResult = TimerResult.unavailable;
      await open(tester);
      await tester.tap(_k('timer.line.accept'));
      await tester.pump();
      await tester.pump();
      expect(find.text("Couldn't send. Try again."), findsOneWidget);
      // 다시 눌러 보내지면 한 줄이 사라진다.
      h.chat.timerResult = TimerResult.queued;
      await tester.tap(_k('timer.line.decline'));
      await tester.pump();
      await tester.pump();
      expect(find.text("Couldn't send. Try again."), findsNothing);
      expect(h.chat.timerCalls, ['accept', 'decline']);
    });

    testWidgets('request_line_buttons_off_while_sending', (tester) async {
      final exp = h.chat.nowMs + 3600 * 1000;
      h.chat.addRoom(
        summary('r', 'Mia', pendingTo: 3600, pendingExpiresAt: exp),
      );
      final gate = Completer<void>();
      h.chat.timerGate = gate;
      await open(tester);
      await tester.tap(_k('timer.line.accept'));
      await tester.pump();
      await tester.tap(_k('timer.line.accept'));
      await tester.tap(_k('timer.line.decline'));
      await tester.pump();
      expect(h.chat.timerCalls, ['accept'], reason: '보내는 동안 버튼이 꺼짐');
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('sheet_follows_room_changes', (tester) async {
      h.chat.addRoom(summary('r', 'Mia'));
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      // 열어 둔 사이 상대가 1시간 요청을 보내고, 그다음 수락으로 방 시간이 1시간이 됨.
      h.chat.replaceRoom(
        summary(
          'r',
          'Mia',
          pendingTo: 604800,
          pendingExpiresAt: h.chat.nowMs + 86400 * 1000,
        ),
      );
      h.chat.emit('r');
      await tester.pumpAndSettle();
      expect(
        find.text('A change is already waiting for an answer.'),
        findsOneWidget,
      );
      h.chat.replaceRoom(summary('r', 'Mia', roomTtl: 3600));
      h.chat.emit('r');
      await tester.pumpAndSettle();
      expect(_k('timer.current.3600'), findsOneWidget, reason: '"지금"이 따라감');
      expect(
        find.text('A change is already waiting for an answer.'),
        findsNothing,
      );
      expect(
        tester.widget<PrimaryButton>(_k('timer.send')).enabled,
        isFalse,
        reason: '고른 값이 새 "지금"이 되어 고른 것을 지움',
      );
      // 더 보낼 수 없게 되면 시트가 닫힌다.
      h.chat.replaceRoom(summary('r', 'Mia', roomTtl: 3600, peerGone: true));
      h.chat.emit('r');
      await tester.pumpAndSettle();
      expect(find.byType(TimerSheet), findsNothing);
    });

    testWidgets('sheet_same_result_clears_pick', (tester) async {
      h.chat.addRoom(summary('r', 'Mia'));
      h.chat.timerResult = TimerResult.same;
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      await tester.tap(_k('timer.send'));
      await tester.pumpAndSettle();
      expect(find.byType(TimerSheet), findsOneWidget);
      expect(find.text("Couldn't send. Try again."), findsNothing);
      expect(tester.widget<PrimaryButton>(_k('timer.send')).enabled, isFalse);
    });

    testWidgets('sheet_closes_on_recipient_gone', (tester) async {
      h.chat.addRoom(summary('r', 'Mia'));
      h.chat.timerResult = TimerResult.recipientGone;
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      await tester.tap(_k('timer.option.3600'));
      await tester.pump();
      await tester.tap(_k('timer.send'));
      await tester.pumpAndSettle();
      expect(find.byType(TimerSheet), findsNothing);
    });

    testWidgets('pending_line_disappears_at_expiry', (tester) async {
      final exp = h.chat.nowMs + 90 * 1000;
      h.chat.addRoom(
        summary(
          'r',
          'Mia',
          pendingTo: 604800,
          pendingFromMe: true,
          pendingExpiresAt: exp,
        ),
      );
      await open(tester);
      expect(find.text('You asked to change it to 7 days'), findsOneWidget);
      await tester.tap(_k('timer.line.cancel'));
      await tester.pump();
      expect(h.chat.timerCalls, ['cancel']);
      // 다른 사건 없이 만료 순간 사라진다.
      await h.advance(tester, const Duration(seconds: 90));
      expect(_k('room.timerLine'), findsNothing);
    });

    testWidgets('sheet_busy_when_pending', (tester) async {
      h.chat.addRoom(
        summary(
          'r',
          'Mia',
          pendingTo: 3600,
          pendingExpiresAt: h.chat.nowMs + 3600 * 1000,
        ),
      );
      await open(tester);
      await tester.tap(_k('room.timer'));
      await tester.pumpAndSettle();
      expect(
        find.text('A change is already waiting for an answer.'),
        findsOneWidget,
      );
    });
  });

  group('새 대화 기본 시간', () {
    testWidgets('default_timer_rapid_picks_failure_shows_stored', (
      tester,
    ) async {
      final store = _GatedStore();
      await tester.pumpWidget(
        _app(DefaultTimerScreen(store: store), locale: const Locale('ko')),
      );
      await tester.pumpAndSettle();
      // 가(7일) → 나(1시간)를 빠르게. 가의 저장이 늦게 실패하고 나는 성공.
      await tester.tap(_k('defaultTimer.option.604800'));
      await tester.pump();
      await tester.tap(_k('defaultTimer.option.3600'));
      await tester.pump();
      store.gates.first.completeError(StateError('x'));
      await tester.pump();
      await tester.pump();
      store.gates.last.complete();
      await tester.pumpAndSettle();
      expect(store.value, 3600);
      expect(
        find.descendant(
          of: _k('defaultTimer.option.3600'),
          matching: _k('defaultTimer.check'),
        ),
        findsOneWidget,
        reason: '늦게 실패한 앞 저장이 화면을 되돌리지 않음',
      );
      expect(find.text('저장하지 못했어요. 다시 시도해 주세요.'), findsNothing);
      // 마지막 저장이 실패하면 실제로 저장된 값(1시간)을 다시 읽어 보인다.
      await tester.tap(_k('defaultTimer.option.86400'));
      await tester.pump();
      store.gates.last.completeError(StateError('x'));
      await tester.pumpAndSettle();
      expect(find.text('저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('defaultTimer.option.3600'),
          matching: _k('defaultTimer.check'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('default_timer_screen_saves', (tester) async {
      final store = _MemStore();
      await tester.pumpWidget(
        _app(DefaultTimerScreen(store: store), locale: const Locale('ko')),
      );
      await tester.pumpAndSettle();
      expect(find.text('새 대화 기본 시간'), findsOneWidget);
      expect(find.text('내 QR·초대 링크로 새로 연결하는 대화에 적용돼요.'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('defaultTimer.option.86400'),
          matching: _k('defaultTimer.check'),
        ),
        findsOneWidget,
      );
      await tester.tap(_k('defaultTimer.option.604800'));
      await tester.pumpAndSettle();
      expect(store.saved, [604800]);
      expect(
        find.descendant(
          of: _k('defaultTimer.option.604800'),
          matching: _k('defaultTimer.check'),
        ),
        findsOneWidget,
      );
      // 저장 실패: 앞의 값으로 되돌리고 한 줄.
      store.fail = true;
      await tester.tap(_k('defaultTimer.option.3600'));
      await tester.pumpAndSettle();
      expect(find.text('저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('defaultTimer.option.604800'),
          matching: _k('defaultTimer.check'),
        ),
        findsOneWidget,
      );
    });
  });
}
