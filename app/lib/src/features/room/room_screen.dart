// 방 화면 I4 (최소, S5). 디자인 `contact-invite-flow-english`·`contact-초대흐름-한국어` 네 번째.
//
// 머리: 뒤로, 가운데 상대 이름 + 작은 회색 "24시간 뒤 사라져요"(방 시간 1시간·24시간·7일), 오른쪽 빈 링.
// 메시지가 없을 때 가운데 두 줄: "○○님과 연결됐어요" + 회색 "이 대화의 메시지는 24시간 뒤 사라져요."
// 이 두 줄은 빈 방 표시이고 저장하지 않는다(PROTOCOL 8장 hello). 입력 칸·+·보내기는 S6.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/remaining_ring.dart';
import '../pairing/pairing_scope.dart';
import '../pairing/pairing_service.dart';

/// 방 시간(초) → arb select 값.
String ttlKey(int ttl) => switch (ttl) {
  3600 => 'hour',
  604800 => 'week',
  _ => 'day',
};

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.roomId});

  final String roomId;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  RoomSummary? _room;
  StreamSubscription<RoomChange>? _sub;

  @override
  void initState() {
    super.initState();
    final backend = PairingScope.of(context).backend;
    _sub = backend.changes.listen((c) {
      if (c.roomId == widget.roomId) unawaited(_load());
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await PairingScope.of(context).backend.room(widget.roomId);
      if (mounted) setState(() => _room = r);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final room = _room;
    final key = room == null ? 'day' : ttlKey(room.ttl);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
              child: Row(
                children: [
                  const BackButtonPlain(),
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          room?.name ?? '',
                          key: const Key('room.name'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.heading,
                        ),
                        Text(
                          l10n.roomDisappears(key),
                          key: const Key('room.ttl'),
                          style: AppText.caption,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox.square(
                    dimension: 48,
                    child: Center(child: RemainingRing(fraction: 0)),
                  ),
                ],
              ),
            ),
            Container(height: 1, color: AppColors.line),
            Expanded(
              child: room == null
                  ? const SizedBox.shrink()
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.screenH,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              l10n.roomConnected(room.name),
                              key: const Key('room.connected'),
                              textAlign: TextAlign.center,
                              style: AppText.body.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: AppSpace.s4),
                            Text(
                              l10n.roomEmptyBody(key),
                              key: const Key('room.emptyBody'),
                              textAlign: TextAlign.center,
                              style: AppText.caption,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
