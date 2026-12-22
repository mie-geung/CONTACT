// 받은 캡처 알림 한 줄(S9b, 디자인 `contact-v2-3` 셋째 화면): 대화 목록 사이 가운데에 작은 회색 카메라 아이콘과
// "○○님이 화면을 캡처했어요". 누르기·길게 누르기 없음, 장식 없음(v2 "요청은 작은 한 줄").
// 이 줄도 메시지처럼 방 시간 뒤 사라진다(화면 거름·만료 sweep — 내용 없는 표시 줄 행).

import 'package:flutter/material.dart';

import '../../ui/tokens.dart';

class ScreenshotLine extends StatelessWidget {
  const ScreenshotLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 아이콘은 글과 같은 뜻이라 읽기 도구에는 글만 읽힌다.
            const ExcludeSemantics(
              child: Icon(
                Icons.photo_camera_outlined,
                size: 12,
                color: AppColors.gray2,
              ),
            ),
            const SizedBox(width: AppSpace.s4),
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: AppText.caption,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
