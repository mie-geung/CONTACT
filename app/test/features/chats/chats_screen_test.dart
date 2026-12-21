// 화면 3 대화 목록(S6b) 위젯 시험: 가짜 대화 엔진 + 가짜 시계.

import 'package:contact/src/features/chats/chats_screen.dart';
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

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1.0,
  }) =>
      h.show(tester, const ChatsScreen(), locale: locale, textScale: textScale);

  String textOf(WidgetTester tester, String key) =>
      tester.widget<Text>(_k(key)).data!;

  RemainingRing ring(WidgetTester tester, String id) =>
      tester.widget<RemainingRing>(_k('chats.ring.$id'));

  // 디자인 화면 3 과 같은 네 줄.
  void designRooms() {
    final now = h.chat.nowMs;
    h.chat
      ..addRoom(
        summary(
          'mia',
          'Mia',
          lastKind: 'text',
          preview: 'How about 7 tonight?',
          lastSortAt: now,
          earliestExpiresAt: now + 23 * _hour,
          earliestTtl: 86400,
        ),
      )
      ..addRoom(
        summary(
          'mom',
          'Mom',
          lastKind: 'text',
          preview: 'Text me when you arrive',
          lastSortAt: DateTime(2026, 12, 21, 9, 30).millisecondsSinceEpoch,
          earliestExpiresAt: now + 6 * _hour,
          earliestTtl: 86400,
        ),
      )
      ..addRoom(
        summary(
          'sam',
          'Sam',
          lastKind: 'photo',
          lastSortAt: DateTime(2026, 12, 20, 20).millisecondsSinceEpoch,
          earliestExpiresAt: now + 12 * _hour,
          earliestTtl: null, // 방 시간으로
          roomTtl: 86400,
        ),
      )
      ..addRoom(summary('han', 'Hannah'));
  }

  testWidgets('chats_list_order_and_preview', (tester) async {
    designRooms();
    await open(tester);
    // 엔진 순서 그대로(화면은 다시 정렬하지 않음).
    final ys = [
      for (final id in ['mia', 'mom', 'sam', 'han'])
        tester.getTopLeft(_k('chats.room.$id')).dy,
    ];
    expect(ys, [...ys]..sort());
    expect(textOf(tester, 'chats.name.mia'), 'Mia');
    expect(textOf(tester, 'chats.preview.mia'), 'How about 7 tonight?');
    expect(textOf(tester, 'chats.preview.sam'), 'Photo');
    expect(textOf(tester, 'chats.time.mia'), '3:12\u202FPM');
    expect(textOf(tester, 'chats.time.mom'), '9:30\u202FAM');
    expect(textOf(tester, 'chats.time.sam'), 'Yesterday');
    // 모양: 이름 bodyStrong, 미리보기 sub, 시각 caption, 한 줄 말줄임.
    final name = tester.widget<Text>(_k('chats.name.mia'));
    expect(name.style, AppText.bodyStrong);
    expect(name.maxLines, 1);
    expect(name.overflow, TextOverflow.ellipsis);
    final preview = tester.widget<Text>(_k('chats.preview.mia'));
    expect(preview.style, AppText.sub);
    expect(preview.maxLines, 1);
    expect(tester.widget<Text>(_k('chats.time.mia')).style, AppText.caption);
    // 좌우 여백 24, 링은 오른쪽 맞춤.
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getTopLeft(_k('chats.name.mia')).dx, AppSpace.screenH);
    expect(
      tester.getTopRight(_k('chats.ring.mia')).dx,
      width - AppSpace.screenH,
    );
    // 한국어.
    await open(tester, locale: const Locale('ko'));
    expect(textOf(tester, 'chats.preview.sam'), '사진');
    expect(textOf(tester, 'chats.time.sam'), '어제');
    expect(textOf(tester, 'chats.time.mia'), '오후 3:12');
  });

  testWidgets('chats_cleared_room_shows_gray_no_time', (tester) async {
    designRooms();
    await open(tester);
    expect(textOf(tester, 'chats.preview.han'), 'Chat cleared');
    expect(
      tester.widget<Text>(_k('chats.preview.han')).style!.color,
      AppColors.gray2,
    );
    expect(textOf(tester, 'chats.time.han'), isEmpty);
    expect(ring(tester, 'han').fraction, 0);
    expect(ring(tester, 'han').semanticsValue, isNull);
    await open(tester, locale: const Locale('ko'));
    expect(textOf(tester, 'chats.preview.han'), '사라진 대화');
  });

  testWidgets('chats_ring_fraction', (tester) async {
    designRooms();
    final now = h.chat.nowMs;
    h.chat.addRoom(
      summary(
        'hour',
        'Bo',
        roomTtl: 86400,
        lastKind: 'text',
        preview: 'x',
        lastSortAt: now,
        earliestExpiresAt: now + 30 * _min,
        earliestTtl: 3600,
      ),
    );
    await open(tester);
    expect(ring(tester, 'mia').fraction, closeTo(23 / 24, 1e-9));
    expect(ring(tester, 'mom').fraction, closeTo(6 / 24, 1e-9));
    // earliestTtl 이 없으면 방 시간.
    expect(ring(tester, 'sam').fraction, closeTo(12 / 24, 1e-9));
    expect(ring(tester, 'hour').fraction, closeTo(0.5, 1e-9));
    expect(ring(tester, 'mia').semanticsValue, '23 hours');
  });

  testWidgets('chats_ring_hint_line', (tester) async {
    await open(tester);
    expect(_k('chats.empty'), findsOneWidget);
    expect(_k('chats.ringHint'), findsNothing);
    designRooms();
    h.chat.emit();
    await tester.pump();
    await tester.pump();
    expect(_k('chats.empty'), findsNothing);
    expect(
      textOf(tester, 'chats.ringHint'),
      'The small ring shows time left until the next message disappears.',
    );
    expect(tester.widget<Text>(_k('chats.ringHint')).style, AppText.caption);
    // 마지막 줄 아래 20 띄움(디자인 약 63pt, S6b 넓은 검정 7번).
    expect(
      tester.getTopLeft(_k('chats.ringHint')).dy -
          tester.getBottomLeft(_k('chats.room.han')).dy,
      AppSpace.s20,
    );
    await open(tester, locale: const Locale('ko'));
    expect(
      textOf(tester, 'chats.ringHint'),
      '오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요.',
    );
  });

  testWidgets('chats_redraw_each_minute_and_at_expiry', (tester) async {
    final now = h.chat.nowMs;
    h.chat.addRoom(
      summary(
        'a',
        'A',
        lastKind: 'text',
        preview: 'x',
        lastSortAt: now,
        earliestExpiresAt: now + 90 * 1000,
        earliestTtl: 3600,
      ),
    );
    await open(tester);
    final base = h.chat.chatsCalls;
    await h.advance(tester, const Duration(minutes: 1));
    expect(h.chat.chatsCalls, base + 1);
    // 다음은 만료(30초 뒤)가 1분보다 이르다: 그때 다시 읽어 사라진 대화가 된다.
    h.chat.replaceRoom(summary('a', 'A'));
    await h.advance(tester, const Duration(seconds: 30));
    expect(h.chat.chatsCalls, base + 2);
    expect(textOf(tester, 'chats.preview.a'), 'Chat cleared');
    // 화면이 사라지면 타이머도 멈춘다.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(hours: 2));
    expect(h.chat.chatsCalls, base + 2);
  });

  testWidgets('chats_row_semantics_one_button', (tester) async {
    designRooms();
    final handle = tester.ensureSemantics();
    await open(tester);
    expect(
      tester.getSemantics(_k('chats.room.mia')),
      isSemantics(
        isButton: true,
        hasTapAction: true,
        label:
            'Mia\nHow about 7 tonight?\n3:12\u202FPM\n'
            'Time left until the next message disappears',
        value: '23 hours',
      ),
    );
    handle.dispose();
  });

  testWidgets('chats_tap_opens_room', (tester) async {
    designRooms();
    h.chat.roomMessages['mia'] = [h.chat.msg('m', body: 'hello')];
    await open(tester);
    await tester.tap(_k('chats.room.mia'));
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chats_large_text_no_overflow', (tester) async {
    designRooms();
    h.chat.replaceRoom(
      summary(
        'mia',
        'A very long friend name that should be cut ' * 3,
        lastKind: 'text',
        preview: 'long preview ' * 20,
        lastSortAt: h.chat.nowMs,
        earliestExpiresAt: h.chat.nowMs + _hour,
      ),
    );
    await open(tester, textScale: 2.0);
    expect(tester.takeException(), isNull);
    // 줄 높이는 글자와 함께 늘어난다.
    expect(
      tester.getSize(_k('chats.room.mom')).height,
      greaterThan(AppSpace.s16 * 2 + 15 * 2 * 2),
    );
  });

  // S6b 넓은 검정 1번: 읽기가 실패해도 다시 그리기 타이머가 다시 걸리고, 가장 이른 만료가 지난 줄은
  // 미리보기·시각을 비운다(만료된 글의 흔적이 목록에 남지 않게).
  testWidgets('chats_read_failure_keeps_timer', (tester) async {
    final now = h.chat.nowMs;
    h.chat.addRoom(
      summary(
        'a',
        'A',
        lastKind: 'text',
        preview: 'secret',
        lastSortAt: now,
        earliestExpiresAt: now + 30 * 1000,
        earliestTtl: 3600,
      ),
    );
    await open(tester);
    expect(textOf(tester, 'chats.preview.a'), 'secret');
    final base = h.chat.chatsCalls;
    // 만료 순간의 다시 읽기가 실패한다.
    h.chat.chatsError = StateError('db locked');
    await h.advance(tester, const Duration(seconds: 30));
    expect(h.chat.chatsCalls, base + 1);
    // 미리보기·시각이 비고 링도 비율 0, 읽을 값 없음.
    expect(textOf(tester, 'chats.preview.a'), isEmpty);
    expect(textOf(tester, 'chats.time.a'), isEmpty);
    expect(ring(tester, 'a').fraction, 0);
    expect(ring(tester, 'a').semanticsValue, isNull);
    expect(find.text('secret'), findsNothing);
    // 실패가 이어져도 헛돌지 않고 1분마다 다시 읽는다.
    await h.advance(tester, const Duration(seconds: 59));
    expect(h.chat.chatsCalls, base + 1);
    await h.advance(tester, const Duration(seconds: 1));
    expect(h.chat.chatsCalls, base + 2);
    // 읽기가 되살아나면 제 모양(사라진 대화).
    h.chat.chatsError = null;
    h.chat.replaceRoom(summary('a', 'A'));
    await h.advance(tester, const Duration(minutes: 1));
    expect(h.chat.chatsCalls, base + 3);
    expect(textOf(tester, 'chats.preview.a'), 'Chat cleared');
  });

  // 엔진이 돌려준 요약에 이미 지난 만료가 있으면 그 줄을 비우고 1초 뒤 다시 읽는다(바로 다시 읽으며 헛돌지 않음).
  testWidgets('chats_stale_summary_retries_soon_without_busy_loop', (
    tester,
  ) async {
    final now = h.chat.nowMs;
    h.chat.addRoom(
      summary(
        'a',
        'A',
        lastKind: 'text',
        preview: 'old',
        lastSortAt: now - 1000,
        earliestExpiresAt: now,
        earliestTtl: 3600,
      ),
    );
    await open(tester);
    expect(textOf(tester, 'chats.preview.a'), isEmpty);
    final base = h.chat.chatsCalls;
    await tester.pump();
    expect(h.chat.chatsCalls, base);
    h.chat.replaceRoom(summary('a', 'A'));
    await h.advance(tester, const Duration(seconds: 1));
    expect(h.chat.chatsCalls, base + 1);
    expect(textOf(tester, 'chats.preview.a'), 'Chat cleared');
  });

  // S6b 넓은 검정 6·7번: 한국어 링 설명은 디자인처럼 한 줄, 영어는 두 줄. 제목 줄 아래 8.
  testWidgets('chats_design_spacing', (tester) async {
    designRooms();
    await open(tester);
    final hint = tester.widget<Padding>(
      find
          .ancestor(of: _k('chats.ringHint'), matching: find.byType(Padding))
          .first,
    );
    expect(hint.padding, const EdgeInsets.fromLTRB(20, 20, 20, 24));
    expect(
      tester.getTopLeft(_k('chats.room.mia')).dy -
          tester.getBottomLeft(_k('chats.header')).dy,
      AppSpace.s8,
    );
  });
}
