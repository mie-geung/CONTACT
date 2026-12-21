// 글자만 있는 버튼("초대 링크 보내기", "나중에"). 테두리·바탕·물결 없음.
import 'package:flutter/material.dart';

import '../tokens.dart';

/// 장식 없는 글자 버튼. [onPressed] 가 null 이면 흐린 글자로 비활성.
class TextButtonPlain extends StatelessWidget {
  const TextButtonPlain({
    super.key,
    required this.label,
    required this.onPressed,
  });

  /// 버튼 글자(arb 에서 가져온 값).
  final String label;

  /// 눌렀을 때 할 일. null 이면 비활성.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ConstrainedBox(
          // 손가락으로 누르기 쉬운 최소 크기 48×48(Android 권장 48dp, iOS 44pt 이상 모두 충족).
          // 누르는 영역만 넓어지고 글자 모양은 그대로다.
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            widthFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
              child: Text(
                label,
                style: AppText.button.copyWith(
                  color: enabled ? AppColors.ink : AppColors.gray2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
