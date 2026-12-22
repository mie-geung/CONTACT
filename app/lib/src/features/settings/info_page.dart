// 글만 있는 작은 안내 화면의 공통 모양(S11a, (제안)): 뒤로 + 제목 + 문단들. 장식 없음.
// 알림 안내·사용법이 함께 쓴다.

import 'package:flutter/material.dart';

import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';

class InfoPage extends StatelessWidget {
  const InfoPage({
    super.key,
    required this.title,
    required this.paragraphs,
    this.keyPrefix = 'info',
    this.bottom,
  });

  /// 화면 아래에 붙는 것(강조 버튼 하나 등). 없으면 null.
  final Widget? bottom;

  final String title;
  final List<String> paragraphs;

  /// 시험용 키 앞머리(`<prefix>.title`, `<prefix>.p0` …).
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final b = bottom;
    return Scaffold(
      backgroundColor: AppColors.bg,
      bottomNavigationBar: b == null ? null : SafeArea(child: b),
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
                AppSpace.s8,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  key: Key('$keyPrefix.title'),
                  style: AppText.title,
                ),
              ),
            ),
            for (var i = 0; i < paragraphs.length; i++)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screenH,
                  AppSpace.s12,
                  AppSpace.screenH,
                  0,
                ),
                child: Text(
                  paragraphs[i],
                  key: Key('$keyPrefix.p$i'),
                  style: AppText.body.copyWith(height: 1.5),
                ),
              ),
            const SizedBox(height: AppSpace.s32),
          ],
        ),
      ),
    );
  }
}
