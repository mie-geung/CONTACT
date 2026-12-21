// 화면 5 대화방(S6b) 위젯 시험: 가짜 대화 엔진 + 가짜 시계.

import 'dart:async';

import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/room/composer.dart';
import 'package:contact/src/features/room/room_controller.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:contact/src/ui/widgets/remaining_ring.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat_fakes.dart';

const _min = 60 * 1000;
const _hour = 60 * _min;

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  late ChatHarness h;
  setUp(() => h = ChatHarness());

  // 방 'r'(Mia, 24시간)과 메시지들.
  void room(
    List<ChatMessage> Function(FakeChatService c) build, {
    int ttl = 86400,
    bool peerGone = false,
  }) {
    h.chat.addRoom(
      summary('r', 'Mia', roomTtl: ttl, peerGone: peerGone),
      build(h.chat),
    );
  }

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) => h.show(tester, const RoomScreen(roomId: 'r'), locale: locale);

  RemainingRing ring(WidgetTester tester) =>
      tester.widget<RemainingRing>(_k('room.ring'));

  double opacityOf(WidgetTester tester, String id) {
    final o = find.ancestor(
      of: find.descendant(of: _k('room.msg.$id'), matching: find.byType(Text)),
      matching: find.byType(Opacity),
    );
    if (o.evaluate().isEmpty) return 1.0;
    return tester.widget<Opacity>(o.first).opacity;
  }

  Color bubbleColor(WidgetTester tester, String id) {
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: _k('room.msg.$id'),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    return (box.decoration as BoxDecoration).color!;
  }

  group('머리', () {
    testWidgets('room_header_timer_text_en_ko', (tester) async {
      room((c) => [], ttl: 3600);
      await open(tester);
      expect(tester.widget<Text>(_k('room.name')).data, 'Mia');
      expect(
        tester.widget<Text>(_k('room.ttl')).data,
        'Disappears after 1 hour',
      );
      await open(tester, locale: const Locale('ko'));
      expect(tester.widget<Text>(_k('room.ttl')).data, '1시간 뒤 사라져요');
    });

    testWidgets('room_header_ring_earliest', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('a', sortAt: now - 2 * _hour, expiresAt: now + 22 * _hour),
          // 1시간 방에서 받은 글(ttl 3600): 30분 남음 → 0.5 가 가장 먼저 사라짐.
          c.msg(
            'b',
            sortAt: now - _hour,
            expiresAt: now + 30 * _min,
            ttl: 3600,
          ),
        ],
      );
      await open(tester);
      expect(ring(tester).fraction, closeTo(0.5, 1e-9));
    });

    testWidgets('room_ring_updates_each_minute', (tester) async {
      final now = h.chat.nowMs;
      room((c) => [c.msg('a', expiresAt: now + _hour, ttl: 3600)]);
      await open(tester);
      expect(ring(tester).fraction, closeTo(1.0, 1e-9));
      expect(ring(tester).semanticsValue, '1 hour');
      await h.advance(tester, const Duration(minutes: 1));
      expect(ring(tester).fraction, closeTo(59 / 60, 1e-9));
      expect(ring(tester).semanticsValue, '59 minutes');
      await h.advance(tester, const Duration(minutes: 1));
      expect(ring(tester).semanticsValue, '58 minutes');
    });
  });

  group('말풍선', () {
    testWidgets('room_bubbles_sent_received_style', (tester) async {
      room(
        (c) => [
          c.msg('in', body: 'What time tomorrow?'),
          c.msg('out', fromMe: true, body: 'How about 3?'),
          c.msg('long', fromMe: true, body: 'long ' * 80),
        ],
      );
      await open(tester);
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(bubbleColor(tester, 'in'), AppColors.fill);
      expect(bubbleColor(tester, 'out'), AppColors.ink);
      final inText = tester.widget<Text>(
        find.descendant(of: _k('room.msg.in'), matching: find.byType(Text)),
      );
      final outText = tester.widget<Text>(
        find.descendant(of: _k('room.msg.out'), matching: find.byType(Text)),
      );
      expect(inText.style!.color, AppColors.ink);
      expect(outText.style!.color, AppColors.onInk);
      expect(inText.style!.fontSize, AppText.body.fontSize);
      // 받은 것은 왼쪽 16, 보낸 것은 오른쪽 16.
      expect(tester.getTopLeft(_k('room.msg.in')).dx, AppSpace.s16);
      expect(tester.getTopRight(_k('room.msg.out')).dx, width - AppSpace.s16);
      // 긴 글은 화면 너비의 75% 안에서 줄바꿈.
      expect(
        tester.getSize(_k('room.msg.long')).width,
        lessThanOrEqualTo(width * 0.75),
      );
      expect(
        tester.getSize(_k('room.msg.long')).width,
        greaterThan(width * 0.7),
      );
      // 둥글기·안쪽 여백.
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: _k('room.msg.in'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        (box.decoration as BoxDecoration).borderRadius,
        BorderRadius.circular(AppShape.bubbleRadius),
      );
      expect(
        tester
            .widget<Padding>(
              find
                  .descendant(
                    of: _k('room.msg.in'),
                    matching: find.byType(Padding),
                  )
                  .first,
            )
            .padding,
        AppShape.bubblePadding,
      );
    });

    testWidgets('room_bubble_gaps_same_side_8_other_side_12', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('a', sortAt: now - 3 * _min),
          c.msg('b', sortAt: now - 2 * _min),
          c.msg('c', fromMe: true, sortAt: now - _min),
        ],
      );
      await open(tester);
      final gapAB =
          tester.getTopLeft(_k('room.msg.b')).dy -
          tester.getBottomLeft(_k('room.msg.a')).dy;
      final gapBC =
          tester.getTopLeft(_k('room.msg.c')).dy -
          tester.getBottomLeft(_k('room.msg.b')).dy;
      expect(gapAB, AppSpace.s8);
      expect(gapBC, AppSpace.s12);
    });

    testWidgets('room_time_separator_5min', (tester) async {
      final now = DateTime(2026, 12, 21, 15, 12).millisecondsSinceEpoch;
      final yesterday = DateTime(2026, 12, 20, 16, 10).millisecondsSinceEpoch;
      room(
        (c) => [
          c.msg('y', sortAt: yesterday, expiresAt: now + _hour),
          c.msg('t0', sortAt: now - 20 * _min),
          c.msg('t5', sortAt: now - 15 * _min), // 정확히 5분 → 없음
          c.msg('t10', sortAt: now - 10 * _min + 1), // 5분 + 1ms → 있음
        ],
      );
      await open(tester);
      expect(_k('room.sep.y'), findsOneWidget);
      expect(find.text('Yesterday 4:10\u202FPM'), findsOneWidget);
      expect(_k('room.sep.t0'), findsOneWidget);
      expect(find.text('2:52\u202FPM'), findsOneWidget);
      expect(_k('room.sep.t5'), findsNothing);
      expect(_k('room.sep.t10'), findsOneWidget);
      await open(tester, locale: const Locale('ko'));
      expect(find.text('어제 오후 4:10'), findsOneWidget);
    });

    testWidgets('room_fade_last_10_percent', (tester) async {
      final now = h.chat.nowMs;
      const ttl = 86400 * 1000;
      room(
        (c) => [
          c.msg('r10', expiresAt: now + ttl ~/ 10),
          c.msg('r05', fromMe: true, expiresAt: now + ttl ~/ 20),
          c.msg('r0', expiresAt: now + 1),
        ],
      );
      await open(tester);
      expect(opacityOf(tester, 'r10'), 1.0);
      expect(opacityOf(tester, 'r05'), closeTo(0.7, 1e-6));
      expect(opacityOf(tester, 'r0'), closeTo(0.4, 1e-3));
      // 순수 함수 경계.
      expect(fadeOpacity(0.1), 1.0);
      expect(fadeOpacity(0.05), closeTo(0.7, 1e-9));
      expect(fadeOpacity(0), 0.4);
    });

    testWidgets('room_fade_starts_on_timer_without_events', (tester) async {
      final now = h.chat.nowMs;
      // 1시간 방: 흐림 구간(남은 6분)까지 6분 30초.
      room(
        (c) => [c.msg('a', expiresAt: now + 12 * _min + 30 * 1000, ttl: 3600)],
      );
      await open(tester);
      expect(opacityOf(tester, 'a'), 1.0);
      await h.advance(tester, const Duration(minutes: 6, seconds: 30));
      expect(opacityOf(tester, 'a'), closeTo(1.0, 1e-9));
      await h.advance(tester, const Duration(minutes: 3));
      expect(opacityOf(tester, 'a'), closeTo(0.4 + 0.6 * 0.5, 1e-6));
    });

    testWidgets('room_message_disappears_at_expiry', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('soon', body: 'bye', expiresAt: now + 90 * 1000),
          c.msg('later', body: 'stay'),
        ],
      );
      await open(tester);
      expect(find.text('bye'), findsOneWidget);
      final reads = h.chat.messagesCalls;
      await h.advance(tester, const Duration(seconds: 89));
      expect(find.text('bye'), findsOneWidget);
      await h.advance(tester, const Duration(seconds: 1));
      // 다른 사건 없이 타이머만으로 사라짐(다시 읽지 않음).
      expect(find.text('bye'), findsNothing);
      expect(find.text('stay'), findsOneWidget);
      expect(h.chat.messagesCalls, reads);
    });

    testWidgets('room_no_copy_menu', (tester) async {
      room((c) => [c.msg('in', body: 'secret')]);
      await open(tester);
      await tester.longPress(_k('room.msg.in'));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsNothing);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(EditableText), findsOneWidget); // 입력 칸 하나뿐
    });

    testWidgets('room_keys_hold_no_text', (tester) async {
      room((c) => [c.msg('m1', body: 'private words')]);
      await open(tester);
      for (final e
          in find.byWidgetPredicate((w) => w.key is ValueKey).evaluate()) {
        expect('${e.widget.key}', isNot(contains('private')));
      }
    });
  });

  group('보내기', () {
    testWidgets('room_send_results', (tester) async {
      room((c) => []);
      await open(tester);
      // 공백뿐: 엔진을 부르지 않음.
      await tester.enterText(_k('room.input'), '   ');
      await tester.tap(_k('room.send'));
      await tester.pump();
      expect(h.chat.sent, isEmpty);
      // queued: 입력 칸 비움, 말풍선이 생김.
      await tester.enterText(_k('room.input'), 'hello');
      await tester.tap(_k('room.send'));
      await tester.pump();
      await tester.pump();
      expect(h.chat.sent, ['hello']);
      expect(
        tester.widget<TextField>(_k('room.input')).controller!.text,
        isEmpty,
      );
      expect(find.text('hello'), findsOneWidget);
      // unavailable: 글 남고 한 줄.
      h.chat.sendResult = SendResult.unavailable;
      await tester.enterText(_k('room.input'), 'again');
      await tester.tap(_k('room.send'));
      await tester.pump();
      expect(
        tester.widget<TextField>(_k('room.input')).controller!.text,
        'again',
      );
      expect(find.text("Couldn't send"), findsOneWidget);
      // 고치면 사라짐.
      await tester.enterText(_k('room.input'), 'again!');
      await tester.pump();
      expect(find.text("Couldn't send"), findsNothing);
      // 기다리는 동안 두 번 눌러도 한 번만.
      h.chat.sendResult = SendResult.queued;
      final gate = h.chat.sendGate = Completer<void>();
      await tester.tap(_k('room.send'));
      await tester.pump();
      await tester.tap(_k('room.send'));
      await tester.pump();
      expect(h.chat.sent.where((t) => t == 'again!').length, 1);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<TextField>(_k('room.input')).controller!.text,
        isEmpty,
      );
    });

    testWidgets('input_payload_over_20k_shows_too_long', (tester) async {
      room((c) => []);
      await open(tester);
      h.chat.sendResult = SendResult.tooLong;
      final text = '\u0001' * 4000;
      await tester.enterText(_k('room.input'), text);
      await tester.tap(_k('room.send'));
      await tester.pump();
      expect(find.text('Message is too long'), findsOneWidget);
      expect(tester.widget<TextField>(_k('room.input')).controller!.text, text);
      await tester.enterText(_k('room.input'), 'short');
      await tester.pump();
      expect(find.text('Message is too long'), findsNothing);
    });

    testWidgets('room_send_failed_retry', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg(
            'f',
            fromMe: true,
            status: MessageStatus.failed,
            sortAt: now - _min,
          ),
          c.msg(
            's',
            fromMe: true,
            status: MessageStatus.sending,
            sendingSince: now,
          ),
          c.msg('ok', fromMe: true, sortAt: now),
          c.msg('gone', fromMe: true, status: MessageStatus.gone, sortAt: now),
        ],
      );
      await open(tester);
      expect(_k('room.fail.f'), findsOneWidget);
      expect(_k('room.fail.s'), findsNothing);
      expect(_k('room.fail.ok'), findsNothing);
      expect(_k('room.fail.gone'), findsNothing);
      // 30초에 사건 없이 나타남.
      await h.advance(tester, const Duration(seconds: 29));
      expect(_k('room.fail.s'), findsNothing);
      await h.advance(tester, const Duration(seconds: 1));
      expect(_k('room.fail.s'), findsOneWidget);
      expect(find.text("Couldn't send. Tap to retry"), findsNWidgets(2));
      // 실패 한 줄은 흐리지 않고 버튼으로 읽힌다.
      expect(
        tester.getSemantics(_k('room.fail.s')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          label: "Couldn't send. Tap to retry",
        ),
      );
      await tester.tap(_k('room.fail.s'));
      await tester.pump();
      await tester.tap(_k('room.fail.f'));
      await tester.pump();
      expect(h.chat.retried, ['s', 'f']);
    });

    testWidgets('input_limit_4000_code_points', (tester) async {
      room((c) => []);
      await open(tester);
      // 이모지(코드 포인트 2개짜리 UTF-16) 4,001개 붙여넣기 → 4,000 코드 포인트로 잘림.
      await tester.enterText(_k('room.input'), '😀' * 4001);
      await tester.pump();
      final t = tester.widget<TextField>(_k('room.input')).controller!.text;
      expect(t.runes.length, 4000);
      // 이모지 조합(가족: 7 코드 포인트)이 잘려도 한도를 넘지 않음.
      const family = '👨‍👩‍👧';
      final v = const CodePointLimitFormatter(10).formatEditUpdate(
        TextEditingValue.empty,
        TextEditingValue(
          text: family * 2,
          selection: TextSelection.collapsed(offset: (family * 2).length),
        ),
      );
      expect(v.text.runes.length, 10);
      expect(v.selection.baseOffset, v.text.length);
      // 한도 안은 그대로.
      const ok = TextEditingValue(text: 'abc');
      expect(
        const CodePointLimitFormatter(10).formatEditUpdate(ok, ok),
        same(ok),
      );
    });

    testWidgets('input_ime_composing_not_cut', (tester) async {
      const f = CodePointLimitFormatter(3);
      // 조합 중(composing 범위가 있음): 자르지 않는다.
      const composing = TextEditingValue(
        text: '가나다라',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 3, end: 4),
      );
      expect(
        f.formatEditUpdate(TextEditingValue.empty, composing).text,
        '가나다라',
      );
      // 조합이 끝나면 자른다.
      const done = TextEditingValue(
        text: '가나다라',
        selection: TextSelection.collapsed(offset: 4),
      );
      final v = f.formatEditUpdate(composing, done);
      expect(v.text, '가나다');
      expect(v.selection.baseOffset, 3);
    });

    testWidgets('send_button_semantics_disabled_when_empty', (tester) async {
      room((c) => []);
      await open(tester);
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(_k('room.send')),
        isSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: true,
          label: 'Send',
        ),
      );
      // 모양은 그대로 검은 원.
      Color circle() =>
          (tester.widget<Container>(_k('room.send.circle')).decoration!
                  as BoxDecoration)
              .color!;
      expect(circle(), AppColors.ink);
      expect(
        tester.getSize(_k('room.send.circle')),
        const Size.square(AppShape.sendButtonSize),
      );
      expect(
        tester.getSize(_k('room.send')),
        const Size.square(AppShape.minTap),
      );
      await tester.enterText(_k('room.input'), 'hi');
      await tester.pump();
      expect(
        tester.getSemantics(_k('room.send')),
        isSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          label: 'Send',
        ),
      );
      expect(circle(), AppColors.ink);
      handle.dispose();
    });

    testWidgets('room_input_style', (tester) async {
      room((c) => []);
      await open(tester, locale: const Locale('ko'));
      final tf = tester.widget<TextField>(_k('room.input'));
      expect(tf.decoration!.hintText, '메시지');
      expect(tf.minLines, 1);
      expect(tf.maxLines, 5);
      expect(tf.keyboardType, TextInputType.multiline);
      expect(tf.textCapitalization, TextCapitalization.sentences);
      expect(tf.enableIMEPersonalizedLearning, isFalse);
      expect(tf.maxLength, isNull);
      expect(tester.getSize(_k('room.input.box')).height, AppShape.inputHeight);
    });
  });

  group('빈 방·더 보낼 수 없음·+', () {
    testWidgets('room_empty_shows_connected_lines', (tester) async {
      room((c) => [], ttl: 604800);
      await open(tester);
      expect(
        tester.widget<Text>(_k('room.connected')).data,
        "You're connected with Mia",
      );
      expect(
        tester.widget<Text>(_k('room.emptyBody')).data,
        'Messages here disappear after 7 days.',
      );
      expect(_k('room.input'), findsOneWidget);
      // 메시지가 없으면 링은 읽지 않는다.
      expect(ring(tester).semanticsValue, isNull);
      expect(ring(tester).fraction, 0);
    });

    testWidgets('room_plus_hidden_until_s7', (tester) async {
      room((c) => [c.msg('a')]);
      await open(tester);
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets('recipient_gone_disables_input', (tester) async {
      room(
        (c) => [c.msg('g', fromMe: true, status: MessageStatus.gone)],
        peerGone: true,
      );
      await open(tester);
      expect(_k('room.input'), findsNothing);
      expect(_k('room.send'), findsNothing);
      expect(find.text("Can't send to this person anymore"), findsOneWidget);
      expect(_k('room.fail.g'), findsNothing);
      // 상대가 다시 연결됨 → 입력 줄이 돌아온다.
      h.chat.replaceRoom(summary('r', 'Mia'));
      h.chat.emit('r');
      await tester.pump();
      await tester.pump();
      expect(_k('room.input'), findsOneWidget);
      expect(_k('room.peerGone'), findsNothing);
    });

    testWidgets('recipient_gone_result_reloads_room', (tester) async {
      room((c) => []);
      await open(tester);
      await tester.enterText(_k('room.input'), 'hi');
      h.chat.sendResult = SendResult.recipientGone;
      h.chat.replaceRoom(summary('r', 'Mia', peerGone: true));
      await tester.tap(_k('room.send'));
      await tester.pump();
      await tester.pump();
      expect(_k('room.peerGone'), findsOneWidget);
    });
  });

  group('지우기', () {
    testWidgets('delete_for_everyone_only_own', (tester) async {
      room(
        (c) => [
          c.msg('in', body: 'theirs'),
          c.msg(
            'mine',
            fromMe: true,
            body: 'mine',
            status: MessageStatus.failed,
          ),
        ],
      );
      await open(tester);
      await tester.longPress(_k('room.msg.in'));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsNothing);
      await tester.longPress(_k('room.msg.mine'));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsOneWidget);
      expect(find.text('Delete for everyone'), findsOneWidget);
      // 메뉴는 말풍선 위, 오른쪽 맞춤, 높이 48.
      final menu = tester.getRect(_k('room.deleteMenu'));
      final bubble = tester.getRect(_k('room.msg.mine'));
      expect(menu.bottom, lessThanOrEqualTo(bubble.top));
      expect(menu.right, bubble.right);
      expect(menu.height, AppShape.minTap);
      // 바깥을 누르면 닫힘(지우지 않음).
      await tester.tapAt(const Offset(10, 300));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsNothing);
      expect(h.chat.deleted, isEmpty);
      // 실패면 그대로.
      h.chat.deleteResult = DeleteResult.failed;
      await tester.longPress(_k('room.msg.mine'));
      await tester.pump();
      await tester.tap(_k('room.deleteMenu'));
      await tester.pump();
      await tester.pump();
      expect(h.chat.deleted, ['mine']);
      expect(find.text('mine'), findsOneWidget);
      // 성공이면 사라짐.
      h.chat.deleteResult = DeleteResult.everyone;
      await tester.longPress(_k('room.msg.mine'));
      await tester.pump();
      await tester.tap(_k('room.deleteMenu'));
      await tester.pump();
      await tester.pump();
      expect(find.text('mine'), findsNothing);
    });

    testWidgets('delete_menu_peer_gone_label', (tester) async {
      room((c) => [c.msg('mine', fromMe: true)], peerGone: true);
      await open(tester, locale: const Locale('ko'));
      await tester.longPress(_k('room.msg.mine'));
      await tester.pump();
      expect(find.text('이 기기에서 지우기'), findsOneWidget);
      // 뒤로 가기로 닫힘.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_k('room.deleteMenu'), findsNothing);
      expect(find.byType(RoomScreen), findsOneWidget);
    });

    testWidgets('delete_menu_closes_when_bubble_expires', (tester) async {
      final now = h.chat.nowMs;
      room((c) => [c.msg('mine', fromMe: true, expiresAt: now + 10 * 1000)]);
      await open(tester);
      await tester.longPress(_k('room.msg.mine'));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsOneWidget);
      await h.advance(tester, const Duration(seconds: 10));
      await tester.pump();
      expect(_k('room.deleteMenu'), findsNothing);
      expect(h.chat.deleted, isEmpty);
    });

    testWidgets('own_bubble_long_press_semantics_hint', (tester) async {
      room(
        (c) => [
          c.msg('mine', fromMe: true, body: 'mine'),
          c.msg('in', body: 'theirs'),
        ],
      );
      await open(tester);
      final handle = tester.ensureSemantics();

      expect(
        tester.getSemantics(find.text('mine')),
        isSemantics(
          hasLongPressAction: true,
          onLongPressHint: 'Delete for everyone',
        ),
      );
      expect(
        tester.getSemantics(find.text('theirs')),
        isSemantics(hasLongPressAction: false),
      );
      handle.dispose();
    });
  });

  group('접근성·타이머', () {
    testWidgets('ring_semantics_reads_time_left_en_ko', (tester) async {
      final now = h.chat.nowMs;
      Future<void> check(int remainingMs, String en, String ko) async {
        await tester.pumpWidget(const SizedBox());
        h = ChatHarness();
        h.chat.addRoom(summary('r', 'Mia', roomTtl: 604800), [
          h.chat.msg('a', ttl: 604800, expiresAt: now + remainingMs),
        ]);
        final handle = tester.ensureSemantics();
        await open(tester);
        expect(
          tester.getSemantics(_k('room.ring')),
          isSemantics(
            label: 'Time left until the next message disappears',
            value: en,
          ),
        );
        await open(tester, locale: const Locale('ko'));
        expect(
          tester.getSemantics(_k('room.ring')),
          isSemantics(label: '다음 메시지가 사라질 때까지 남은 시간', value: ko),
        );
        handle.dispose();
      }

      await check(59 * 1000, 'Less than a minute', '1분 미만');
      await check(59 * _min + 59 * 1000, '59 minutes', '59분');
      await check(47 * _hour + 59 * _min, '47 hours', '47시간');
      await check(48 * _hour, '2 days', '2일');
    });

    testWidgets('room_large_text_no_overflow', (tester) async {
      final now = h.chat.nowMs;
      h.chat.addRoom(
        summary('r', 'A very long friend name that should be cut' * 2),
        [
          h.chat.msg('a', body: 'word ' * 60, sortAt: now - 10 * _min),
          h.chat.msg(
            'b',
            fromMe: true,
            body: 'short',
            status: MessageStatus.failed,
          ),
        ],
      );
      await h.show(tester, const RoomScreen(roomId: 'r'), textScale: 2.0);
      expect(tester.takeException(), isNull);
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(
        tester.getSize(_k('room.msg.a')).width,
        lessThanOrEqualTo(width * 0.75),
      );
      expect(
        tester.widget<Text>(_k('room.name')).overflow,
        TextOverflow.ellipsis,
      );
      await tester.longPress(_k('room.msg.b'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('room_timers_cancelled_on_dispose', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('a', expiresAt: now + _hour),
          c.msg('s', fromMe: true, status: MessageStatus.sending),
        ],
      );
      await open(tester);
      final state = tester.state(find.byType(RoomScreen));
      expect(state.mounted, isTrue);
      await tester.pumpWidget(const SizedBox());
      // 남은 타이머가 있으면 시험 틀이 "Timer is still pending" 으로 실패시킨다.
      await tester.pump(const Duration(hours: 2));
      expect(state.mounted, isFalse);
    });

    testWidgets('room_resumed_recomputes', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('soon', body: 'bye', expiresAt: now + 30 * 1000),
          c.msg('stay', body: 'stay'),
        ],
      );
      await open(tester);
      // 뒤에 있는 동안 시계만 흐르고 타이머는 아직 안 돎.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      h.clock.advance(const Duration(seconds: 31));
      await tester.pump();
      expect(find.text('bye'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('bye'), findsNothing);
      expect(find.text('stay'), findsOneWidget);
    });

    testWidgets('room_changes_reload_coalesced', (tester) async {
      room((c) => [c.msg('a', body: 'one')]);
      await open(tester);
      final base = h.chat.messagesCalls;
      final gate = h.chat.messagesGate = Completer<void>();
      h.chat.emit('r');
      await tester.pump();
      // 읽는 중에 세 번 더 와도 끝난 뒤 한 번만 더 읽는다.
      h.chat.emit('r');
      h.chat.emit(null);
      h.chat.emit('r');
      h.chat.emit('other'); // 다른 방은 무시
      await tester.pump();
      expect(h.chat.messagesCalls, base + 1);
      h.chat.roomMessages['r']!.add(h.chat.msg('b', body: 'two'));
      h.chat.messagesGate = null;
      gate.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(h.chat.messagesCalls, base + 2);
      expect(find.text('two'), findsOneWidget);
    });

    testWidgets('room_controller_to_string_has_no_text', (tester) async {
      room((c) => [c.msg('a', body: 'hidden words')]);
      final c = RoomController(roomId: 'r', chat: h.chat)..start();
      await tester.pump();
      expect(c.messages.single.body, 'hidden words');
      expect('$c', isNot(contains('hidden')));
      expect('${c.messages.single}', isNot(contains('hidden')));
      c.dispose();
    });
  });
}
