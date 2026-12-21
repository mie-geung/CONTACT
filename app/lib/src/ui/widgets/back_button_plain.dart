// 뒤로 가기 버튼: 가는 "<" 하나(디자인 화면 4·I4). 테두리·바탕·물결 없음. 누르는 영역 48×48.
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../tokens.dart';

class BackButtonPlain extends StatelessWidget {
  const BackButtonPlain({super.key, this.onPressed});

  /// 눌렀을 때. null 이면 Navigator.maybePop.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AppLocalizations.of(context).back,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed ?? () => Navigator.of(context).maybePop(),
        child: const SizedBox.square(
          dimension: 48,
          child: Center(
            child: Icon(
              Icons.arrow_back_ios_new,
              size: 20,
              color: AppColors.ink,
            ),
          ),
        ),
      ),
    );
  }
}

/// 작은 한 줄 알림(쓸 수 없는 링크 등, "요청은 작은 한 줄"). 화면 아래 회색 알약에 글자 한 줄.
void showNoticeLine(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(
    SnackBar(
      key: const Key('notice.line'),
      content: Text(
        text,
        textAlign: TextAlign.center,
        style: AppText.sub.copyWith(color: AppColors.ink),
      ),
      backgroundColor: AppColors.fill,
      elevation: 0,
      behavior: SnackBarBehavior.floating,
      shape: const StadiumBorder(),
      duration: const Duration(seconds: 3),
    ),
  );
}
