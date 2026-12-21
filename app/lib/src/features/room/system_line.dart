// 작은 한 줄(가운데 회색 글자). 대화방의 시각 구분 줄·"더 보낼 수 없음" 줄에 쓰고, 뒤 단계의 시간 바꾸기
// 요청 줄(S8)·캡처 알림 줄(S9b)도 이것을 다시 쓴다. 장식 없음(v2 "요청은 작은 한 줄").

import 'package:flutter/widgets.dart';

import '../../ui/tokens.dart';

class SystemLine extends StatelessWidget {
  const SystemLine(
    this.text, {
    super.key,
    this.style = AppText.caption,
    this.vertical = AppSpace.s16,
  });

  final String text;

  /// 글자 모양(기본: 시각·안내 회색 [AppText.caption]. 꼭 읽어야 할 안내는 [AppText.error]).
  final TextStyle style;

  /// 위아래 여백.
  final double vertical;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: vertical),
      child: Center(
        child: Text(text, textAlign: TextAlign.center, style: style),
      ),
    );
  }
}
