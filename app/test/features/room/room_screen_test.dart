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

  // 대화 목록의 스크롤 위치.
  ScrollPosition listPos(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: _k('room.list'), matching: find.byType(Scrollable)),
      )
      .position;

  // 글이 목록 보이는 영역 안에 다 들어와 있는지.
  bool fullyVisible(WidgetTester tester, String text) {
    final f = find.descendant(of: _k('room.list'), matching: find.text(text));
    if (f.evaluate().isEmpty) return false;
    final r = tester.getRect(f);
    final l = tester.getRect(_k('room.list'));
    return r.top >= l.top - 0.01 && r.bottom <= l.bottom + 0.01;
  }

  // 글 [n] 개가 있는 방(1초 간격, 마지막이 가장 최근).
  void longRoom(FakeChatService c, int n) {
    final now = c.nowMs;
    c.addRoom(summary('r', 'Mia'), [
      for (var i = 0; i < n; i++)
        c.msg('m$i', body: 'line $i', sortAt: now - (n - i) * 1000),
    ]);
  }

  // 상대 글 하나가 도착한다.
  Future<void> arrive(WidgetTester tester, String id, String body) async {
    h.chat.roomMessages['r']!.add(h.chat.msg(id, body: body));
    h.chat.emit('r');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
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
      // 받은 것은 왼쪽 20, 보낸 것은 오른쪽 20(디자인을 잰 값, S6b 넓은 검정 7번).
      expect(tester.getTopLeft(_k('room.msg.in')).dx, AppSpace.s20);
      expect(tester.getTopRight(_k('room.msg.out')).dx, width - AppSpace.s20);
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
      expect(opacityOf(tester, 'r05'), closeTo(0.675, 1e-6));
      expect(opacityOf(tester, 'r0'), closeTo(0.35, 1e-3));
      // 순수 함수 경계(마지막 0.35 = 디자인의 흐린 말풍선, S6b 넓은 검정 7번).
      expect(fadeOpacity(0.1), 1.0);
      expect(fadeOpacity(0.05), closeTo(0.675, 1e-9));
      expect(fadeOpacity(0), 0.35);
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
      expect(opacityOf(tester, 'a'), closeTo(0.35 + 0.65 * 0.5, 1e-6));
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
          isSemantics(label: '가장 먼저 사라질 메시지까지 남은 시간', value: ko),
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

  group('넓은 검정 고침', () {
    // 2번: 실패 한 줄은 누르는 영역이 48 이상, 글자는 말풍선 바로 아래(위 4).
    testWidgets('fail_line_tap_target_48', (tester) async {
      room((c) => [c.msg('f', fromMe: true, status: MessageStatus.failed)]);
      await open(tester);
      final area = tester.getSize(_k('room.fail.f'));
      expect(area.height, greaterThanOrEqualTo(AppShape.minTap));
      expect(area.width, greaterThanOrEqualTo(AppShape.minTap));
      expect(
        tester.getTopLeft(find.text("Couldn't send. Tap to retry")).dy -
            tester.getBottomLeft(_k('room.msg.f')).dy,
        AppSpace.s4,
      );
      // 글자 아래 늘린 자리를 눌러도 다시 보낸다.
      final r = tester.getRect(_k('room.fail.f'));
      await tester.tapAt(Offset(r.center.dx, r.bottom - 2));
      await tester.pump();
      expect(h.chat.retried, ['f']);
    });

    // 3번: 기기 시계만 앞으로 바뀌고(타이머는 아직) 다른 이유로 다시 그려도 만료된 말풍선은 보이지 않는다.
    testWidgets('room_render_filters_expired_after_clock_jump', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg('x', body: 'secret', expiresAt: now + 30 * 1000),
          c.msg('y', body: 'stays', expiresAt: now + 10 * _hour),
        ],
      );
      await open(tester);
      expect(find.text('secret'), findsOneWidget);
      final before = h.chat.messagesCalls;
      h.clock.advance(const Duration(seconds: 40)); // 타이머는 깨지 않음
      // 다른 이유로 화면이 다시 그려짐(보내기 실패 안내 한 줄).
      h.chat.sendResult = SendResult.unavailable;
      await tester.enterText(_k('room.input'), 'typing');
      await tester.tap(_k('room.send'));
      await tester.pump();
      expect(find.text("Couldn't send"), findsOneWidget);
      expect(find.text('secret'), findsNothing);
      expect(find.text('stays'), findsOneWidget);
      // 그린 뒤 다시 계산해 링도 남은 글 기준(다시 읽지 않음).
      await tester.pump();
      expect(ring(tester).semanticsValue, '9 hours');
      expect(h.chat.messagesCalls, before);
    });

    // 3번: 스크롤로 새로 그려지는 줄도 그 사이 만료된 글이면 그리지 않는다.
    testWidgets('room_scroll_in_skips_expired', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          c.msg(
            'old',
            body: 'secret',
            sortAt: now - 60 * 1000,
            expiresAt: now + 30 * 1000,
          ),
          for (var i = 0; i < 40; i++)
            c.msg('m$i', body: 'line $i', sortAt: now - (40 - i) * 100),
        ],
      );
      await open(tester);
      expect(find.text('secret'), findsNothing); // 아직 화면 밖
      h.clock.advance(const Duration(seconds: 40)); // 타이머는 깨지 않음
      await tester.drag(_k('room.list'), const Offset(0, 3000));
      await tester.pumpAndSettle();
      expect(find.text('line 0'), findsOneWidget);
      expect(find.text('secret'), findsNothing);
    });

    // 4번: 한도에 찬 글 가운데에 넣어도 이미 쓴 글의 끝이 잘리지 않는다.
    testWidgets('input_limit_middle_insert_keeps_tail', (tester) async {
      const f = CodePointLimitFormatter(5);
      // 이미 한도: 넣은 글을 받지 않음.
      const full = TextEditingValue(
        text: 'abcde',
        selection: TextSelection.collapsed(offset: 1),
      );
      const typed = TextEditingValue(
        text: 'aXbcde',
        selection: TextSelection.collapsed(offset: 2),
      );
      expect(f.formatEditUpdate(full, typed), same(full));
      // 남은 2자리: 붙여넣은 글의 앞 2개만 들어가고 뒤 글은 그대로, 커서는 넣은 글 끝.
      const part = TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 1),
      );
      const pasted = TextEditingValue(
        text: 'aXYZWbc',
        selection: TextSelection.collapsed(offset: 5),
      );
      final v = f.formatEditUpdate(part, pasted);
      expect(v.text, 'aXYbc');
      expect(v.selection, const TextSelection.collapsed(offset: 3));
      // 선택한 글을 바꿔 넣기: 지운 자리만큼 더 들어감.
      const sel = TextEditingValue(
        text: 'abcde',
        selection: TextSelection(baseOffset: 1, extentOffset: 3),
      );
      const replaced = TextEditingValue(
        text: 'a😀😀😀de',
        selection: TextSelection.collapsed(offset: 7),
      );
      final w = f.formatEditUpdate(sel, replaced);
      expect(w.text, 'a😀😀de');
      expect(w.text.runes.length, 5);
      expect(w.selection, const TextSelection.collapsed(offset: 5));
      // 화면에서도: 한도에 찬 입력 칸 가운데에 넣어도 끝 글자가 그대로.
      room((c) => []);
      await open(tester);
      final ctl = tester.widget<TextField>(_k('room.input')).controller!;
      await tester.enterText(_k('room.input'), 'z' * 4000);
      ctl.selection = const TextSelection.collapsed(offset: 10);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '${'z' * 10}Q${'z' * 3989}END',
          selection: const TextSelection.collapsed(offset: 11),
        ),
      );
      await tester.pump();
      expect(ctl.text.runes.length, lessThanOrEqualTo(4000));
    });

    // 5번: 보내기를 기다리는 동안 더 쓴 글은 지우지 않는다.
    testWidgets('send_keeps_text_typed_while_waiting', (tester) async {
      room((c) => []);
      await open(tester);
      final ctl = tester.widget<TextField>(_k('room.input')).controller!;
      // 이어 쓴 경우: 보낸 앞부분만 빠짐.
      var gate = h.chat.sendGate = Completer<void>();
      await tester.enterText(_k('room.input'), 'hello');
      await tester.tap(_k('room.send'));
      await tester.pump();
      await tester.enterText(_k('room.input'), 'hello and more');
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(h.chat.sent, ['hello']);
      expect(ctl.text, ' and more');
      // 다르게 고친 경우: 그대로 둠.
      gate = h.chat.sendGate = Completer<void>();
      await tester.enterText(_k('room.input'), 'first');
      await tester.tap(_k('room.send'));
      await tester.pump();
      await tester.enterText(_k('room.input'), 'other words');
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(h.chat.sent, ['hello', 'first']);
      expect(ctl.text, 'other words');
    });

    // 8번: 위로 올려 보는 중에 새 글이 와도 보이던 글이 제자리, 맨 아래면 새 글이 보인다.
    testWidgets('scroll_up_keeps_position_on_new_message', (tester) async {
      final now = h.chat.nowMs;
      room(
        (c) => [
          for (var i = 0; i < 40; i++)
            c.msg('m$i', body: 'line $i', sortAt: now - (40 - i) * 1000),
        ],
      );
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 400));
      await tester.pumpAndSettle();
      final watch = find.text('line 25');
      expect(watch, findsOneWidget);
      final before = tester.getTopLeft(watch).dy;
      h.chat.roomMessages['r']!.add(
        h.chat.msg('new', body: 'a new message\nwith two lines', sortAt: now),
      );
      h.chat.emit('r');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(watch).dy, closeTo(before, 0.5));
      // 아래 글이 만료로 빠져도 제자리.
      h.chat.roomMessages['r']!.removeWhere((m) => m.id == 'm39');
      h.chat.emit('r');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(watch).dy, closeTo(before, 0.5));
      // 손으로 한 번 튕겨 끝까지 내리면 맨 아래에 닿고, 그 뒤 새 글이 오면 보인다(S6b 최종 검정 F1 뒤:
      // 예전에는 jumpTo(0) 를 여러 번 해야 맨 아래에 닿았다).
      await tester.fling(_k('room.list'), const Offset(0, -500), 2000);
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, 0);
      h.chat.roomMessages['r']!.add(
        h.chat.msg('n2', body: 'newest', sortAt: now),
      );
      h.chat.emit('r');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('newest'), findsOneWidget);
      final list = tester.getRect(_k('room.list'));
      expect(
        tester.getBottomLeft(find.text('newest')).dy,
        lessThan(list.bottom),
      );
    });

    // 10번: 방을 읽기 전에는 방 시간 글을 비워 둔다(잘못된 24시간 글이 잠깐 보이지 않게), 머리 높이는 그대로.
    testWidgets('room_header_ttl_blank_before_load', (tester) async {
      room((c) => [], ttl: 3600);
      final gate = h.chat.messagesGate = Completer<void>();
      await open(tester);
      expect(tester.widget<Text>(_k('room.ttl')).data, isEmpty);
      final blankH = tester.getSize(_k('room.ttl')).height;
      h.chat.messagesGate = null;
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(_k('room.ttl')).data,
        'Disappears after 1 hour',
      );
      expect(tester.getSize(_k('room.ttl')).height, blankH);
    });

    // 7번: 머리 링은 디자인을 잰 지름 20.
    testWidgets('room_header_ring_design_size', (tester) async {
      room((c) => []);
      await open(tester);
      expect(ring(tester).size, AppShape.headerRingSize);
      expect(tester.getSize(_k('room.ring')), const Size(20, 20));
      expect(
        AppShape.bubblePadding,
        const EdgeInsets.symmetric(horizontal: 15, vertical: 10.5),
      );
    });
  });
  // S6b 최종 검정(F1·F2): 맨 아래 따라가기와 끄는 중·미끄러지는 중 새 글.
  group('최종 검정 고침', () {
    // F1: 위로 올려 본 뒤(그사이 받은 글도 있음) 보내면 맨 아래로 가고, 그 뒤 오는 답장이 모두 보인다.
    testWidgets('send_while_scrolled_up_then_reply_visible', (tester) async {
      longRoom(h.chat, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, greaterThan(300));
      await arrive(tester, 'in', 'incoming\ntwo lines');
      await tester.enterText(_k('room.input'), 'MINE');
      await tester.tap(_k('room.send'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(listPos(tester).pixels, 0);
      expect(fullyVisible(tester, 'MINE'), isTrue);
      for (var j = 0; j < 3; j++) {
        await arrive(tester, 'rp$j', 'REPLY $j\nsecond line');
        expect(listPos(tester).pixels, 0, reason: 'reply $j');
        expect(fullyVisible(tester, 'REPLY $j\nsecond line'), isTrue);
      }
    });

    // F1: 실제 엔진처럼 sendText 가 돌려주기 전에 변경을 알려, 그 사이 그림이 그려지고 자리 되돌리기가 돌아도
    // 보낸 뒤에는 맨 아래에 있다.
    testWidgets('send_while_scrolled_up_engine_emits_inside_send', (
      tester,
    ) async {
      final c = _EmittingChat(h.clock);
      h.backend.chat = c;
      longRoom(c, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, 60);
      await tester.enterText(_k('room.input'), 'MINE');
      await tester.tap(_k('room.send'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(listPos(tester).pixels, 0);
      expect(fullyVisible(tester, 'MINE'), isTrue);
      c.roomMessages['r']!.add(c.msg('reply', body: 'REPLY'));
      c.emit('r');
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(listPos(tester).pixels, 0);
      expect(fullyVisible(tester, 'REPLY'), isTrue);
    });

    // F1: 맨 아래에서는 새 글이 여러 개 와도 계속 맨 아래.
    testWidgets('at_bottom_many_arrivals_stay_at_bottom', (tester) async {
      longRoom(h.chat, 40);
      await open(tester);
      for (var j = 0; j < 5; j++) {
        await arrive(tester, 'n$j', 'N$j\nx');
        expect(listPos(tester).pixels, 0);
        expect(fullyVisible(tester, 'N$j\nx'), isTrue);
      }
    });

    // F2: 손가락으로 끄는 중에 새 글이 와도 끌기가 이어진다(손가락을 더 움직이면 그만큼 움직임). 손을 떼고
    // 멈추면 새 글이 민 만큼 되돌려 읽던 글이 손가락이 옮긴 자리에 있다.
    testWidgets('incoming_during_drag_keeps_drag', (tester) async {
      longRoom(h.chat, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 300));
      await tester.pumpAndSettle();
      final g = await tester.startGesture(tester.getCenter(_k('room.list')));
      await g.moveBy(const Offset(0, 30));
      await tester.pump();
      await g.moveBy(const Offset(0, 30));
      await tester.pump();
      final watch = find.text('line 25');
      expect(watch, findsOneWidget);
      final y0 = tester.getTopLeft(watch).dy;
      await arrive(tester, 'in', 'incoming\ntwo lines');
      final p1 = listPos(tester).pixels;
      await g.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(listPos(tester).pixels - p1, closeTo(50, 0.5));
      // 천천히 떼어 튕기지 않게 한다.
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(watch).dy, closeTo(y0 + 50, 0.5));
    });

    // F2: 튕겨 미끄러지는 중에 새 글이 와도 관성이 이어진다.
    testWidgets('incoming_during_fling_keeps_momentum', (tester) async {
      longRoom(h.chat, 80);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.fling(_k('room.list'), const Offset(0, 300), 2000);
      await tester.pump(const Duration(milliseconds: 50));
      final p0 = listPos(tester).pixels;
      h.chat.roomMessages['r']!.add(h.chat.msg('in', body: 'incoming'));
      h.chat.emit('r');
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      final p1 = listPos(tester).pixels;
      await tester.pump(const Duration(milliseconds: 16));
      final p2 = listPos(tester).pixels;
      // 멈추지 않고 계속 움직인다.
      expect(p1, greaterThan(p0 + 20));
      expect(p2, greaterThan(p1 + 5));
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, greaterThan(p2 + 100));
      expect(tester.takeException(), isNull);
    });

    // 2차 N1: 위로 올려 보던 중 글이 모두 사라져(빈 방 두 줄) 목록이 없어졌다가 다시 생기면, 새 목록은 맨
    // 아래를 따라간다(꺼진 채로 남으면 새 글이 화면 아래 밖으로 밀림).
    testWidgets('all_gone_while_scrolled_up_new_list_follows_bottom', (
      tester,
    ) async {
      longRoom(h.chat, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 400));
      await tester.pumpAndSettle();
      h.chat.roomMessages['r']!.clear();
      h.chat.emit('r');
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(_k('room.connected'), findsOneWidget);
      final now = h.chat.nowMs;
      for (var i = 0; i < 30; i++) {
        h.chat.roomMessages['r']!.add(
          h.chat.msg('z$i', body: 'Z$i', sortAt: now - (30 - i) * 1000),
        );
      }
      h.chat.emit('r');
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      for (var j = 0; j < 3; j++) {
        await arrive(tester, 'n$j', 'N$j\nx\ny');
        expect(listPos(tester).pixels, 0, reason: 'arrival $j');
        expect(fullyVisible(tester, 'N$j\nx\ny'), isTrue);
      }
    });

    // iOS(튕기는 스크롤)에서도: 올려 봄 → 받은 글 → 보냄 → 답장이 보이고, 맨 아래에서 당겨 튕기는 중 온 글도 보인다.
    testWidgets('ios_bounce_send_and_overscroll_arrival_visible', (
      tester,
    ) async {
      longRoom(h.chat, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 400));
      await tester.pumpAndSettle();
      await arrive(tester, 'in', 'IN\nx');
      await tester.enterText(_k('room.input'), 'MINE');
      await tester.tap(_k('room.send'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(listPos(tester).pixels, 0);
      await arrive(tester, 'r0', 'R0\nx');
      expect(fullyVisible(tester, 'R0\nx'), isTrue);
      final g = await tester.startGesture(tester.getCenter(_k('room.list')));
      for (var i = 0; i < 5; i++) {
        await g.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(listPos(tester).pixels, lessThan(0));
      await arrive(tester, 'r1', 'R1\nx');
      await g.up();
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, 0);
      expect(fullyVisible(tester, 'R1\nx'), isTrue);
      await arrive(tester, 'r2', 'R2');
      expect(fullyVisible(tester, 'R2'), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    // 위로 올려 보다가 손으로 끝까지 내리면 따라가기가 다시 켜져 새 글이 보인다.
    testWidgets('scroll_back_to_bottom_by_hand_follows_again', (tester) async {
      longRoom(h.chat, 40);
      await open(tester);
      await tester.drag(_k('room.list'), const Offset(0, 500));
      await tester.pumpAndSettle();
      for (var j = 0; j < 5; j++) {
        await arrive(tester, 'n$j', 'incoming $j\nx\ny');
      }
      await tester.fling(_k('room.list'), const Offset(0, -1500), 3000);
      await tester.pumpAndSettle();
      expect(listPos(tester).pixels, 0);
      await arrive(tester, 'last', 'LAST');
      expect(listPos(tester).pixels, 0);
      expect(fullyVisible(tester, 'LAST'), isTrue);
    });
  });
}

// 실제 엔진처럼 저장 뒤 변경을 먼저 알리고 나서(그사이 한 그림이 지날 수 있게 잠깐 쉬고) 결과를 돌려주는 가짜.
class _EmittingChat extends FakeChatService {
  _EmittingChat(super.clock);

  @override
  Future<SendResult> sendText(String roomId, String text) async {
    final r = await super.sendText(roomId, text);
    emit(roomId);
    await Future<void>.delayed(Duration.zero);
    return r;
  }
}
