// (제안) 차단한 사람 목록(S11a). 설정 "차단한 사람 · N명 >"에서 연다. 디자인에는 행만 있다.
// 뒤로 + 제목 + 줄마다 이름과 오른쪽 작은 글자 버튼 "차단 해제"(확인 없이 바로 — 되돌리기 쉬운 일). 비었으면 회색 한 줄.
// 차단을 풀면 그 사람의 방이 대화 목록에 다시 보인다(차단 중 버린 메시지는 돌아오지 않음).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/text_button_plain.dart';
import '../settings/settings_scope.dart';
import 'safety_service.dart';

class BlockedListScreen extends StatefulWidget {
  const BlockedListScreen({super.key});

  @override
  State<BlockedListScreen> createState() => _BlockedListScreenState();
}

class _BlockedListScreenState extends State<BlockedListScreen> {
  late final SafetyService _safety = SettingsScope.of(context).safety;
  List<BlockedPerson>? _people;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<BlockedPerson> list;
    try {
      list = await _safety.blocked();
    } catch (_) {
      list = const [];
    }
    if (mounted) setState(() => _people = list);
  }

  Future<void> _unblock(BlockedPerson p) async {
    if (_busy.contains(p.contactId)) return;
    setState(() => _busy.add(p.contactId));
    final ok = await _safety.unblock(p.contactId);
    if (!mounted) return;
    setState(() => _busy.remove(p.contactId));
    if (!ok) {
      showNoticeLine(context, AppLocalizations.of(context).saveFailedLine);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final people = _people;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: ListView(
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
                AppSpace.s16,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.settingsBlocked,
                  key: const Key('blocked.title'),
                  style: AppText.title,
                ),
              ),
            ),
            if (people != null && people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.screenH,
                ),
                child: Text(
                  l10n.blockedEmpty,
                  key: const Key('blocked.empty'),
                  style: AppText.sub,
                ),
              ),
            if (people != null)
              for (final p in people)
                Padding(
                  key: ValueKey('blocked.row.${p.contactId}'),
                  padding: const EdgeInsets.only(
                    left: AppSpace.screenH,
                    right: AppSpace.s12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body,
                        ),
                      ),
                      TextButtonPlain(
                        key: ValueKey('blocked.unblock.${p.contactId}'),
                        label: l10n.unblock,
                        onPressed: _busy.contains(p.contactId)
                            ? null
                            : () => unawaited(_unblock(p)),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
