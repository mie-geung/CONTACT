// 디자인 값(색·글자·간격·모양). Figma v2 스크린샷 기준 (제안, docs/stages/S0.md 표).
//
// 규칙: 흰 바탕, 글자·강조는 #2C2C2C, 나머지는 회색만. 그림자·그라데이션·색 강조 없음.
// 화면 코드에서 색이나 숫자를 직접 쓰지 말고 여기 이름을 쓴다.
import 'package:flutter/widgets.dart';

/// 색.
abstract final class AppColors {
  /// 바탕.
  static const Color bg = Color(0xFFFFFFFF);

  /// 글자, 강조 버튼, 보낸 말풍선.
  static const Color ink = Color(0xFF2C2C2C);

  /// 보조 글자(설명).
  static const Color gray1 = Color(0xFF757575);

  /// 시각·흐린 글자·안내 한 줄.
  static const Color gray2 = Color(0xFFADADAD);

  /// 구분선, 링 바탕 원.
  static const Color line = Color(0xFFEDEDED);

  /// 받은 말풍선, 입력 칸, 작은 한 줄 알약, 칩.
  static const Color fill = Color(0xFFF4F4F4);

  /// 사진 보내기·보기 바탕.
  static const Color photoBg = Color(0xFF000000);

  /// 검정 위 글자.
  static const Color onInk = Color(0xFFFFFFFF);
}

/// 글자 모양. 글꼴은 테마에서 Inter 로 정한다.
abstract final class AppText {
  /// 시작 화면 "CONNECT" 로고 (제안: 표에 없어 스크린샷 비율로 정함).
  static const TextStyle logo = TextStyle(
    fontSize: 32,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    letterSpacing: -0.5,
  );

  /// "대화", "설정" 같은 큰 제목.
  static const TextStyle display = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
  );

  /// "어떤 이름으로 보일까요?" 같은 질문 제목.
  static const TextStyle title = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.3,
    color: AppColors.ink,
  );

  /// 이름 입력 칸 글자(화면 2, (제안): 스크린샷 비율로 정함 — 제목보다 가늘고 조금 작게).
  static const TextStyle input = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w400,
    color: AppColors.ink,
  );

  /// 방 머리 이름, 시트 제목.
  static const TextStyle heading = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    color: AppColors.ink,
  );

  /// 말풍선, 목록.
  static const TextStyle body = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.ink,
  );

  /// 목록의 이름(본문 크기, 더 굵게).
  static const TextStyle bodyStrong = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: AppColors.ink,
  );

  /// 미리보기, 설명.
  static const TextStyle sub = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.gray1,
  );

  /// 시각, 안내 한 줄, 링 설명.
  static const TextStyle caption = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: AppColors.gray2,
  );

  /// 오류 한 줄(등록 실패·지우기 실패). 작은 크기지만 흰 바탕에서 읽히도록 [AppColors.gray1]
  /// (대비 약 4.6:1, WCAG 4.5:1 이상). (제안) caption(#ADADAD, 약 2.3:1)은 꼭 읽어야 할 오류에
  /// 너무 흐려서 디자인 회색 중 진한 쪽을 쓴다.
  static const TextStyle error = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: AppColors.gray1,
  );

  /// 버튼 글자.
  static const TextStyle button = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: AppColors.ink,
  );
}

/// 간격. 이 값들만 쓴다.
abstract final class AppSpace {
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s48 = 48;

  /// 쓸 수 있는 간격 전체(테스트·확인용).
  static const List<double> all = [s4, s8, s12, s16, s20, s24, s32, s48];

  /// 화면 좌우 여백.
  static const double screenH = s24;
}

/// 크기와 둥글기.
abstract final class AppShape {
  /// 강조 버튼 높이(화면당 하나).
  static const double primaryButtonHeight = 54;

  /// 강조 버튼 둥글기(높이의 절반 = 알약 모양).
  static const double primaryButtonRadius = 27;

  /// 말풍선 둥글기.
  static const double bubbleRadius = 18;

  /// 말풍선 안쪽 여백(좌우 15, 위아래 10.5 — 한 줄 말풍선 높이 약 42). 디자인을 잰 값(S6b 넓은 검정 7번).
  static const EdgeInsets bubblePadding = EdgeInsets.symmetric(
    horizontal: 15,
    vertical: 10.5,
  );

  /// 입력 칸 높이·둥글기.
  static const double inputHeight = 40;
  static const double inputRadius = 20;

  /// 보내기 버튼(원) 지름.
  static const double sendButtonSize = 36;

  /// 보내기 원 안 위 화살표 크기(S6b).
  static const double sendIconSize = 18;

  /// 누르기 쉬운 최소 크기(보내기 원·뒤로·길게 누르기 메뉴 높이).
  static const double minTap = 48;

  /// 말풍선 최대 너비 = 화면 너비 × 이 비율(S6b).
  static const double bubbleMaxWidthFactor = 0.75;

  /// 남은 시간 링 지름·선 굵기.
  static const double ringSize = 16;

  /// 대화방 머리의 남은 시간 링 지름(디자인을 잰 값 약 20, S6b 넓은 검정 7번).
  static const double headerRingSize = 20;
  static const double ringStroke = 1.5;

  /// 아래에서 올라오는 시트의 위쪽 둥글기.
  static const double sheetTopRadius = 24;
}
