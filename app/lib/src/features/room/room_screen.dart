// 화면 5: 대화방. 디자인 `contact-v2-english` 셋째·`contact-v2-2-대화-사진` 첫째.
//
// 머리: 뒤로, 가운데 상대 이름 + 작은 회색 "24시간 뒤 사라져요"(방 시간), 오른쪽 링(가장 먼저 사라질 살아 있는
// 메시지까지 남은 시간). 머리 아래 1px 선.
// 본문: 위→아래 시간 순(맨 아래가 최신). 첫 메시지 위와 앞 메시지와 5분 넘게 떨어진 메시지 위에 시각 구분 줄.
// 말풍선은 받은 것 왼쪽·보낸 것 오른쪽, 남은 시간이 10% 아래로 내려가면 흐려진다. 내 말풍선 아래 실패 한 줄
// ("보내지 못했어요. 눌러서 다시"), 내 말풍선을 길게 누르면 (제안) 지우기 메뉴.
// 메시지가 하나도 없으면 S5 의 빈 방 두 줄("○○님과 연결됐어요" + 회색 한 줄). 이 두 줄은 저장하지 않는 표시다.
// 아래: 입력 줄(입력 칸 + 보내기 원). 상대가 서버에서 사라졌으면 입력 줄 대신 "더 보낼 수 없어요" 한 줄.
// 대화 기능([PairingScope.chat])이 없으면(친구 연결 화면 시험의 가짜) 머리와 빈 방 두 줄만 보인다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/remaining_ring.dart';
import '../pairing/pairing_scope.dart';
import 'chat_service.dart';
import 'composer.dart';
import 'delete_menu.dart';
import 'message_bubble.dart';
import 'room_controller.dart';
import 'system_line.dart';
import 'time_label.dart';

/// 방 시간(초) → arb select 값.
String ttlKey(int ttl) => switch (ttl) {
  3600 => 'hour',
  604800 => 'week',
  _ => 'day',
};

/// 입력 줄 위 안내 한 줄의 종류.
enum _Notice { tooLong, unavailable }

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.roomId});

  final String roomId;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> with WidgetsBindingObserver {
  RoomController? _c;

  // 대화 기능이 없을 때(시험의 가짜 백엔드) 쓰는 방 이름·시간.
  String? _legacyName;
  int? _legacyTtl;

  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();

  _Notice? _notice;
  String _noticeFor = '';

  // 지금 화면에 붙어 있는 말풍선 묶음(메시지 id → 상태). 위로 올려 보는 중에 목록이 바뀌어도 보이던 글이
  // 제자리에 있게 하는 데 쓴다([_captureAnchor]).
  final Map<String, _ItemAnchorState> _items = {};

  // 그린 뒤 만료된 글을 버리는 다시 계산이 이미 예약됐는지.
  bool _staleScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final scope = PairingScope.of(context);
    final chat = scope.chat;
    if (chat != null) {
      final c = _c = RoomController(roomId: widget.roomId, chat: chat);
      c.addListener(_onController);
      c.start();
    } else {
      unawaited(_loadLegacy(scope));
    }
    _text.addListener(_onText);
  }

  Future<void> _loadLegacy(PairingScope scope) async {
    try {
      final r = await scope.backend.room(widget.roomId);
      if (mounted && r != null) {
        setState(() {
          _legacyName = r.name;
          _legacyTtl = r.ttl;
        });
      }
    } catch (_) {}
  }

  void _onController() {
    if (!mounted) return;
    // 더 보낼 수 없게 되면 키보드를 닫는다.
    if ((_c?.peerGone ?? false) && _focus.hasFocus) _focus.unfocus();
    final anchor = _captureAnchor();
    setState(() {});
    if (anchor != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restore(anchor));
    }
  }

  // 위로 올려 보는 중(맨 아래가 아님)이면, 바뀐 뒤에도 남는 말풍선 하나의 화면 위치를 적어 둔다 — 보이는
  // 영역 가운데에 가장 가까운 것(가장자리 것은 바뀌면서 그려지지 않을 수 있음).
  // 맨 아래(최신)를 보고 있으면 null — 새 글이 그대로 보이게 둔다.
  _Anchor? _captureAnchor() {
    final c = _c;
    if (c == null || !_scroll.hasClients) return null;
    if (_scroll.offset <= _atBottomSlack) return null;
    final view = _scroll.position.context.storageContext.findRenderObject();
    if (view is! RenderBox || !view.hasSize) return null;
    final top = view.localToGlobal(Offset.zero).dy;
    final bottom = top + view.size.height;
    final mid = (top + bottom) / 2;
    final keep = {for (final m in c.messages) m.id};
    _Anchor? best;
    for (final e in _items.entries) {
      if (!keep.contains(e.key)) continue;
      final dy = e.value.globalTop();
      if (dy == null || dy < top || dy > bottom) continue;
      if (best == null || (dy - mid).abs() < (best.dy - mid).abs()) {
        best = _Anchor(e.key, dy);
      }
    }
    return best;
  }

  // 그린 뒤 그 말풍선이 움직인 만큼 스크롤을 되돌린다(새 글이 아래에 붙거나 아래 글이 만료로 빠져도 읽던
  // 자리가 흔들리지 않게, S6b 넓은 검정 8번). 목록은 뒤집혀 있어 offset 이 늘면 내용이 아래로 내려간다.
  void _restore(_Anchor a) {
    if (!mounted || !_scroll.hasClients) return;
    final dy = _items[a.id]?.globalTop();
    if (dy == null) return;
    final delta = a.dy - dy;
    if (delta.abs() < 0.5) return;
    final p = _scroll.position;
    _scroll.jumpTo(
      (p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent),
    );
  }

  // 그린 뒤 한 번 다시 계산한다(만료된 글의 참조를 버리고 링·타이머를 맞춤). 한 그림에 한 번만 예약.
  void _dropStaleAfterFrame(RoomController c) {
    if (_staleScheduled) return;
    _staleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _staleScheduled = false;
      if (mounted) c.recompute();
    });
  }

  /// 이만큼 안쪽이면 맨 아래를 보고 있다고 본다.
  static const double _atBottomSlack = 0.5;

  // 글을 고치면 입력 줄 위 안내 한 줄이 사라진다.
  void _onText() {
    if (_notice != null && _text.text != _noticeFor) {
      setState(() => _notice = null);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 뒤에 있는 동안 타이머가 늦을 수 있다: 앞으로 오면 바로 다시 계산하고 다시 읽는다.
    if (state == AppLifecycleState.resumed) {
      _c?.recompute();
      unawaited(_c?.reload());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c?.removeListener(_onController);
    _c?.dispose();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final c = _c;
    if (c == null || c.sending) return;
    final text = _text.text;
    if (text.trim().isEmpty) return;
    final r = await c.send(text);
    if (!mounted || r == null) return;
    switch (r) {
      case SendResult.queued:
        _clearSent(text);
        setState(() => _notice = null);
        if (_scroll.hasClients) _scroll.jumpTo(0);
      case SendResult.empty:
      case SendResult.recipientGone:
        break;
      case SendResult.tooLong:
        setState(() {
          _notice = _Notice.tooLong;
          _noticeFor = _text.text;
        });
      case SendResult.unavailable:
        setState(() {
          _notice = _Notice.unavailable;
          _noticeFor = _text.text;
        });
    }
  }

  // 보낸 글만 입력 칸에서 뺀다. 보내기를 기다리는 동안 더 쓴 글은 남긴다(S6b 넓은 검정 5번):
  // 그대로면 비우고, 보낸 글 뒤에 이어 썼으면 이어 쓴 부분만 남기고, 그 밖에 고쳤으면 건드리지 않는다.
  void _clearSent(String sent) {
    final now = _text.text;
    if (now == sent) {
      _text.clear();
    } else if (now.startsWith(sent)) {
      final rest = now.substring(sent.length);
      _text.value = TextEditingValue(
        text: rest,
        selection: TextSelection.collapsed(offset: rest.length),
      );
    }
  }

  Future<void> _openMenu(ChatMessage m, Rect anchor) async {
    final c = _c;
    if (c == null) return;
    final l10n = AppLocalizations.of(context);
    final picked = await showDeleteMenu(
      context,
      anchor: anchor,
      label: c.peerGone
          ? l10n.roomDeleteThisDevice
          : l10n.roomDeleteForEveryone,
      watch: c,
      alive: () => c.contains(m.id),
    );
    if (picked == true && mounted) await c.delete(m.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = _c;
    final name = c == null ? _legacyName : c.room?.name;
    final ttl = c == null ? (_legacyTtl ?? fallbackTtlSeconds) : c.roomTtl;
    final key = ttlKey(ttl);
    // 방을 아직 못 읽었으면 방 시간 글을 비워 둔다(기본 24시간 글이 잠깐 틀리게 보이지 않게, S6b 넓은 검정
    // 10번). 빈 글도 한 줄 높이라 머리 높이는 그대로다.
    final ttlKnown = c == null ? _legacyTtl != null : c.room != null;
    final remaining = c?.ringRemainingMs;
    // 지난 다시 계산 뒤에 만료된 글이 남아 있으면(시계가 앞으로 바뀜·타이머 늦음) 이번 그림에서는
    // [RoomController.messages] 가 거르고, 그린 뒤 다시 계산해 참조를 버리고 링·타이머를 맞춘다.
    if (c != null && c.hasStale) _dropStaleAfterFrame(c);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
              child: Row(
                children: [
                  const BackButtonPlain(),
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          name ?? '',
                          key: const Key('room.name'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.heading,
                        ),
                        Text(
                          ttlKnown ? l10n.roomDisappears(key) : '',
                          key: const Key('room.ttl'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption,
                        ),
                      ],
                    ),
                  ),
                  SizedBox.square(
                    dimension: AppShape.minTap,
                    child: Center(
                      child: RemainingRing(
                        key: const Key('room.ring'),
                        size: AppShape.headerRingSize,
                        fraction: c?.ringFraction ?? 0,
                        semanticsLabel: l10n.ringLabel,
                        semanticsValue: remaining == null
                            ? null
                            : remainingText(remaining, l10n),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(height: 1, color: AppColors.line),
            Expanded(child: _body(context, l10n, name, key)),
            ..._bottom(l10n),
          ],
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations l10n,
    String? name,
    String ttlKeyValue,
  ) {
    final c = _c;
    if (c == null ? name == null : !c.loaded || c.room == null) {
      return const SizedBox.shrink();
    }
    final messages = c?.messages ?? const <ChatMessage>[];
    if (messages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.roomConnected(name ?? ''),
                key: const Key('room.connected'),
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: AppSpace.s4),
              Text(
                l10n.roomEmptyBody(ttlKeyValue),
                key: const Key('room.emptyBody'),
                textAlign: TextAlign.center,
                style: AppText.caption,
              ),
            ],
          ),
        ),
      );
    }
    final now = DateTime.fromMillisecondsSinceEpoch(c!.nowMs);
    final n = messages.length;
    return ListView.builder(
      key: const Key('room.list'),
      controller: _scroll,
      // 맨 아래(최신)에 붙여 둔다. 새 메시지가 오면 맨 아래가 보이고, 위로 올려 보는 중이면 끌어내리지 않는다.
      reverse: true,
      // 좌우 20: 디자인의 말풍선 가장자리 여백(약 20)에 맞춤(S6b 넓은 검정 7번).
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s20,
        0,
        AppSpace.s20,
        AppSpace.s8,
      ),
      itemCount: n,
      itemBuilder: (context, i) {
        final k = n - 1 - i;
        final m = messages[k];
        // 스크롤로 새로 그려지는 줄은 마지막으로 거른 목록을 쓰므로, 그 사이 만료된 글은 여기서도 빼고 그린 뒤
        // 다시 계산한다(S6b 넓은 검정 3번).
        if (m.expiresAt <= c.clock.now().millisecondsSinceEpoch) {
          _dropStaleAfterFrame(c);
          return SizedBox.shrink(key: ValueKey('room.item.${m.id}'));
        }
        final prev = k == 0 ? null : messages[k - 1];
        final sep = needsSeparator(prev?.sortAt, m.sortAt);
        return _ItemAnchor(
          key: ValueKey('room.item.${m.id}'),
          id: m.id,
          registry: _items,
          child: Column(
            crossAxisAlignment: m.fromMe
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              if (sep)
                SystemLine(
                  separatorTime(
                    DateTime.fromMillisecondsSinceEpoch(m.sortAt),
                    now,
                    l10n,
                  ),
                  key: ValueKey('room.sep.${m.id}'),
                )
              else
                SizedBox(
                  height: prev!.fromMe == m.fromMe ? AppSpace.s8 : AppSpace.s12,
                ),
              MessageBubble(
                key: ValueKey('room.msg.${m.id}'),
                text: m.body ?? '',
                fromMe: m.fromMe,
                opacity: c.opacityOf(m),
                onLongPress: m.fromMe ? (r) => _openMenu(m, r) : null,
                longPressHint: m.fromMe
                    ? (c.peerGone
                          ? l10n.roomDeleteThisDevice
                          : l10n.roomDeleteForEveryone)
                    : null,
              ),
              if (c.failLineFor(m))
                Semantics(
                  button: true,
                  child: GestureDetector(
                    key: ValueKey('room.fail.${m.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(c.retry(m.id)),
                    // 글자는 말풍선 바로 아래(위 4) 그대로 두고, 누르는 영역만 아래로 늘려 48 이상
                    // (다시 보내기의 유일한 길이라, S6b 넓은 검정 2번).
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: AppShape.minTap,
                        minWidth: AppShape.minTap,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpace.s4),
                        child: Text(l10n.roomSendFailed, style: AppText.error),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _bottom(AppLocalizations l10n) {
    final c = _c;
    if (c == null || !c.loaded || c.room == null) return const [];
    if (c.peerGone) {
      return [
        SystemLine(
          l10n.roomPeerGone,
          key: const Key('room.peerGone'),
          style: AppText.error,
        ),
      ];
    }
    final notice = _notice;
    return [
      if (notice != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: SystemLine(
            notice == _Notice.tooLong
                ? l10n.roomTooLong
                : l10n.roomSendUnavailable,
            key: const Key('room.notice'),
            style: AppText.error,
            vertical: AppSpace.s4,
          ),
        ),
      Composer(
        controller: _text,
        focusNode: _focus,
        hint: l10n.roomInputHint,
        sendLabel: l10n.roomSend,
        onSend: () => unawaited(_send()),
      ),
    ];
  }
}

/// 화면 위치를 적어 둔 말풍선 하나.
class _Anchor {
  const _Anchor(this.id, this.dy);

  final String id;
  final double dy;
}

/// 말풍선 묶음 하나를 [registry] 에 올려 두어, 그 화면 위치를 찾을 수 있게 한다(글은 담지 않음, id 만).
class _ItemAnchor extends StatefulWidget {
  const _ItemAnchor({
    super.key,
    required this.id,
    required this.registry,
    required this.child,
  });

  final String id;
  final Map<String, _ItemAnchorState> registry;
  final Widget child;

  @override
  State<_ItemAnchor> createState() => _ItemAnchorState();
}

class _ItemAnchorState extends State<_ItemAnchor> {
  @override
  void initState() {
    super.initState();
    widget.registry[widget.id] = this;
  }

  @override
  void didUpdateWidget(_ItemAnchor old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (old.registry[old.id] == this) old.registry.remove(old.id);
      widget.registry[widget.id] = this;
    }
  }

  @override
  void dispose() {
    if (widget.registry[widget.id] == this) widget.registry.remove(widget.id);
    super.dispose();
  }

  /// 화면 위 윗변 y(그려져 있지 않으면 null).
  double? globalTop() {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
