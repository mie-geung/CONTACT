// (제안) 상대 메뉴(S11a): 방 머리 이름을 누르면 아래에서 올라오는 시트. 디자인에 없다.
// 흰 바탕·위 모서리 둥긂·장식 없음, 줄: "안전 번호" · "차단" · "신고"(S11b — 신고 메일 주소가 빌드에 있을 때만).
// 차단은 확인 대화상자를 거친다. 차단하면 방을 닫고 대화 목록으로 간다(방이 목록에서 숨음).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart' show showNoticeLine;
import '../settings/delete_all.dart' show confirmPlain;
import '../pairing/pairing_scope.dart';
import '../settings/settings_scope.dart';
import 'report_screen.dart';
import 'safety_number_screen.dart';
import 'safety_service.dart';

enum _MenuPick { safetyNumber, block, report }

/// 방 [roomId] 의 상대 메뉴를 연다. 설정 기능이 없으면(시험) 아무것도 안 함.
Future<void> showContactMenu(BuildContext context, String roomId) async {
  final scope = SettingsScope.maybeOf(context);
  if (scope == null) return;
  final safety = scope.safety;
  final PeerInfo? found;
  try {
    found = await safety.peer(roomId);
  } catch (_) {
    return;
  }
  if (found == null || !context.mounted) return;
  final peer = found;
  final l10n = AppLocalizations.of(context);
  // 신고(S11b): 메일 주소가 있고 대화 기능이 있을 때만.
  final email = scope.supportEmail;
  final chat = Provider.of<PairingScope?>(context, listen: false)?.chat;
  final canReport = email != null && chat != null;
  final pick = await showModalBottomSheet<_MenuPick>(
    context: context,
    backgroundColor: AppColors.bg,
    elevation: 0,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppShape.sheetTopRadius),
      ),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _item(
              ctx,
              key: 'contactMenu.safetyNumber',
              label: l10n.contactMenuSafetyNumber,
              pick: _MenuPick.safetyNumber,
            ),
            _item(
              ctx,
              key: 'contactMenu.block',
              label: l10n.contactMenuBlock,
              pick: _MenuPick.block,
            ),
            if (canReport)
              _item(
                ctx,
                key: 'contactMenu.report',
                label: l10n.contactMenuReport,
                pick: _MenuPick.report,
              ),
          ],
        ),
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case _MenuPick.safetyNumber:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SafetyNumberScreen(
            safety: safety,
            roomId: roomId,
            peerName: peer.name,
          ),
        ),
      );
    case _MenuPick.block:
      final yes = await confirmPlain(
        context,
        title: l10n.blockTitle(peer.name),
        body: l10n.blockBody,
        confirm: l10n.contactMenuBlock,
        keyPrefix: 'block',
      );
      if (!yes || !context.mounted) return;
      final ok = await safety.block(roomId);
      if (!context.mounted) return;
      if (!ok) {
        showNoticeLine(context, l10n.saveFailedLine);
        return;
      }
      Navigator.of(context).popUntil((r) => r.isFirst);
    case _MenuPick.report:
      if (email == null || chat == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReportScreen(
            roomId: roomId,
            chat: chat,
            supportEmail: email,
            links: scope.links,
          ),
        ),
      );
  }
}

Widget _item(
  BuildContext ctx, {
  required String key,
  required String label,
  required _MenuPick pick,
}) {
  return Semantics(
    button: true,
    child: GestureDetector(
      key: Key(key),
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(ctx).pop(pick),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(label, style: AppText.body),
          ),
        ),
      ),
    ),
  );
}

/// 방 머리 이름을 감싸 누르면 상대 메뉴를 연다(설정 기능이 없으면 그대로 둠).
class ContactMenuTarget extends StatelessWidget {
  const ContactMenuTarget({
    super.key,
    required this.roomId,
    required this.child,
  });

  final String roomId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (SettingsScope.maybeOf(context) == null) return child;
    final l10n = AppLocalizations.of(context);
    return Semantics(
      button: true,
      onTapHint: l10n.contactMenuHint,
      child: GestureDetector(
        key: const Key('room.contactMenu'),
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(showContactMenu(context, roomId)),
        child: child,
      ),
    );
  }
}
