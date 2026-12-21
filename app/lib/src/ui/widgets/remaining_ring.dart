// 남은 시간 링: 가장 먼저 사라질 메시지까지 남은 시간을 작은 원으로 보여 준다.
// 연한 회색 바탕 원 위에, 남은 비율만큼 12시 방향부터 시계 방향으로 진한 선을 그린다.
// 화면 읽기(S6b): [RemainingRing.semanticsValue] 가 있으면 이름표와 남은 시간 글자를 읽어 주고, 없으면
// (살아 있는 메시지가 없음) 읽지 않는다.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../tokens.dart';

/// 남은 시간 링(지름 16, 선 1.5).
class RemainingRing extends StatelessWidget {
  const RemainingRing({
    super.key,
    required this.fraction,
    this.size = AppShape.ringSize,
    this.semanticsLabel,
    this.semanticsValue,
    this.onDark = false,
  });

  /// 남은 비율. 0(다 지남) ~ 1(가득). 범위 밖·숫자 아님은 잘라서 쓴다.
  final double fraction;

  /// 지름.
  final double size;

  /// 화면 읽기 이름표(예: "Time left until the next message disappears").
  final String? semanticsLabel;

  /// 화면 읽기 값(남은 시간 글자, 예: "3시간"). null 이면 링을 읽지 않는다.
  final String? semanticsValue;

  /// 검정 바탕(사진 보기, S7) 위: 흰 선과 어두운 회색 바탕 원.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final ring = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: RemainingRingPainter(fraction: fraction, onDark: onDark),
      ),
    );
    final value = semanticsValue;
    if (value == null) return ExcludeSemantics(child: ring);
    // 1분마다 값이 바뀌어도 읽기를 강요하지 않는다(liveRegion 없음).
    return Semantics(
      container: true,
      label: semanticsLabel,
      value: value,
      child: ring,
    );
  }
}

/// 링을 그리는 화가. 테스트에서 값을 확인할 수 있게 공개한다.
class RemainingRingPainter extends CustomPainter {
  RemainingRingPainter({required double fraction, this.onDark = false})
    : fraction = _clamp(fraction);

  /// 검정 바탕 위 색(S7 사진 보기).
  final bool onDark;

  /// 검정 바탕일 때 바탕 원 색(진한 회색)·선 색(흰색).
  static const Color trackColorOnDark = AppColors.gray1;
  static const Color valueColorOnDark = AppColors.onInk;

  /// 0~1 로 잘린 남은 비율.
  final double fraction;

  /// 선 굵기.
  static const double strokeWidth = AppShape.ringStroke;

  /// 바탕 원 색.
  static const Color trackColor = AppColors.line;

  /// 남은 시간 선 색.
  static const Color valueColor = AppColors.ink;

  /// 12시 방향(그리기 시작 각도).
  static const double startAngle = -math.pi / 2;

  /// 남은 선이 그리는 각도(라디안). 가득이면 한 바퀴(2π).
  double get sweepAngle => 2 * math.pi * fraction;

  static double _clamp(double v) {
    if (v.isNaN) return 0;
    return v.clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    // 선이 밖으로 잘리지 않게 굵기 절반만큼 안쪽에 그린다.
    final radius = (size.shortestSide - strokeWidth) / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = onDark ? trackColorOnDark : trackColor
      ..isAntiAlias = true;
    canvas.drawCircle(center, radius, track);

    if (fraction <= 0) return;
    final value = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt
      ..color = onDark ? valueColorOnDark : valueColor
      ..isAntiAlias = true;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(rect, startAngle, sweepAngle, false, value);
  }

  @override
  bool shouldRepaint(RemainingRingPainter oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.onDark != onDark;
}
