// 화면 1: 시작 화면. 가운데 밑줄 친 "CONTACT" 로고, 아래쪽에 작은 "Make talk easy".
// 로고는 그림이 아니라 글자(Inter 700) + 밑줄 막대로 그린다.
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  /// 로고 밑줄 굵기(제안: 스크린샷 비율).
  static const double underlineThickness = 3;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: Semantics(
                header: true,
                label: l10n.appTitle,
                excludeSemantics: true,
                child: IntrinsicWidth(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l10n.appTitle,
                        key: const Key('splash.logo'),
                        textAlign: TextAlign.center,
                        style: AppText.logo,
                      ),
                      const SizedBox(height: AppSpace.s4),
                      Container(
                        key: const Key('splash.underline'),
                        height: underlineThickness,
                        color: AppColors.ink,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.s48),
                child: Text(
                  l10n.tagline,
                  key: const Key('splash.tagline'),
                  style: AppText.caption,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
