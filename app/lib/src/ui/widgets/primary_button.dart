// 강조 버튼: 알약 모양, 높이 54. 화면마다 하나만 쓴다.
import 'package:flutter/material.dart';

import '../tokens.dart';

/// 강조 버튼의 색 변형.
enum PrimaryButtonVariant {
  /// 흰 바탕 화면에서: 검정 버튼, 흰 글자.
  dark,

  /// 검정 바탕(사진 화면)에서: 흰 버튼, 검정 글자.
  light,
}

/// 화면 너비를 채우는 알약 모양 강조 버튼.
///
/// [onPressed] 가 null 이면 비활성(회색, 눌러도 아무 일 없음).
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = PrimaryButtonVariant.dark,
  });

  /// 버튼 글자(arb 에서 가져온 값).
  final String label;

  /// 눌렀을 때 할 일. null 이면 비활성.
  final VoidCallback? onPressed;

  /// 색 변형.
  final PrimaryButtonVariant variant;

  /// 지금 눌릴 수 있는지.
  bool get enabled => onPressed != null;

  /// 바탕색(비활성이면 회색).
  Color get backgroundColor {
    if (!enabled) {
      return variant == PrimaryButtonVariant.dark
          ? AppColors.gray2
          : AppColors.gray1;
    }
    return variant == PrimaryButtonVariant.dark ? AppColors.ink : AppColors.bg;
  }

  /// 글자색.
  Color get foregroundColor {
    if (!enabled) return AppColors.onInk;
    return variant == PrimaryButtonVariant.dark
        ? AppColors.onInk
        : AppColors.ink;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      child: SizedBox(
        width: double.infinity,
        height: AppShape.primaryButtonHeight,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: backgroundColor,
            shape: const StadiumBorder(),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onPressed,
              // 물결 없음(장식 없음).
              splashFactory: NoSplash.splashFactory,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.s24),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.button.copyWith(color: foregroundColor),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
