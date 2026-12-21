// 디자인 값이 S0 명세 표와 같은지 확인한다(누가 실수로 바꾸면 여기서 잡힌다).
import 'package:contact/src/ui/theme.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('색 값이 표와 같다', () {
    expect(AppColors.bg, const Color(0xFFFFFFFF));
    expect(AppColors.ink, const Color(0xFF2C2C2C));
    expect(AppColors.gray1, const Color(0xFF757575));
    expect(AppColors.gray2, const Color(0xFFADADAD));
    expect(AppColors.line, const Color(0xFFEDEDED));
    expect(AppColors.fill, const Color(0xFFF4F4F4));
    expect(AppColors.photoBg, const Color(0xFF000000));
    expect(AppColors.onInk, const Color(0xFFFFFFFF));
  });

  test('글자 크기·굵기가 표와 같다', () {
    void check(TextStyle s, double size, FontWeight w) {
      expect(s.fontSize, size);
      expect(s.fontWeight, w);
    }

    check(AppText.display, 28, FontWeight.w700);
    check(AppText.title, 24, FontWeight.w700);
    expect(AppText.title.height, 1.3);
    check(AppText.heading, 17, FontWeight.w600);
    check(AppText.body, 15, FontWeight.w400);
    check(AppText.bodyStrong, 15, FontWeight.w600);
    check(AppText.sub, 13, FontWeight.w400);
    check(AppText.caption, 11, FontWeight.w400);
    check(AppText.button, 15, FontWeight.w600);
  });

  test('간격·모양 값이 표와 같다', () {
    expect(AppSpace.all, [4, 8, 12, 16, 20, 24, 32, 48]);
    expect(AppSpace.screenH, 24);
    expect(AppShape.primaryButtonHeight, 54);
    expect(AppShape.primaryButtonRadius, 27);
    expect(AppShape.bubbleRadius, 18);
    expect(
      AppShape.bubblePadding,
      // S6b 넓은 검정 7번: 디자인을 잰 값으로 바꿈(좌우 15, 위아래 10.5).
      const EdgeInsets.symmetric(horizontal: 15, vertical: 10.5),
    );
    expect(AppShape.inputHeight, 40);
    expect(AppShape.inputRadius, 20);
    expect(AppShape.sendButtonSize, 36);
    expect(AppShape.sendIconSize, 18);
    expect(AppShape.minTap, 48);
    expect(AppShape.bubbleMaxWidthFactor, 0.75);
    expect(AppShape.ringSize, 16);
    expect(AppShape.headerRingSize, 20);
    expect(AppShape.ringStroke, 1.5);
    expect(AppShape.sheetTopRadius, 24);
  });

  test('테마: 밝은 테마, Inter, 흰 바탕, 물결 없음', () {
    final theme = buildAppTheme();
    expect(theme.useMaterial3, isTrue);
    expect(theme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, AppColors.bg);
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter');
    expect(theme.splashFactory, NoSplash.splashFactory);
    expect(theme.colorScheme.primary, AppColors.ink);
  });
}
