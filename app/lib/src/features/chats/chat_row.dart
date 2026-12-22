// 대화 목록 한 줄(디자인 화면 3): 왼쪽 위 이름, 아래 미리보기. 오른쪽 위 시각, 아래 남은 시간 링.
// 사라진 대화(살아 있는 메시지가 없음)는 미리보기 자리에 더 연한 "사라진 대화", 시각 없음, 링은 바탕 원만.
// 사라진 대화의 마지막 활동 시각은 저장하지 않는다(만료 뒤 "언제 이야기했는지"도 흔적이므로, S6a).
// 화면 읽기는 한 줄을 버튼 하나로 묶어 이름·미리보기·시각·남은 시간을 차례로 읽는다.

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/remaining_ring.dart';
import '../../data/renamed.dart';
import '../room/chat_service.dart';
import '../room/room_controller.dart' show remainingFraction;
import '../room/time_label.dart';

class ChatRow extends StatelessWidget {
  const ChatRow({
    super.key,
    required this.chat,
    required this.nowMs,
    required this.onTap,
  });

  final ChatSummary chat;

  /// 화면의 "지금"(링·시각 계산).
  final int nowMs;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = chat;
    final cleared = c.cleared;
    final exp = c.earliestExpiresAt;
    // 가장 이른 만료가 이미 지났는데 아직 다시 읽지 못했으면(읽기 실패 등) 미리보기 메시지가 사라졌을 수
    // 있다: 미리보기·시각·링을 비워 흔적을 남기지 않는다(다음 읽기에서 제 모양으로).
    final stale = exp != null && exp <= nowMs;
    final String preview;
    if (stale) {
      preview = '';
    } else if (cleared) {
      preview = l10n.chatsCleared;
    } else if (c.lastKind == 'photo') {
      preview = l10n.previewPhoto;
    } else if (c.lastKind == 'screenshot') {
      // 마지막이 캡처 알림 줄이면 같은 글(S9b, 제안).
      preview = l10n.screenshotLine(c.name);
    } else if (c.lastKind == 'text') {
      preview = c.preview ?? '';
    } else if (c.lastKind == renamedKind) {
      preview = l10n.previewRenamed;
    } else {
      preview = '';
    }
    final last = c.lastSortAt;
    final time = cleared || stale || last == null
        ? ''
        : chatListTime(
            DateTime.fromMillisecondsSinceEpoch(last),
            DateTime.fromMillisecondsSinceEpoch(nowMs),
            l10n,
          );
    final fraction = exp == null || stale
        ? 0.0
        : remainingFraction(exp, c.earliestTtl ?? c.roomTtl, nowMs);
    final remaining = exp == null || exp <= nowMs ? null : exp - nowMs;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('chats.room.${c.roomId}'),
          splashFactory: NoSplash.splashFactory,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.screenH,
              vertical: AppSpace.s16,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        key: ValueKey('chats.name.${c.roomId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyStrong,
                      ),
                      const SizedBox(height: AppSpace.s4),
                      Text(
                        preview,
                        key: ValueKey('chats.preview.${c.roomId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: cleared
                            ? AppText.sub.copyWith(color: AppColors.gray2)
                            : AppText.sub,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.s16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      time,
                      key: ValueKey('chats.time.${c.roomId}'),
                      style: AppText.caption,
                    ),
                    const SizedBox(height: AppSpace.s8),
                    RemainingRing(
                      key: ValueKey('chats.ring.${c.roomId}'),
                      fraction: fraction,
                      semanticsLabel: l10n.ringLabel,
                      semanticsValue: remaining == null
                          ? null
                          : remainingText(remaining, l10n),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
