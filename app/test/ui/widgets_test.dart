// 공통 위젯(강조 버튼, 글자 버튼, 남은 시간 링) 확인.
import 'dart:math' as math;

import 'package:contact/src/ui/theme.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:contact/src/ui/widgets/primary_button.dart';
import 'package:contact/src/ui/widgets/remaining_ring.dart';
import 'package:contact/src/ui/widgets/text_button_plain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  theme: buildAppTheme(),
  home: Scaffold(
    body: Center(
      child: Padding(padding: const EdgeInsets.all(24), child: child),
    ),
  ),
);

/// 그리기 호출을 기록하는 가짜 캔버스(골든 이미지 없이 페인터 값을 확인).
class _RecordingCanvas implements Canvas {
  final circles = <({Offset c, double r, Paint p})>[];
  final arcs = <({Rect rect, double start, double sweep, Paint p})>[];

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      circles.add((c: c, r: radius, p: paint));

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) => arcs.add((rect: rect, start: startAngle, sweep: sweepAngle, p: paint));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  group('PrimaryButton', () {
    testWidgets('누르면 onPressed 가 한 번 불린다, 높이 54', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(PrimaryButton(label: 'Go', onPressed: () => taps++)),
      );
      await tester.tap(find.text('Go'));
      await tester.pump();
      expect(taps, 1);
      expect(tester.getSize(find.byType(PrimaryButton)).height, 54);

      final button = tester.widget<PrimaryButton>(find.byType(PrimaryButton));
      expect(button.backgroundColor, AppColors.ink);
      expect(button.foregroundColor, AppColors.onInk);
    });

    testWidgets('비활성이면 눌러도 아무 일 없고 회색', (tester) async {
      await tester.pumpWidget(
        _host(const PrimaryButton(label: 'Go', onPressed: null)),
      );
      await tester.tap(find.text('Go'), warnIfMissed: false);
      await tester.pump();
      final button = tester.widget<PrimaryButton>(find.byType(PrimaryButton));
      expect(button.enabled, isFalse);
      expect(button.backgroundColor, AppColors.gray2);
      expect(
        tester.getSemantics(find.byType(PrimaryButton)),
        isSemantics(isButton: true, isEnabled: false),
      );
    });

    testWidgets('흰 변형: 흰 바탕 검정 글자', (tester) async {
      await tester.pumpWidget(
        _host(
          PrimaryButton(
            label: 'Send',
            onPressed: () {},
            variant: PrimaryButtonVariant.light,
          ),
        ),
      );
      final button = tester.widget<PrimaryButton>(find.byType(PrimaryButton));
      expect(button.backgroundColor, AppColors.bg);
      expect(button.foregroundColor, AppColors.ink);
      final text = tester.widget<Text>(find.text('Send'));
      expect(text.style?.color, AppColors.ink);
    });
  });

  group('TextButtonPlain', () {
    testWidgets('누르면 불리고, 비활성이면 안 불린다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(TextButtonPlain(label: 'Later', onPressed: () => taps++)),
      );
      await tester.tap(find.text('Later'));
      expect(taps, 1);
      expect(
        tester.widget<Text>(find.text('Later')).style?.color,
        AppColors.ink,
      );

      await tester.pumpWidget(
        _host(const TextButtonPlain(label: 'Later', onPressed: null)),
      );
      await tester.tap(find.text('Later'), warnIfMissed: false);
      expect(taps, 1);
      expect(
        tester.widget<Text>(find.text('Later')).style?.color,
        AppColors.gray2,
      );
    });

    testWidgets('누르는 영역이 48×48 이상(Android·iOS 접근성 지침)', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(TextButtonPlain(label: 'OK', onPressed: () {})),
      );
      final size = tester.getSize(find.byType(TextButtonPlain));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      handle.dispose();
    });
  });

  group('RemainingRing', () {
    _RecordingCanvas paintRing(double fraction) {
      final canvas = _RecordingCanvas();
      RemainingRingPainter(
        fraction: fraction,
      ).paint(canvas, const Size.square(16));
      return canvas;
    }

    test('0: 바탕 원만 그리고 선은 없다', () {
      final c = paintRing(0);
      expect(c.circles, hasLength(1));
      expect(c.circles.single.p.color, isSameColorAs(AppColors.line));
      expect(c.circles.single.p.strokeWidth, 1.5);
      expect(c.circles.single.r, (16 - 1.5) / 2);
      expect(c.arcs, isEmpty);
    });

    test('0.5: 12시부터 반 바퀴', () {
      final c = paintRing(0.5);
      expect(c.circles, hasLength(1));
      expect(c.arcs, hasLength(1));
      final arc = c.arcs.single;
      expect(arc.start, -math.pi / 2);
      expect(arc.sweep, closeTo(math.pi, 1e-9));
      expect(arc.p.color, isSameColorAs(AppColors.ink));
      expect(arc.p.strokeWidth, 1.5);
      expect(arc.p.style, PaintingStyle.stroke);
    });

    test('1: 한 바퀴 전체', () {
      final c = paintRing(1);
      expect(c.arcs.single.sweep, closeTo(2 * math.pi, 1e-9));
    });

    test('범위 밖·숫자 아님은 잘라 쓴다', () {
      expect(RemainingRingPainter(fraction: -1).fraction, 0);
      expect(RemainingRingPainter(fraction: 2).fraction, 1);
      expect(RemainingRingPainter(fraction: double.nan).fraction, 0);
    });

    test('값이 바뀔 때만 다시 그린다', () {
      final a = RemainingRingPainter(fraction: 0.5);
      expect(a.shouldRepaint(RemainingRingPainter(fraction: 0.5)), isFalse);
      expect(a.shouldRepaint(RemainingRingPainter(fraction: 0.4)), isTrue);
    });

    testWidgets('위젯 크기는 지름 16', (tester) async {
      await tester.pumpWidget(_host(const RemainingRing(fraction: 0.3)));
      expect(tester.getSize(find.byType(RemainingRing)), const Size(16, 16));
      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(RemainingRing),
          matching: find.byType(CustomPaint),
        ),
      );
      expect((paint.painter! as RemainingRingPainter).fraction, 0.3);
    });
  });
}
