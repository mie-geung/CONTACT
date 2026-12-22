// (제안) 설정 "알림 · 내용 숨김"을 누르면 여는 안내(S11a). 디자인에는 행만 있다.
// 알림은 언제나 이름·내용 없이 "새 메시지"로만 온다(PLAN 2.8)는 것과, 켜고 끄기는 휴대폰 설정에서 한다는 것만
// 글로 알린다. OS 알림 설정을 바로 여는 버튼은 S11b(네이티브 채널 메서드가 필요).

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'info_page.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return InfoPage(
      keyPrefix: 'notifications',
      title: l10n.settingsNotifications,
      paragraphs: [l10n.notificationsNoContent, l10n.notificationsOsSettings],
    );
  }
}
