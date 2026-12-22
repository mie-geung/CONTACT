// 화면 5: 대화방. 디자인 `contact-v2-english` 셋째·`contact-v2-2-대화-사진` 첫째.
//
// 머리: 뒤로, 가운데 상대 이름 + 작은 회색 "24시간 뒤 사라져요"(방 시간), 오른쪽 링(가장 먼저 사라질 살아 있는
// 메시지까지 남은 시간). 머리 아래 1px 선.
// 본문: 위→아래 시간 순(맨 아래가 최신). 첫 메시지 위와 앞 메시지와 5분 넘게 떨어진 메시지 위에 시각 구분 줄.
// 말풍선은 받은 것 왼쪽·보낸 것 오른쪽, 남은 시간이 10% 아래로 내려가면 흐려진다. 내 말풍선 아래 실패 한 줄
// ("보내지 못했어요. 눌러서 다시"), 내 말풍선을 길게 누르면 (제안) 지우기 메뉴.
// 메시지가 하나도 없으면 S5 의 빈 방 두 줄("○○님과 연결됐어요" + 회색 한 줄). 이 두 줄은 저장하지 않는 표시다.
// 아래: 입력 줄(입력 칸 + 보내기 원). 상대가 서버에서 사라졌으면 입력 줄 대신 "더 보낼 수 없어요" 한 줄.
// 사진(S7): 입력 줄 왼쪽 + → 고르기 → 준비(EXIF 제거·줄이기) → 화면 6(보내기). 사진 말풍선을 누르면 화면 7(보기).
// 고른 사진을 읽을 수 없으면 입력 줄 위 한 줄. 사진 기능([PairingScope.photos]·사진 플러그인)이 없으면 + 를 숨긴다.
// 상대가 이 방에서 캡처하면 목록 사이에 작은 한 줄(S9b, ScreenshotLine). 이 화면이 맨 위인 동안 "보이는 방"으로 등록.
// 머리 링을 누르면 시간 바꾸기 시트(S8, (제안) 여는 위치), 입력 줄 바로 위에 시간 바꾸기 요청 작은 한 줄(S8).
// 대화 기능([PairingScope.chat])이 없으면(친구 연결 화면 시험의 가짜) 머리와 빈 방 두 줄만 보인다.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/remaining_ring.dart';
import '../../crypto/bytes.dart';
import '../pairing/pairing_scope.dart';
import '../photo/photo_prepare.dart';
import '../photo/photo_send_screen.dart';
import '../photo/photo_view_screen.dart';
import '../timer/timer_request_line.dart';
import '../safety/contact_menu_sheet.dart';
import '../timer/timer_sheet.dart';
import '../timer/timer_state.dart' show ttlKey;
import '../../data/renamed.dart';
import 'chat_service.dart';
import 'composer.dart';
import 'delete_menu.dart';
import 'message_bubble.dart';
import 'photo_bubble.dart';
import 'room_controller.dart';
import 'screenshot_line.dart';
import 'system_line.dart';
import 'time_label.dart';
import 'visible_room.dart';

export '../timer/timer_state.dart' show ttlKey;

/// 입력 줄 위 안내 한 줄의 종류.
enum _Notice { tooLong, unavailable, photoUnsupported, timerFailed }

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.roomId});

  final String roomId;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen>
    with WidgetsBindingObserver, VisibleRoomRegistration<RoomScreen> {
  // 캡처 알림(S9b): 이 화면이 맨 위면 이 방이 "보이는 방".
  @override
  String get visibleRoomId => widget.roomId;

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

  // "맨 아래 따라가기"(S6b 최종 검정 F1). 켜져 있으면 새 글이 와도 맨 아래(최신)에 붙어 있고, 꺼져 있으면
  // (사용자가 위로 올려 보는 중) 읽던 자리를 지킨다. 글을 보내거나 사용자가 끝까지 내리면 켜지고, 사용자가
  // 위로 끌어 올리면 꺼진다. 화면 위치(pixels)만으로 판단하면 목록 높이 추정이 바로잡히며 맨 아래인데도
  // 몇 px 떠 있을 때 "위로 올려 보는 중"으로 잘못 보게 되어 따로 둔다.
  bool _follow = true;

  // 이 화면이 스스로 스크롤을 옮기는 중인지(그때 나오는 스크롤 알림은 사용자 동작이 아니므로 무시).
  bool _jumping = false;

  // 사용자 스크롤(끌기·튕김)로 움직인 양의 누계. 자리 적기와 되돌리기 사이에 손가락이 움직인 만큼은
  // 되돌리지 않으려고 쓴다.
  double _userMoved = 0;

  // 예약된 자리 되돌리기 묶음 번호. 보내기·맨 아래로 가기 때 올려서 이미 예약된 되돌리기를 취소한다.
  int _restoreGen = 0;

  // 끄는 중·튕겨 미끄러지는 중에 생긴 되돌릴 양. 그동안 스크롤을 옮기면 손가락·관성이 끊기므로(F2) 모아
  // 두었다가 스크롤이 멈추면 한 번에 적용한다.
  double _pendingShift = 0;

  // 맨 아래 맞추기 묶음 번호(새로 시작하면 앞의 것은 멈춤).
  int _bottomGen = 0;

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
    // 글이 모두 사라져 목록이 없어지면(빈 방 두 줄) 다음 목록은 맨 아래에서 새로 시작하므로 따라가기를 다시
    // 켠다. 꺼진 채로 두면 다시 생긴 목록에서 새 글이 화면 아래 밖으로 밀린다(S6b 최종 검정 2차 N1).
    if (_c?.messages.isEmpty ?? false) {
      _follow = true;
      _pendingShift = 0;
      _restoreGen++;
    }
    final anchor = _follow ? null : _captureAnchor();
    setState(() {});
    if (anchor != null) {
      final gen = _restoreGen;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _restore(anchor, gen),
      );
    } else if (_follow) {
      // 맨 아래를 따라가는 중이면, 그린 뒤 높이 추정이 바로잡히며 조금 떠 있으면 다시 맨 아래로 맞춘다.
      _settleBottom(++_bottomGen, _bottomTries, force: false);
    }
  }

  // 위로 올려 보는 중이면, 바뀐 뒤에도 남는 말풍선 하나의 화면 위치를 적어 둔다 — 보이는 영역 가운데에 가장
  // 가까운 것(가장자리 것은 바뀌면서 그려지지 않을 수 있음).
  _Anchor? _captureAnchor() {
    final c = _c;
    if (c == null || !_scroll.hasClients) return null;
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
        best = _Anchor(e.key, dy, _userMoved);
      }
    }
    return best;
  }

  // 그린 뒤 그 말풍선이 (목록이 바뀌어서) 움직인 만큼 스크롤을 되돌린다(새 글이 아래에 붙거나 아래 글이 만료로
  // 빠져도 읽던 자리가 흔들리지 않게, S6b 넓은 검정 8번). 목록은 뒤집혀 있어 offset 이 늘면 내용이 아래로
  // 내려간다. 그사이 사용자가 스크롤한 만큼은 빼고 계산한다. 끄는 중·미끄러지는 중이면 바로 옮기지 않고
  // 모아 둔다(F2).
  void _restore(_Anchor a, int gen) {
    if (!mounted || gen != _restoreGen || _follow || !_scroll.hasClients) {
      return;
    }
    final dy = _items[a.id]?.globalTop();
    if (dy == null) return;
    final delta = a.dy - dy + (_userMoved - a.moved);
    if (delta.abs() < 0.5) return;
    if (_scroll.position.isScrollingNotifier.value) {
      _pendingShift += delta;
      return;
    }
    _shiftBy(delta);
  }

  // 스크롤을 [delta] 만큼 옮긴다(끝을 넘지 않게).
  void _shiftBy(double delta) {
    final p = _scroll.position;
    _jump((p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  // 이 화면이 스스로 스크롤을 옮긴다(그때 나오는 알림은 [_onScroll] 이 사용자 동작으로 보지 않음).
  void _jump(double to) {
    _jumping = true;
    try {
      _scroll.jumpTo(to);
    } finally {
      _jumping = false;
    }
  }

  // 스크롤 알림으로 "맨 아래 따라가기"를 켜고 끄며, 멈출 때 모아 둔 되돌리기를 적용한다.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || _jumping) return false;
    if (n is ScrollUpdateNotification) {
      _userMoved += n.scrollDelta ?? 0;
      _follow = n.metrics.pixels <= _atBottomSlack;
    } else if (n is ScrollEndNotification) {
      _follow = n.metrics.pixels <= _atBottomSlack;
      if (_follow) {
        _pendingShift = 0;
      } else if (_pendingShift != 0) {
        // 알림을 보내는 도중에 스크롤을 옮기지 않도록 다음 그림 뒤에 적용한다.
        WidgetsBinding.instance.addPostFrameCallback((_) => _applyPending());
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
    return false;
  }

  void _applyPending() {
    if (!mounted || !_scroll.hasClients) return;
    if (_follow) {
      _pendingShift = 0;
      return;
    }
    // 그새 다시 끌기 시작했으면 다음 멈춤까지 더 모아 둔다.
    if (_scroll.position.isScrollingNotifier.value) return;
    final d = _pendingShift;
    _pendingShift = 0;
    if (d.abs() >= 0.5) _shiftBy(d);
  }

  // 맨 아래로 간다: 예약된 되돌리기를 취소하고, 그린 뒤에도 높이 추정이 바로잡히며 떠 있으면 몇 그림 동안
  // 다시 맞춘다(한 번의 jumpTo(0) 로는 4~25px 떠 있을 수 있었음, F1).
  void _toBottom() {
    _follow = true;
    _restoreGen++;
    _pendingShift = 0;
    if (!_scroll.hasClients) return;
    _jump(0);
    _settleBottom(++_bottomGen, _bottomTries, force: true);
  }

  // 그린 뒤 맨 아래(0)가 아니면 다시 맞춘다. [force] 가 아니면(새 글이 온 때) 사용자가 끄는 중·미끄러지는
  // 중에는 건드리지 않는다(F2).
  void _settleBottom(int gen, int left, {required bool force}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _bottomGen || !_follow || !_scroll.hasClients) {
        return;
      }
      final p = _scroll.position;
      if (p.pixels <= p.minScrollExtent) return;
      if (!force && p.isScrollingNotifier.value) return;
      _jump(p.minScrollExtent);
      if (left > 1) _settleBottom(gen, left - 1, force: force);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 맨 아래 맞추기를 다시 해 보는 그림 수 한도.
  static const int _bottomTries = 6;

  // 그린 뒤 한 번 다시 계산한다(만료된 글의 참조를 버리고 링·타이머를 맞춤). 한 그림에 한 번만 예약.
  void _dropStaleAfterFrame(RoomController c) {
    if (_staleScheduled) return;
    _staleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _staleScheduled = false;
      if (mounted) c.recompute();
    });
  }

  /// 사용자가 스크롤을 이만큼 안쪽에서 멈추면 맨 아래를 보고 있다고 본다.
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
        // 보내면 맨 아래로 가고 따라가기를 켠다(엔진이 돌려주기 전에 알린 변경으로 예약된 되돌리기도 취소).
        _toBottom();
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

  // 사진 고르기 → 준비 → 화면 6(S7). 한 번에 하나.
  bool _picking = false;

  Future<void> _pickPhoto() async {
    final scope = PairingScope.of(context);
    final picker = scope.plugins.photos;
    final photos = scope.photos;
    final c = _c;
    if (picker == null || photos == null || c == null || _picking) return;
    _picking = true;
    try {
      final Uint8List? picked;
      try {
        // 시스템 사진 고르기 창이 떠 있는 동안 찍은 캡처는 알리지 않는다(내 보관함 화면 — S9b 넓은 검정 3번).
        picked = await whileVisibleRoomSuspended(picker.pick);
      } on PhotoPrepareException {
        rethrow;
      } catch (_) {
        throw const PhotoPrepareException('pick');
      }
      if (picked == null || !mounted) {
        if (picked != null) wipe(picked);
        return;
      }
      final PreparedPhoto prepared;
      try {
        prepared = await preparePhoto(picked);
      } on PhotoPrepareException {
        rethrow;
      } catch (_) {
        // isolate 가 죽음(메모리 부족 등 RemoteError) 같은 예상 못 한 오류도 "보낼 수 없어요" 한 줄로.
        throw const PhotoPrepareException('format');
      } finally {
        wipe(picked);
      }
      if (!mounted) {
        wipe(prepared.jpeg);
        return;
      }
      setState(() => _notice = null);
      final sent = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PhotoSendScreen(
            photo: prepared,
            ttl: c.roomTtl,
            send: () => photos.sendPhoto(widget.roomId, prepared),
          ),
        ),
      );
      if (sent == true && mounted) {
        unawaited(c.reload());
        _toBottom();
      }
    } on PhotoPrepareException {
      if (mounted) {
        setState(() {
          _notice = _Notice.photoUnsupported;
          _noticeFor = _text.text;
        });
      }
    } finally {
      _picking = false;
    }
  }

  void _openPhoto(ChatMessage m) {
    final c = _c;
    final photos = PairingScope.of(context).photos;
    if (c == null || photos == null) return;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              PhotoViewScreen(room: c, messageId: m.id, photos: photos),
        ),
      ),
    );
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
                    // 이름을 누르면 상대 메뉴(안전 번호·차단, S11a).
                    child: ContactMenuTarget(
                      roomId: widget.roomId,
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
                  ),
                  _ringButton(
                    l10n,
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

  // 머리 링: 누르면 시간 바꾸기 시트(S8). 대화 기능이 없거나 더 보낼 수 없는 방이면 누를 수 없다.
  Widget _ringButton(AppLocalizations l10n, {required Widget child}) {
    final c = _c;
    final can = c != null && c.loaded && c.room != null && !c.peerGone;
    // 화면 읽기: 누를 수 있으면 "버튼, 사라지는 시간 바꾸기"(링 남은 시간이 있으면 함께, S8 넓은 검정 11번).
    return Semantics(
      button: can,
      label: can ? l10n.timerSheetTitle : null,
      onTapHint: can ? l10n.timerSheetTitle : null,
      child: GestureDetector(
        key: const Key('room.timer'),
        behavior: HitTestBehavior.opaque,
        onTap: can ? () => unawaited(_openTimerSheet(c)) : null,
        child: SizedBox.square(dimension: AppShape.minTap, child: child),
      ),
    );
  }

  Future<void> _openTimerSheet(RoomController c) async {
    final room = c.room;
    if (room == null) return;
    // 시트는 방 상태를 따라간다: 열어 둔 사이 상대 수락·요청이 오면 "지금"·막힘이 바로 바뀐다(S8 넓은 검정 7번).
    // 더 보낼 수 없게 되면 시트를 닫는다(방에 "더 보낼 수 없어요" 한 줄이 보임).
    await showTimerSheet(
      context,
      peerName: room.name,
      watch: c,
      currentTtl: () => c.roomTtl,
      busy: () => c.pendingTo != null,
      closed: () => !c.loaded || c.room == null || c.peerGone,
      onRequest: c.requestTimer,
    );
  }

  // 요청 줄의 [수락]·[거절]·[취소]: 보내는 동안 버튼을 끄고, 보내지 못했으면(세션 없음·저장 실패) 입력 줄 위에
  // 안내 한 줄(S8 넓은 검정 6번). 그사이 요청이 사라졌거나(noRequest) 더 보낼 수 없게 됐으면 다시 읽은 화면이
  // 그대로 알려 주므로 따로 쓰지 않는다.
  bool _timerActing = false;

  Future<void> _timerLineAction(Future<TimerResult> Function() action) async {
    if (_timerActing) return;
    setState(() => _timerActing = true);
    TimerResult r;
    try {
      r = await action();
    } catch (_) {
      r = TimerResult.unavailable;
    }
    if (!mounted) return;
    setState(() {
      _timerActing = false;
      if (r == TimerResult.unavailable) {
        _notice = _Notice.timerFailed;
        _noticeFor = _text.text;
      } else if (_notice == _Notice.timerFailed) {
        _notice = null;
      }
    });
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
    // 메시지 id → 목록 위치. 새 글이 끼거나 빠져도 기존 줄을 다시 만들지 않고 옮겨 쓰게 해서(높이 추정 오차를
    // 줄임, F1) 자리 지키기가 정확해진다.
    final indexOf = <String, int>{
      for (var k = 0; k < n; k++) messages[k].id: n - 1 - k,
    };
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: _list(context, l10n, c, messages, now, indexOf),
    );
  }

  Widget _list(
    BuildContext context,
    AppLocalizations l10n,
    RoomController c,
    List<ChatMessage> messages,
    DateTime now,
    Map<String, int> indexOf,
  ) {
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
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String>) return null;
        const prefix = 'room.item.';
        final v = key.value;
        if (!v.startsWith(prefix)) return null;
        return indexOf[v.substring(prefix.length)];
      },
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
              if (m.kind == 'screenshot')
                ScreenshotLine(
                  l10n.screenshotLine(c.room?.name ?? ''),
                  key: ValueKey('room.msg.${m.id}'),
                )
              else if (m.kind == renamedKind)
                // 상대 이름 바뀜(S11a, (제안)): 가운데 작은 회색 한 줄. 누를 수 없고 시간이 지나면 사라진다.
                SystemLine(
                  l10n.roomPeerRenamed(m.renamedFrom ?? '', m.renamedTo ?? ''),
                  key: ValueKey('room.renamed.${m.id}'),
                  vertical: AppSpace.s4,
                )
              else if (m.kind == 'photo')
                PhotoBubble(
                  key: ValueKey('room.msg.${m.id}'),
                  messageId: m.id,
                  photo: m.photo,
                  service: PairingScope.of(context).photos,
                  label: l10n.previewPhoto,
                  opacity: c.opacityOf(m),
                  onTap: () => _openPhoto(m),
                  onLongPress: m.fromMe ? (r) => _openMenu(m, r) : null,
                  longPressHint: m.fromMe
                      ? (c.peerGone
                            ? l10n.roomDeleteThisDevice
                            : l10n.roomDeleteForEveryone)
                      : null,
                )
              else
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

  // + 버튼을 보일지(S7): 사진 플러그인과 사진 기능이 다 있을 때.
  bool get _canPhoto {
    final scope = PairingScope.of(context);
    return scope.plugins.photos != null && scope.photos != null;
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
    final pendingTo = c.pendingTo;
    return [
      if (pendingTo != null)
        TimerRequestLine(
          key: const Key('room.timerLine'),
          to: pendingTo,
          fromMe: c.pendingFromMe,
          peerName: c.room?.name ?? '',
          onAccept: _timerActing
              ? null
              : () => unawaited(_timerLineAction(c.acceptTimer)),
          onDecline: _timerActing
              ? null
              : () => unawaited(_timerLineAction(c.declineTimer)),
          onCancel: _timerActing
              ? null
              : () => unawaited(_timerLineAction(c.cancelTimer)),
        ),
      if (notice != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: SystemLine(
            switch (notice) {
              _Notice.tooLong => l10n.roomTooLong,
              _Notice.unavailable => l10n.roomSendUnavailable,
              _Notice.photoUnsupported => l10n.photoUnsupported,
              _Notice.timerFailed => l10n.timerFailed,
            },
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
        onPhoto: _canPhoto ? () => unawaited(_pickPhoto()) : null,
        photoLabel: l10n.previewPhoto,
      ),
    ];
  }
}

/// 화면 위치를 적어 둔 말풍선 하나.
class _Anchor {
  const _Anchor(this.id, this.dy, this.moved);

  final String id;
  final double dy;

  /// 적을 때의 사용자 스크롤 누계([_RoomScreenState._userMoved]).
  final double moved;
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
