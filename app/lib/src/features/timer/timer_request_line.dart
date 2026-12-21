// 시간 바꾸기 요청 작은 한 줄(디자인 "시간 변경 요청(작게)", 확정: 큰 카드가 아니라 한 줄 알약).
//
// - 받은 요청: "○○님이 1시간으로 바꾸자고 해요 [거절][수락]" — [수락]만 진한 작은 알약(강조 하나), [거절]은 흰 알약.
// - 보낸 요청: "7일로 바꾸자고 요청했어요 [취소]" — 흰 알약.
// 보이는 알약은 디자인처럼 작게(높이 약 30) 두고, 누르는 영역만 높이·너비 48 이상으로 넓힌다(S6b 실패 한 줄과 같은
// 방법). 연한 회색 알약 바탕은 줄 높이에서 위아래 9씩 덜어 그린다.

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import 'timer_sheet.dart' show timerKey;

/// 알약 바탕을 줄 높이에서 위아래로 덜어 내는 양(줄 48 → 알약 30).
const double _pillInset = 9;

class TimerRequestLine extends StatelessWidget {
  const TimerRequestLine({
    super.key,
    required this.to,
    required this.fromMe,
    required this.peerName,
    this.onAccept,
    this.onDecline,
    this.onCancel,
  });

  /// 바꾸려는 시간(초).
  final int to;

  /// 내가 보낸 요청인지.
  final bool fromMe;
  final String peerName;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final key = timerKey(to);
    final text = fromMe
        ? l10n.timerSent(key)
        : l10n.timerReceived(peerName, key);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s20),
      child: Center(
        child: Stack(
          children: [
            const Positioned.fill(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: _pillInset),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: AppColors.fill,
                    shape: StadiumBorder(),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: AppSpace.s12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: _pillInset + AppSpace.s4,
                      ),
                      child: Text(
                        text,
                        key: const Key('timer.line.text'),
                        style: AppText.caption.copyWith(color: AppColors.ink),
                      ),
                    ),
                  ),
                  if (fromMe)
                    _SmallButton(
                      key: const Key('timer.line.cancel'),
                      label: l10n.timerCancel,
                      strong: false,
                      onTap: onCancel,
                    )
                  else ...[
                    _SmallButton(
                      key: const Key('timer.line.decline'),
                      label: l10n.timerDecline,
                      strong: false,
                      onTap: onDecline,
                    ),
                    _SmallButton(
                      key: const Key('timer.line.accept'),
                      label: l10n.timerAccept,
                      strong: true,
                      onTap: onAccept,
                    ),
                  ],
                  const SizedBox(width: AppSpace.s4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 알약 안의 작은 버튼. 보이는 모양은 작고, 누르는 영역은 48×48 이상.
class _SmallButton extends StatelessWidget {
  const _SmallButton({
    super.key,
    required this.label,
    required this.strong,
    required this.onTap,
  });

  final String label;

  /// 진한 바탕(강조, [수락])인지.
  final bool strong;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppShape.minTap,
            minWidth: AppShape.minTap,
          ),
          child: Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: strong ? AppColors.ink : AppColors.bg,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.s12,
                  vertical: AppSpace.s4,
                ),
                child: Text(
                  label,
                  style: AppText.caption.copyWith(
                    color: strong ? AppColors.onInk : AppColors.ink,
                    fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
