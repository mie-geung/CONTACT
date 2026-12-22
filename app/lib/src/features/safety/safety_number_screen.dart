// (제안) 안전 번호 화면(S11a, PROTOCOL 12장). 상대 메뉴 "안전 번호"에서 연다. 디자인에 없다.
// 뒤로 + 제목 + 상대 이름 + 60자리를 5자리 12묶음(한 줄에 4묶음 × 3줄, 고정폭 숫자) + 회색 설명 한 줄.
// 글자를 크게 했거나 화면이 좁아 한 줄에 4묶음이 들어가지 않으면 3·2·1묶음씩 줄을 늘린다(묶음 순서는 그대로,
// 숫자는 줄이지도 자르지도 않음 — S11a 넓은 검정 5번). 1묶음도 들어가지 않으면 그 묶음만 폭에 맞게 줄인다.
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
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.screenH,
                ),
                child: LayoutBuilder(
                  builder: (context, box) => _grid(context, g, box.maxWidth),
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

  // 묶음 사이 가장 작은 틈.
  static const double _minGap = AppSpace.s16;

  // 한 줄에 몇 묶음을 놓을지: 12를 나누는 4·3·2 중 폭에 들어가는 가장 큰 것(아니면 1).
  static int perRowFor(double groupWidth, double maxWidth) {
    for (final n in const [4, 3, 2]) {
      if (n * groupWidth + (n - 1) * _minGap <= maxWidth) return n;
    }
    return 1;
  }

  Widget _grid(BuildContext context, List<String> g, double maxWidth) {
    // 지금 글자 크기로 5자리 한 묶음의 폭을 잰다(고정폭 숫자라 묶음마다 같음).
    // 실제로 그리는 글꼴(테마의 Inter)로 재야 한다 — 스타일만 넘기면 기기 기본 글꼴(Roboto 등, Inter 보다 좁음)로
    // 재서 360dp 보통 글자에서도 한 줄 4묶음을 골라 넘친다(S11a 최종 검정).
    final style = DefaultTextStyle.of(context).style.merge(_digits);
    final painter = TextPainter(
      text: TextSpan(text: g.first, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // 소수 반올림으로 1px 모자라 넘치지 않게 올려 잡는다.
    final w = painter.width.ceilToDouble();
    painter.dispose();
    final perRow = perRowFor(w, maxWidth);
    final rows = g.length ~/ perRow;
    Widget group(int i) {
      Widget t = Semantics(
        // 화면 읽기는 묶음마다 끊어 읽는다(숫자 하나씩).
        label: g[i].split('').join(' '),
        excludeSemantics: true,
        child: Text(
          g[i],
          key: Key('safety.group.$i'),
          style: style,
          maxLines: 1,
          softWrap: false,
        ),
      );
      if (perRow == 1) {
        t = FittedBox(fit: BoxFit.scaleDown, child: t);
      }
      return t;
    }

    return Column(
      key: Key('safety.grid.$perRow'),
      children: [
        for (var row = 0; row < rows; row++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
            child: Row(
              mainAxisAlignment: perRow == 1
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.spaceBetween,
              children: [
                for (var col = 0; col < perRow; col++)
                  if (perRow == 1)
                    Flexible(child: group(row * perRow + col))
                  else
                    group(row * perRow + col),
              ],
            ),
          ),
      ],
    );
  }
}
