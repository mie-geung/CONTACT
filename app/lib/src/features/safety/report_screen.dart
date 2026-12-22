// (제안) 신고 화면(S11b): 상대 메뉴의 "신고" → 받은 글 고르기 → 메일 앱(받는 주소 = 빌드 설정 CONTACT_SUPPORT_EMAIL).
// 디자인에 없다. 뒤로 + 제목 + 회색 한 줄(앱 밖으로 나가는 것은 고른 글뿐) + 받은 글 목록(체크) + 강조 버튼 하나.
//
// 지키는 것(docs/stages/S11.md)
// - 앱 밖으로 평문이 나가는 **유일한 길**이다. 사용자가 고른 글만, 사용자가 메일 앱에서 직접 보낼 때만 나간다.
// - 상대가 보낸 글(`text`)만 고를 수 있다. 사진·내 글·이름 바뀜 줄 등은 목록에 없다.
// - 메일에는 이름·시각·ID 를 넣지 않는다(제안). 누를 때 이미 사라진(만료된) 글은 뺀다.
// - 글은 로그에 찍지 않는다. 이 화면은 아무것도 저장하지 않는다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/primary_button.dart';
import '../room/chat_service.dart';
import '../settings/settings_scope.dart';

/// 신고 메일 주소를 만든다(mailto). 공백은 `+` 가 아니라 `%20` 으로(메일 앱이 `+` 를 그대로 보이지 않게).
Uri reportMailUri({
  required String to,
  required String subject,
  required String intro,
  required List<String> texts,
}) {
  final body = [intro, ...texts].join('\n\n');
  return Uri.parse(
    'mailto:$to?subject=${Uri.encodeComponent(subject)}'
    '&body=${Uri.encodeComponent(body)}',
  );
}

class ReportScreen extends StatefulWidget {
  const ReportScreen({
    super.key,
    required this.roomId,
    required this.chat,
    required this.supportEmail,
    required this.links,
  });

  final String roomId;
  final ChatService chat;
  final String supportEmail;
  final LinkOpener links;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  List<ChatMessage>? _messages;
  final Set<String> _picked = {};
  StreamSubscription<Object?>? _sub;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.chat.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  int get _nowMs => widget.chat.clock.now().millisecondsSinceEpoch;

  bool _reportable(ChatMessage m, int now) =>
      !m.fromMe &&
      m.kind == 'text' &&
      (m.body?.isNotEmpty ?? false) &&
      m.expiresAt > now;

  Future<void> _load() async {
    List<ChatMessage> all;
    try {
      all = await widget.chat.messages(widget.roomId);
    } catch (_) {
      all = const [];
    }
    if (!mounted) return;
    final now = _nowMs;
    final list = [
      for (final m in all)
        if (_reportable(m, now)) m,
    ];
    setState(() {
      _messages = list;
      // 사라진 글은 고른 것에서도 뺀다.
      _picked.retainAll(list.map((m) => m.id));
    });
  }

  Future<void> _send(AppLocalizations l10n) async {
    if (_sending) return;
    final now = _nowMs;
    final texts = [
      for (final m in _messages ?? const <ChatMessage>[])
        if (_picked.contains(m.id) && _reportable(m, now)) m.body!,
    ];
    if (texts.isEmpty) {
      await _load();
      return;
    }
    setState(() => _sending = true);
    final ok = await widget.links.open(
      reportMailUri(
        to: widget.supportEmail,
        subject: l10n.reportMailSubject,
        intro: l10n.reportMailIntro,
        texts: texts,
      ),
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      Navigator.of(context).pop();
    } else {
      showNoticeLine(context, l10n.reportNoMailApp);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final list = _messages;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppSpace.s8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: BackButtonPlain(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s8,
                AppSpace.screenH,
                AppSpace.s4,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.reportTitle,
                  key: const Key('report.title'),
                  style: AppText.title,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s4,
                AppSpace.screenH,
                AppSpace.s12,
              ),
              child: Text(
                l10n.reportNotice,
                key: const Key('report.notice'),
                style: AppText.sub.copyWith(color: AppColors.gray2),
              ),
            ),
            Expanded(
              child: list == null
                  ? const SizedBox.shrink()
                  : list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.screenH,
                        vertical: AppSpace.s12,
                      ),
                      child: Text(
                        l10n.reportEmpty,
                        key: const Key('report.empty'),
                        style: AppText.sub.copyWith(color: AppColors.gray2),
                      ),
                    )
                  : ListView(children: [for (final m in list) _row(m)]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s12,
                AppSpace.screenH,
                AppSpace.s24,
              ),
              child: PrimaryButton(
                key: const Key('report.send'),
                label: l10n.reportSend,
                onPressed: _picked.isEmpty || _sending
                    ? null
                    : () => unawaited(_send(l10n)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(ChatMessage m) {
    final on = _picked.contains(m.id);
    return Semantics(
      checked: on,
      child: GestureDetector(
        key: Key('report.msg.${m.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          if (!_picked.remove(m.id)) _picked.add(m.id);
        }),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.screenH,
              vertical: AppSpace.s8,
            ),
            child: Row(
              children: [
                Expanded(child: Text(m.body ?? '', style: AppText.body)),
                Padding(
                  padding: const EdgeInsets.only(left: AppSpace.s12),
                  child: Icon(
                    on ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 22,
                    color: on ? AppColors.ink : AppColors.gray2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
