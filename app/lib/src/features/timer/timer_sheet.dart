// 화면 8: 사라지는 시간 바꾸기 시트(디자인 `contact-v2-3-시간-캡처-설정` 첫째). 방 머리 링을 누르면 방 위로
// 올라온다(바탕 어둡게).
//
// 손잡이 · 제목 · 회색 한 줄("○○님이 수락하면, 그 뒤에 보내는 메시지부터 바뀌어요.") · 칸 셋(1시간/24시간/7일 —
// 지금 것은 아래 "지금", 누를 수 없음) · 강조 버튼 "변경 요청 보내기".
// 처음에는 아무것도 고르지 않아 버튼이 꺼져 있다(제안). 답을 기다리는 요청이 있으면 버튼이 꺼지고 그 위에 이유
// 한 줄(제안). 보내기에 성공하면 시트가 닫히고, 방에는 보낸 요청 작은 한 줄이 보인다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';
import '../room/chat_service.dart';
import 'timer_state.dart';

/// 방 시간(초) → arb select 값.
String timerKey(int ttl) => switch (ttl) {
  3600 => 'hour',
  604800 => 'week',
  _ => 'day',
};

/// 시트를 띄운다. [onRequest] 는 고른 시간으로 요청을 보낸다.
Future<void> showTimerSheet(
  BuildContext context, {
  required String peerName,
  required int currentTtl,
  required bool busy,
  required Future<TimerResult> Function(int to) onRequest,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.bg,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppShape.sheetTopRadius),
      ),
    ),
    builder: (_) => TimerSheet(
      peerName: peerName,
      currentTtl: currentTtl,
      busy: busy,
      onRequest: onRequest,
    ),
  );
}

class TimerSheet extends StatefulWidget {
  const TimerSheet({
    super.key,
    required this.peerName,
    required this.currentTtl,
    required this.busy,
    required this.onRequest,
  });

  final String peerName;
  final int currentTtl;

  /// 답을 기다리는 요청이 있음(버튼 꺼짐 + 이유 한 줄).
  final bool busy;
  final Future<TimerResult> Function(int to) onRequest;

  @override
  State<TimerSheet> createState() => _TimerSheetState();
}

enum _Line { busy, failed }

class _TimerSheetState extends State<TimerSheet> {
  int? _picked;
  bool _sending = false;
  _Line? _line;

  bool get _busy => widget.busy || _line == _Line.busy;

  Future<void> _send() async {
    final to = _picked;
    if (to == null || _sending || _busy) return;
    setState(() => _sending = true);
    TimerResult r;
    try {
      r = await widget.onRequest(to);
    } catch (_) {
      r = TimerResult.unavailable;
    }
    if (!mounted) return;
    if (r == TimerResult.queued) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _sending = false;
      _line = r == TimerResult.busy ? _Line.busy : _Line.failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final line = _busy ? _Line.busy : _line;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screenH,
        AppSpace.s12,
        AppSpace.screenH,
        AppSpace.s24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 손잡이(장식 아님: 끌어 내려 닫을 수 있다는 표시).
          Container(
            width: 36,
            height: 4,
            decoration: const BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.all(Radius.circular(2)),
            ),
          ),
          const SizedBox(height: AppSpace.s20),
          Text(
            l10n.timerSheetTitle,
            key: const Key('timer.title'),
            textAlign: TextAlign.center,
            style: AppText.heading,
          ),
          const SizedBox(height: AppSpace.s8),
          Text(
            l10n.timerSheetBody(widget.peerName),
            key: const Key('timer.body'),
            textAlign: TextAlign.center,
            style: AppText.sub,
          ),
          const SizedBox(height: AppSpace.s20),
          Row(
            children: [
              for (final t in timerTtls) ...[
                if (t != timerTtls.first) const SizedBox(width: AppSpace.s8),
                Expanded(child: _option(l10n, t)),
              ],
            ],
          ),
          const SizedBox(height: AppSpace.s20),
          if (line != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.s8),
              child: Text(
                line == _Line.busy ? l10n.timerBusy : l10n.timerFailed,
                key: const Key('timer.line'),
                textAlign: TextAlign.center,
                style: AppText.error,
              ),
            ),
          PrimaryButton(
            key: const Key('timer.send'),
            label: l10n.timerSendRequest,
            onPressed: _picked == null || _busy || _sending
                ? null
                : () => unawaited(_send()),
          ),
        ],
      ),
    );
  }

  Widget _option(AppLocalizations l10n, int ttl) {
    final current = ttl == widget.currentTtl;
    final picked = ttl == _picked;
    final color = picked ? AppColors.onInk : AppColors.ink;
    return Semantics(
      button: !current,
      selected: picked,
      enabled: !current,
      child: GestureDetector(
        key: Key('timer.option.$ttl'),
        behavior: HitTestBehavior.opaque,
        onTap: current || _sending
            ? null
            : () => setState(() {
                _picked = ttl;
                if (_line == _Line.failed) _line = null;
              }),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
          decoration: BoxDecoration(
            color: picked ? AppColors.ink : AppColors.fill,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                l10n.timerOption(timerKey(ttl)),
                textAlign: TextAlign.center,
                style: AppText.bodyStrong.copyWith(color: color),
              ),
              if (current)
                Text(
                  l10n.timerCurrent,
                  key: Key('timer.current.$ttl'),
                  textAlign: TextAlign.center,
                  style: AppText.caption,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
