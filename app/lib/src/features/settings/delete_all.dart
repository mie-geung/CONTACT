// (제안) 설정 "모두 지우기"(S11a): 확인 대화상자 → 쌓인 화면을 모두 닫고 → AppController.deleteEverything.
//
// 지우는 동안 앱은 시작 화면(화면 1)을 보이고, 끝나면 이름 화면(첫 실행)으로 간다. 서버에 닿지 못해도 기기 안은
// 지운다(docs/stages/S11.md). 대화상자 모양은 시작 실패 화면의 "처음부터 다시"와 같다(흰 바탕, 글자 버튼 둘).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/text_button_plain.dart';
import 'settings_scope.dart';

/// 장식 없는 확인 대화상자(취소 / [confirm]). 고르면 true.
Future<bool> confirmPlain(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
  String keyPrefix = 'confirm',
}) async {
  final l10n = AppLocalizations.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      title: Text(title, style: AppText.heading),
      content: Text(body, style: AppText.sub),
      actions: [
        TextButtonPlain(
          key: Key('$keyPrefix.cancel'),
          label: l10n.cancel,
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
        TextButtonPlain(
          key: Key('$keyPrefix.ok'),
          label: confirm,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
    ),
  );
  return yes == true;
}

/// 확인을 받고 모두 지운다.
Future<void> confirmDeleteEverything(
  BuildContext context,
  SettingsScope scope,
) async {
  final l10n = AppLocalizations.of(context);
  final yes = await confirmPlain(
    context,
    title: l10n.deleteAllTitle,
    body: l10n.deleteAllBody,
    confirm: l10n.deleteAllConfirm,
    keyPrefix: 'deleteAll',
  );
  if (!yes || !context.mounted) return;
  // 설정·방 등 쌓인 화면을 먼저 닫는다(첫 화면이 시작 화면 → 이름 화면으로 바뀜).
  Navigator.of(context).popUntil((r) => r.isFirst);
  unawaited(scope.deleteEverything());
}
