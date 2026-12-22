// (제안) 설정 "알림 · 내용 숨김"을 누르면 여는 안내(S11a). 디자인에는 행만 있다.
// 알림은 언제나 이름·내용 없이 "새 메시지"로만 온다(PLAN 2.8)는 것과, 켜고 끄기는 휴대폰 설정에서 한다는 것을
// 글로 알린다. S11b: 아래 강조 버튼 "설정 열기"로 휴대폰 설정의 이 앱 알림 화면을 바로 연다(알림 채널 `openSettings`).
// 열지 못하면 작은 한 줄. 알림 기능이 없으면(시험) 버튼을 숨긴다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart' show showNoticeLine;
import '../../ui/widgets/primary_button.dart';
import 'info_page.dart';
import 'settings_scope.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  Future<void> _open(BuildContext context, Future<bool> Function() open) async {
    final l10n = AppLocalizations.of(context);
    bool ok;
    try {
      ok = await open();
    } catch (_) {
      ok = false;
    }
    if (!ok && context.mounted) {
      showNoticeLine(context, l10n.notificationsOpenFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final open = SettingsScope.maybeOf(context)?.openNotificationSettings;
    return InfoPage(
      keyPrefix: 'notifications',
      title: l10n.settingsNotifications,
      paragraphs: [l10n.notificationsNoContent, l10n.notificationsOsSettings],
      bottom: open == null
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s12,
                AppSpace.screenH,
                AppSpace.s24,
              ),
              child: PrimaryButton(
                key: const Key('notifications.openSettings'),
                label: l10n.notificationsOpenSettings,
                onPressed: () => unawaited(_open(context, open)),
              ),
            ),
    );
  }
}
