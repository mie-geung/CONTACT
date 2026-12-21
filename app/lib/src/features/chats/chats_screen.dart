// 화면 3: 대화 목록. 디자인 `contact-v2-1` 세 번째·`contact-v2-english` 두 번째.
//
// S4 는 빈 상태만: 왼쪽 큰 제목 "대화", 가운데 회색 한 줄((제안) "+ 를 눌러 친구를 연결하세요").
// 오른쪽 + 와 톱니는 이 단계에서 숨긴다(+ 는 S5, 톱니는 S11 에서 보이게 함 — 눌러도 아무 일
// 없는 버튼을 두지 않으려고). 제목 줄 높이는 그대로 둔다. 링 설명 한 줄은 대화가 있을 때만
// 보이므로 빈 상태에는 없다.

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';

class ChatsScreen extends StatelessWidget {
  const ChatsScreen({super.key});

  /// 제목 줄 최소 높이(+·톱니 버튼 자리, 누르기 쉬운 48). 글자를 키우면 더 높아진다.
  static const double headerHeight = 48;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        // 글자를 아주 크게 키워 화면이 모자라면 스크롤된다(넉넉하면 빈 문구는 가운데).
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screenH,
                  AppSpace.s8,
                  AppSpace.screenH,
                  0,
                ),
                child: ConstrainedBox(
                  key: const Key('chats.header'),
                  constraints: const BoxConstraints(minHeight: headerHeight),
                  child: Row(
                    children: [
                      // 글자를 아주 크게 키워도 넘치지 않게 남는 너비 안에서 줄을 바꾼다.
                      Flexible(
                        child: Semantics(
                          header: true,
                          child: Text(
                            l10n.chatsTitle,
                            key: const Key('chats.title'),
                            style: AppText.display,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.screenH,
                  ),
                  child: Text(
                    l10n.chatsEmpty,
                    key: const Key('chats.empty'),
                    textAlign: TextAlign.center,
                    style: AppText.sub,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
