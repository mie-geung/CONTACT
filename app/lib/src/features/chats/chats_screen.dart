// 화면 3: 대화 목록. 디자인 `contact-v2-1` 세 번째·`contact-v2-english` 두 번째.
//
// 왼쪽 큰 제목 "대화", 오른쪽 + (S5: 친구 연결 화면 4 로). 톱니는 S11 에서 보이게 한다(눌러도 아무 일 없는
// 버튼을 두지 않으려고 지금은 숨김). 대화가 없으면 가운데 회색 한 줄((제안) "+ 를 눌러 친구를 연결하세요").
// 방 목록은 S5 에서 최소(이름만, 누르면 방). 미리보기·시각·링·링 설명 한 줄은 S6.
// 친구 연결 기능([PairingScope])이 없으면(S4 시험) + 를 숨긴다.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../pairing/pair_screen.dart';
import '../pairing/pairing_scope.dart';
import '../pairing/pairing_service.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  /// 제목 줄 최소 높이(+·톱니 버튼 자리, 누르기 쉬운 48). 글자를 키우면 더 높아진다.
  static const double headerHeight = 48;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  PairingScope? _scope;
  List<RoomSummary> _rooms = const [];
  StreamSubscription<RoomChange>? _sub;

  @override
  void initState() {
    super.initState();
    _scope = Provider.of<PairingScope?>(context, listen: false);
    final s = _scope;
    if (s != null) {
      _sub = s.backend.changes.listen((_) => unawaited(_load()));
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final s = _scope;
    if (s == null) return;
    try {
      final rooms = await s.backend.rooms();
      if (mounted) setState(() => _rooms = rooms);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _openPair() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const PairScreen()));
    await _load();
  }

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
                  AppSpace.s12,
                  0,
                ),
                child: ConstrainedBox(
                  key: const Key('chats.header'),
                  constraints: const BoxConstraints(
                    minHeight: ChatsScreen.headerHeight,
                  ),
                  child: Row(
                    children: [
                      // 글자를 아주 크게 키워도 넘치지 않게 남는 너비 안에서 줄을 바꾼다.
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            l10n.chatsTitle,
                            key: const Key('chats.title'),
                            style: AppText.display,
                          ),
                        ),
                      ),
                      if (_scope != null)
                        Semantics(
                          button: true,
                          label: l10n.addFriend,
                          child: GestureDetector(
                            key: const Key('chats.add'),
                            behavior: HitTestBehavior.opaque,
                            onTap: _openPair,
                            child: const SizedBox.square(
                              dimension: 48,
                              child: Icon(
                                Icons.add,
                                size: 26,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_rooms.isEmpty)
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
              )
            else
              SliverList.builder(
                itemCount: _rooms.length,
                itemBuilder: (context, i) {
                  final r = _rooms[i];
                  return InkWell(
                    key: ValueKey('chats.room.${r.id}'),
                    splashFactory: NoSplash.splashFactory,
                    onTap: () => openRoom(context, r.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.screenH,
                        vertical: AppSpace.s16,
                      ),
                      child: Text(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyStrong,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
