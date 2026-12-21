// 내 QR 그리기(화면 4). 디자인: 흰 바탕, #2C2C2C 둥근 점, 세 모서리의 "둥근 모서리 사각 눈".
// qr_flutter 4.1 에는 둥근 눈 모양이 없어 `qr` 패키지의 행렬로 직접 그린다(암호 아님).
// 오류 정정 M, 주변 여백(quiet zone) 4칸. 접근성 이름표는 부르는 쪽이 준다.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

import '../../ui/tokens.dart';

/// QR 행렬(어두운 칸 = true). 오류 정정 M.
class QrMatrix {
  QrMatrix._(this.size, this._dark);

  factory QrMatrix.of(String text) {
    final code = QrCode.fromData(
      data: text,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final img = QrImage(code);
    final n = img.moduleCount;
    return QrMatrix._(n, [
      for (var r = 0; r < n; r++)
        for (var c = 0; c < n; c++) img.isDark(r, c),
    ]);
  }

  /// 한 변의 칸 수(여백 제외).
  final int size;
  final List<bool> _dark;

  bool isDark(int row, int col) => _dark[row * size + col];

  /// 위치 찾기 무늬(눈, 7×7) 안인지.
  bool inEye(int row, int col) {
    bool box(int r0, int c0) =>
        row >= r0 && row < r0 + 7 && col >= c0 && col < c0 + 7;
    return box(0, 0) || box(0, size - 7) || box(size - 7, 0);
  }
}

/// 주변 여백 칸 수.
const int qrQuietZone = 4;

class QrView extends StatelessWidget {
  const QrView({super.key, required this.text, this.size = 180});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: QrPainter(QrMatrix.of(text))),
    );
  }
}

/// 둥근 점·둥근 눈으로 그린다.
class QrPainter extends CustomPainter {
  QrPainter(this.matrix);

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final total = matrix.size + qrQuietZone * 2;
    final cell = math.min(size.width, size.height) / total;
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.bg);
    final ink = Paint()
      ..color = AppColors.ink
      ..isAntiAlias = true;
    Offset at(int r, int c) =>
        Offset((c + qrQuietZone) * cell, (r + qrQuietZone) * cell);
    // 점.
    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (!matrix.isDark(r, c) || matrix.inEye(r, c)) continue;
        canvas.drawCircle(
          at(r, c) + Offset(cell / 2, cell / 2),
          cell * 0.42,
          ink,
        );
      }
    }
    // 눈: 바깥 7×7 둥근 테두리(굵기 1칸) + 안쪽 3×3 둥근 사각.
    final n = matrix.size;
    for (final (r, c) in [(0, 0), (0, n - 7), (n - 7, 0)]) {
      final o = at(r, c);
      final outer = RRect.fromRectAndRadius(
        Rect.fromLTWH(o.dx + cell / 2, o.dy + cell / 2, cell * 6, cell * 6),
        Radius.circular(cell * 1.8),
      );
      canvas.drawRRect(
        outer,
        Paint()
          ..color = AppColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = cell
          ..isAntiAlias = true,
      );
      final inner = RRect.fromRectAndRadius(
        Rect.fromLTWH(o.dx + cell * 2, o.dy + cell * 2, cell * 3, cell * 3),
        Radius.circular(cell * 0.9),
      );
      canvas.drawRRect(inner, ink);
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => !identical(old.matrix, matrix);
}
