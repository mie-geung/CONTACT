// 앱 테마(밝은 테마만, 다크 모드 없음).
//
// Material 3 를 쓰지만 장식은 모두 끈다: 눌렀을 때 퍼지는 물결(ripple) 없음,
// 그림자 없음, 색 입힌 표면(tint) 없음.
import 'package:flutter/material.dart';

import 'tokens.dart';

/// CONTACT 앱의 밝은 테마를 만든다.
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.ink,
    onPrimary: AppColors.onInk,
    secondary: AppColors.gray1,
    onSecondary: AppColors.onInk,
    error: AppColors.ink,
    onError: AppColors.onInk,
    surface: AppColors.bg,
    onSurface: AppColors.ink,
    surfaceTint: Colors.transparent,
    outline: AppColors.line,
    outlineVariant: AppColors.line,
    shadow: Colors.transparent,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: AppColors.bg,
    canvasColor: AppColors.bg,
    dividerColor: AppColors.line,
    // 장식 없음: 물결·눌림 색·떠 있는 색을 끈다.
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    textTheme: const TextTheme(
      displaySmall: AppText.display,
      headlineSmall: AppText.title,
      titleMedium: AppText.heading,
      bodyLarge: AppText.body,
      bodyMedium: AppText.body,
      bodySmall: AppText.sub,
      labelLarge: AppText.button,
      labelSmall: AppText.caption,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.line,
      thickness: 1,
      space: 1,
    ),
  );
}
