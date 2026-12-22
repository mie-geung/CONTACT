// (제안) 설정 "CONTACT 사용법"(S11a). 디자인에는 행만 있다. 짧은 다섯 문단:
// 친구 연결 → 사라지는 시간(바꾸려면 상대 수락) → 안 읽은 메시지도 사라짐(확정) → 계정 없음·분실하면 친구 목록도
// 사라짐(확정) → 다른 기기 카메라로 찍는 것은 막을 수 없음(S9a 안내 문구).

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'info_page.dart';

class HowToScreen extends StatelessWidget {
  const HowToScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return InfoPage(
      keyPrefix: 'howTo',
      title: l10n.settingsHowTo,
      paragraphs: [
        l10n.howToConnect,
        l10n.howToTimer,
        l10n.howToUnread,
        l10n.howToNoAccount,
        l10n.captureCameraNotice,
      ],
    );
  }
}
