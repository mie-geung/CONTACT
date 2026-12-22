// 친구 연결 화면들이 함께 쓰는 것(백엔드·플러그인)과 화면 이동.
//
// 준비가 끝난 뒤(대화 목록) AppRoot 가 Provider 로 넣는다. 화면 테스트는 가짜 백엔드·플러그인을 넣는다.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../photo/photo_service.dart';
import '../room/chat_service.dart';
import '../room/room_screen.dart';
import 'connect_confirm_screen.dart';
import 'link_router.dart';
import 'pairing_service.dart';
import 'plugins.dart';

class PairingScope {
  const PairingScope({required this.backend, required this.plugins});

  final PairingBackend backend;
  final PairingPlugins plugins;

  /// 대화 주고받기(S6a, 대화 화면 S6b 가 씀). 가짜 백엔드면 null 일 수 있다.
  ChatService? get chat => backend.chat;

  /// 사진 보내기·열기(S7). 가짜 백엔드면 null — 방 화면이 + 버튼을 숨긴다.
  PhotoService? get photos => backend.photos;

  static PairingScope of(BuildContext context) =>
      Provider.of<PairingScope>(context, listen: false);
}

/// 방으로 간다. [replace] 면 지금 화면을 방으로 바꾼다(찍기·확인 화면 뒤로 돌아가지 않게).
Future<void> openRoom(
  BuildContext context,
  String roomId, {
  bool replace = false,
}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => RoomScreen(roomId: roomId),
  );
  final nav = Navigator.of(context);
  return replace ? nav.pushReplacement(route) : nav.push(route);
}

/// 앱 링크로 들어온 카드를 연다(대화 목록 위에서). 링크로 온 카드는 종류와 상관없이 I3 확인을 거친다.
/// 판정 순서는 찍기와 같다: 쓸 수 없음 → 내 코드 → 이미 친구(방으로) → 새 연결(확인).
Future<void> openPendingLink(BuildContext context, PendingLink link) async {
  final l10n = AppLocalizations.of(context);
  final scope = PairingScope.of(context);
  if (link.card == null) {
    showNoticeLine(context, l10n.codeInvalid);
    return;
  }
  final CardCheck c;
  try {
    c = await scope.backend.check(link.text);
  } catch (_) {
    if (context.mounted) showNoticeLine(context, l10n.codeInvalid);
    return;
  }
  if (!context.mounted) return;
  switch (c) {
    case CardInvalid():
      showNoticeLine(context, l10n.codeInvalid);
    case CardOwn():
      showNoticeLine(context, l10n.codeOwn);
    case CardBlockedFriend():
      showNoticeLine(context, l10n.codeBlocked);
    case CardKnownFriend(:final roomId):
      await openRoom(context, roomId);
    case CardFresh(:final card):
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConnectConfirmScreen(card: card),
        ),
      );
  }
}
