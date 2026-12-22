// (제안) 안전 번호 화면(S11a, PROTOCOL 12장). 상대 메뉴 "안전 번호"에서 연다. 디자인에 없다.
// 뒤로 + 제목 + 상대 이름 + 60자리를 5자리 12묶음(한 줄에 4묶음 × 3줄, 고정폭 숫자) + 회색 설명 한 줄.
// 두 사람 휴대폰에 같은 숫자가 보이면 중간에 끼어든 사람이 없다. 숫자는 S2 `safetyNumber` 그대로.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import 'safety_service.dart';

class SafetyNumberScreen extends StatefulWidget {
  const SafetyNumberScreen({
    super.key,
    required this.safety,
    required this.roomId,
    required this.peerName,
  });

  final SafetyService safety;
  final String roomId;
  final String peerName;

  @override
  State<SafetyNumberScreen> createState() => _SafetyNumberScreenState();
}

class _SafetyNumberScreenState extends State<SafetyNumberScreen> {
  List<String>? _groups;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<String>? g;
    try {
      g = await widget.safety.safetyNumber(widget.roomId);
    } catch (_) {
      g = null;
    }
    if (!mounted) return;
    setState(() {
      _groups = g;
      _failed = g == null || g.length != 12;
    });
  }

  static const TextStyle _digits = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    letterSpacing: 1,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final g = _groups;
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
                AppSpace.s4,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.contactMenuSafetyNumber,
                  key: const Key('safety.title'),
                  style: AppText.title,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
              child: Text(
                widget.peerName,
                key: const Key('safety.peer'),
                style: AppText.sub,
              ),
            ),
            const SizedBox(height: AppSpace.s32),
            if (g != null && !_failed)
              for (var row = 0; row < 3; row++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.screenH,
                    vertical: AppSpace.s8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var col = 0; col < 4; col++)
                        Semantics(
                          // 화면 읽기는 묶음마다 끊어 읽는다(숫자 하나씩).
                          label: g[row * 4 + col].split('').join(' '),
                          excludeSemantics: true,
                          child: Text(
                            g[row * 4 + col],
                            key: Key('safety.group.${row * 4 + col}'),
                            style: _digits,
                          ),
                        ),
                    ],
                  ),
                ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s24,
                AppSpace.screenH,
                AppSpace.s24,
              ),
              child: Text(
                _failed
                    ? l10n.safetyNumberFailed
                    : l10n.safetyNumberNote(widget.peerName),
                key: const Key('safety.note'),
                style: _failed ? AppText.error : AppText.caption,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
