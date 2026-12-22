// 화면 3: 대화 목록. 디자인 `contact-v2-1` 세 번째·`contact-v2-english` 두 번째.
//
// 왼쪽 큰 제목 "대화", 오른쪽 + (S5: 친구 연결 화면 4 로)와 톱니(S11a: 설정 화면 11 로). 설정 기능
// ([SettingsScope])이 없으면(S4·S5 시험) 톱니를 숨긴다. 대화가 없으면 가운데 회색 한 줄((제안) "+ 를 눌러 친구를 연결하세요").
// 방 줄(S6b, [ChatRow]): 이름·미리보기·시각·남은 시간 링. 방이 하나 이상이면 목록 아래 가운데 작은 회색 설명
// "오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요."(디자인 문구)
// 다시 그리기: 대화 엔진의 `changes`(받기·보내기·만료 sweep)와, 1분마다·다음 만료 때 도는 타이머(링·사라진
// 대화), 앱이 앞으로 돌아올 때. 다시 읽기는 한 번에 하나만(도는 동안 들어온 요청은 끝난 뒤 한 번 더).
// 친구 연결 기능([PairingScope])이 없으면(S4 시험) + 를 숨긴다. 대화 기능([PairingScope.chat])이 없으면(친구
// 연결 화면 시험의 가짜) S5 처럼 이름만 보인다.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../expiry/expiry_engine.dart' show DeadlineTimer;
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../pairing/pair_screen.dart';
import '../pairing/pairing_scope.dart';
import '../pairing/pairing_service.dart';
import '../room/chat_service.dart';
import '../room/room_controller.dart' show SerialReload, redrawEveryMs;
import '../settings/settings_scope.dart';
import '../settings/settings_screen.dart';
import 'chat_row.dart';

/// 목록 요약에 이미 지난 만료가 있으면 이만큼 뒤에 다시 읽는다.
const int staleRetryMs = 1000;

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  /// 제목 줄 최소 높이(+·톱니 버튼 자리, 누르기 쉬운 48). 글자를 키우면 더 높아진다.
  static const double headerHeight = 48;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> with WidgetsBindingObserver {
  PairingScope? _scope;
  ChatService? _chat;

  // 대화 기능이 있을 때: 엔진이 정렬한 방 요약. 없을 때: 이름만.
  List<ChatSummary> _chats = const [];
  List<RoomSummary> _rooms = const [];
  int _nowMs = 0;

  final List<StreamSubscription<Object?>> _subs = [];
  late final SerialReload _reload = SerialReload(_read);
  DeadlineTimer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scope = Provider.of<PairingScope?>(context, listen: false);
    final s = _scope;
    if (s != null) {
      final chat = _chat = s.chat;
      if (chat != null) {
        _timer = DeadlineTimer(chat.clock);
        _subs.add(chat.changes.listen((_) => unawaited(_load())));
      } else {
        _subs.add(s.backend.changes.listen((_) => unawaited(_load())));
      }
      unawaited(_load());
    }
  }

  Future<void> _load() => _reload.run();

  Future<void> _read() async {
    final s = _scope;
    if (s == null) return;
    final chat = _chat;
    if (chat != null) {
      final List<ChatSummary> list;
      try {
        list = await chat.chats();
      } catch (_) {
        // 읽기 실패(DB 잠김 등)여도 타이머는 다시 건다 — 안 그러면 다른 사건이 올 때까지 다시 읽지 않아
        // 만료된 메시지의 미리보기가 남는다(S6b 넓은 검정 1번). "지금"도 새로 잡아, 가장 이른 만료가
        // 지난 줄은 [ChatRow] 가 미리보기·시각을 비운다. 다시 읽기는 1분 뒤(실패가 이어져도 헛돌지 않게).
        if (!mounted) return;
        final now = chat.clock.now().millisecondsSinceEpoch;
        setState(() => _nowMs = now);
        _arm(now, failed: true);
        return;
      }
      if (!mounted) return;
      final now = chat.clock.now().millisecondsSinceEpoch;
      setState(() {
        _chats = list;
        _nowMs = now;
      });
      _arm(now);
    } else {
      final rooms = await s.backend.rooms();
      if (mounted) setState(() => _rooms = rooms);
    }
  }

  // 1분 뒤(링) 또는 가장 이른 만료(사라진 대화로 바뀜) 가운데 이른 때 다시 읽는다.
  // 이미 지난 만료는 바로 다시 읽지 않고 1초 뒤에(같은 결과로 헛돌지 않게). 읽기가 실패했으면([failed])
  // 지난 만료는 보지 않고 1분 뒤에 다시 읽는다(그 줄은 이미 비워 보임).
  void _arm(int now, {bool failed = false}) {
    var next = now + redrawEveryMs;
    for (final c in _chats) {
      var e = c.earliestExpiresAt;
      if (e == null) continue;
      if (e <= now) {
        if (failed) continue;
        e = now + staleRetryMs;
      }
      if (e < next) next = e;
    }
    _timer?.arm(next, () => unawaited(_load()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _scope != null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reload.close();
    _timer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _chats = const [];
    super.dispose();
  }

  bool get _empty => _chat != null ? _chats.isEmpty : _rooms.isEmpty;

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
                // 아래 8: 제목에서 첫 줄 이름까지 디자인 값(약 58)에 맞춤(S6b 넓은 검정 7번).
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screenH,
                  AppSpace.s8,
                  AppSpace.s12,
                  AppSpace.s8,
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
                      if (SettingsScope.maybeOf(context) != null)
                        Semantics(
                          button: true,
                          label: l10n.settingsTitle,
                          child: GestureDetector(
                            key: const Key('chats.settings'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(openSettings(context)),
                            child: const SizedBox.square(
                              dimension: 48,
                              child: Icon(
                                Icons.settings_outlined,
                                size: 24,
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
            if (_empty)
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
            else if (_chat != null) ...[
              SliverList.builder(
                itemCount: _chats.length,
                itemBuilder: (context, i) {
                  final c = _chats[i];
                  return ChatRow(
                    chat: c,
                    nowMs: _nowMs,
                    onTap: () => openRoom(context, c.roomId),
                  );
                },
              ),
              SliverToBoxAdapter(
                child: Padding(
                  // 마지막 줄과 20 띄움·좌우 20: 디자인 값(마지막 줄 → 설명 약 63, 한국어 설명은 한 줄,
                  // 영어는 두 줄로 꺾임)에 맞춤(S6b 넓은 검정 6·7번).
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.s20,
                    AppSpace.s20,
                    AppSpace.s20,
                    AppSpace.s24,
                  ),
                  child: Text(
                    l10n.chatsRingHint,
                    key: const Key('chats.ringHint'),
                    textAlign: TextAlign.center,
                    style: AppText.caption,
                  ),
                ),
              ),
            ] else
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
