// 화면 8: 사라지는 시간 바꾸기 시트(디자인 `contact-v2-3-시간-캡처-설정` 첫째). 방 머리 링을 누르면 방 위로
// 올라온다(바탕 어둡게).
//
// 손잡이 · 제목 · 회색 한 줄("○○님이 수락하면, 그 뒤에 보내는 메시지부터 바뀌어요.") · 칸 셋(1시간/24시간/7일 —
// 지금 것은 아래 "지금", 누를 수 없음) · 강조 버튼 "변경 요청 보내기".
// 처음에는 아무것도 고르지 않아 버튼이 꺼져 있다(제안). 답을 기다리는 요청이 있으면 버튼이 꺼지고 그 위에 이유
// 한 줄(제안). 보내기에 성공하면 시트가 닫히고, 방에는 보낸 요청 작은 한 줄이 보인다.
// 열어 둔 사이 방 상태가 바뀌면(상대 수락·요청, 더 보낼 수 없음) 시트가 따라 바뀐다(S8 넓은 검정 7번): "지금"이
// 옮겨 가고, 고른 값이 새 "지금"이 되면 고른 것을 지우며, 더 보낼 수 없게 되면 닫힌다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';
import '../room/chat_service.dart';
import 'timer_state.dart';

/// 시트를 띄운다. [watch] 가 바뀔 때마다 [currentTtl]·[busy]·[closed] 를 다시 읽는다. [onRequest] 는 고른 시간으로
/// 요청을 보낸다.
Future<void> showTimerSheet(
  BuildContext context, {
  required String peerName,
  required Listenable watch,
  required ValueGetter<int> currentTtl,
  required ValueGetter<bool> busy,
  required ValueGetter<bool> closed,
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
    builder: (_) => ListenableBuilder(
      listenable: watch,
      builder: (_, _) => TimerSheet(
        peerName: peerName,
        currentTtl: currentTtl(),
        busy: busy(),
        closed: closed(),
        onRequest: onRequest,
      ),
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
    this.closed = false,
  });

  final String peerName;
  final int currentTtl;

  /// 답을 기다리는 요청이 있음(버튼 꺼짐 + 이유 한 줄).
  final bool busy;
  final Future<TimerResult> Function(int to) onRequest;

  /// 더 보낼 수 없게 됨(방이 사라짐·상대가 서버에서 사라짐) — 시트를 닫는다.
  final bool closed;

  @override
  State<TimerSheet> createState() => _TimerSheetState();
}

enum _Line { busy, failed }

class _TimerSheetState extends State<TimerSheet> {
  int? _picked;
  bool _sending = false;
  _Line? _line;

  bool get _busy => widget.busy || _line == _Line.busy;

  @override
  void initState() {
    super.initState();
    if (widget.closed) _closeLater();
  }

  @override
  void didUpdateWidget(TimerSheet old) {
    super.didUpdateWidget(old);
    // 고른 값이 새 "지금"이 됐으면 고른 것을 지운다(보내도 "같음"이라 안 되므로).
    if (_picked == widget.currentTtl) _picked = null;
    // 막힘이 풀렸으면(상대가 요청을 거두거나 답함) "기다리는 요청" 한 줄도 지운다.
    if (!widget.busy && old.busy && _line == _Line.busy) _line = null;
    if (widget.closed && !old.closed) _closeLater();
  }

  bool _closing = false;

  void _closeLater() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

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
    if (!mounted || _closing) return;
    switch (r) {
      case TimerResult.queued:
        _closing = true;
        Navigator.of(context).pop();
        return;
      case TimerResult.recipientGone:
        // 방에 "더 보낼 수 없어요" 한 줄이 보인다: 시트를 닫는다("다시 시도"는 소용없음).
        _closing = true;
        Navigator.of(context).pop();
        return;
      case TimerResult.same:
        // 그사이 방 시간이 고른 값으로 바뀜: 고른 것을 지운다(곧 "지금" 표시가 옮겨 감).
        setState(() {
          _sending = false;
          _picked = null;
          _line = null;
        });
      case TimerResult.busy:
        setState(() {
          _sending = false;
          _line = _Line.busy;
        });
      case TimerResult.noRequest || TimerResult.unavailable:
        setState(() {
          _sending = false;
          _line = _Line.failed;
        });
    }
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
                l10n.timerOption(ttlKey(ttl)),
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
