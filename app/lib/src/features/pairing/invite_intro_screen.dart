// 초대 흐름 I2: 초대 링크로 처음 켰을 때의 이름 화면. 디자인 `contact-invite-flow-english`·
// `contact-초대흐름-한국어` 두 번째. S4 이름 화면을 그대로 쓰고 칩·부제·버튼 글자만 바꾼다.
// "다음"을 누르면 S4 등록 흐름 그대로(같은 AppController) → 등록이 끝나면 I3 확인이 열린다.
// 이미 등록돼 있으면 이 화면은 나오지 않는다(AppRoot 가 바로 I3).

import 'package:flutter/widgets.dart';

import '../../app_state.dart';
import '../onboarding/name_screen.dart';

class InviteIntroScreen extends StatelessWidget {
  const InviteIntroScreen({
    super.key,
    required this.inviterName,
    this.prefill,
    required this.busy,
    this.error = RegisterError.none,
    required this.onSubmit,
  });

  final String inviterName;
  final String? prefill;
  final bool busy;
  final RegisterError error;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context) => NameScreen(
    inviterName: inviterName,
    prefill: prefill,
    busy: busy,
    error: error,
    onSubmit: onSubmit,
  );
}
