// 화면 7: 사진 보기(디자인 `contact-v2-2-대화-사진` 셋째).
//
// 검정 바탕, 왼쪽 위 흰 X, 가운데 위 보낸 사람 이름(받은 사진이면 상대 이름 — 방 이름, 내 사진이면 비움 (제안))과
// 시각("3:14 PM"), 오른쪽 위 이 사진이
// 사라질 때까지 남은 링(흰 선), 가운데 사진(두 손가락으로 확대, 제안), 아래 작은 회색 한 줄 "Can't be saved or shared".
// 저장·공유·길게 누르기 메뉴 없음. 캡처 막기는 앱 전체(S9a).
// 열려 있는 중 이 사진이 만료되면(만료 시각 타이머) 또는 지워지면(방 상태에서 빠짐) 바로 닫힌다. 닫힐 때 이미지 캐시를
// 모두 비우고(evict + clear + clearLiveImages) 푼 바이트를 0으로 덮는다.
// 디코드 크기는 화면의 긴 변(실제 화소) × 2(확대 여유)까지, 최대 4,000 으로 묶는다(큰 그림을 통째로 풀지 않게).

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../crypto/bytes.dart';
import '../../expiry/expiry_engine.dart' show DeadlineTimer;
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/remaining_ring.dart';
import '../room/chat_service.dart';
import '../room/room_controller.dart';
import '../room/time_label.dart';
import '../room/visible_room.dart';
import 'photo_send_screen.dart' show PhotoCloseButton;
import 'photo_service.dart';

class PhotoViewScreen extends StatefulWidget {
  const PhotoViewScreen({
    super.key,
    required this.room,
    required this.messageId,
    required this.photos,
  });

  /// 방 상태(이 사진이 아직 살아 있는지·이름·시계).
  final RoomController room;
  final String messageId;
  final PhotoService photos;

  @override
  State<PhotoViewScreen> createState() => _PhotoViewScreenState();
}

class _PhotoViewScreenState extends State<PhotoViewScreen>
    with VisibleRoomRegistration<PhotoViewScreen> {
  // 캡처 알림(S9b): 사진 보기가 맨 위여도 그 방이 "보이는 방".
  @override
  String get visibleRoomId => widget.room.roomId;

  late final DeadlineTimer _timer = DeadlineTimer(widget.room.clock);
  Uint8List? _bytes;
  ImageProvider? _image;
  bool _closed = false;
  int _decodeSide = photoViewMaxDecodeSide;

  ChatMessage? get _message {
    for (final m in widget.room.messages) {
      if (m.id == widget.messageId) return m;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    widget.room.addListener(_check);
    final m = _message;
    if (m == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _close());
      return;
    }
    _timer.arm(m.expiresAt, _check);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _decodeSide = photoViewDecodeSide(MediaQuery.of(context));
  }

  Future<void> _load() async {
    final b = await widget.photos.open(widget.messageId);
    if (b == null) {
      _close();
      return;
    }
    if (!mounted || _closed) {
      wipe(b);
      return;
    }
    setState(() {
      _bytes = b;
      _image = ResizeImage(
        MemoryImage(b),
        width: _decodeSide,
        height: _decodeSide,
        policy: ResizeImagePolicy.fit,
      );
    });
  }

  // 만료·지우기 확인: 방 상태에 없거나 만료 시각이 지났으면 닫는다.
  void _check() {
    final m = _message;
    final now = widget.room.clock.now().millisecondsSinceEpoch;
    if (m == null || m.expiresAt <= now) {
      _close();
    } else if (mounted) {
      _timer.arm(m.expiresAt, _check);
      setState(() {});
    }
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    _release();
    Navigator.of(context).maybePop();
  }

  // 이미지 캐시를 비우고 바이트를 0으로 덮는다.
  void _release() {
    final img = _image;
    final b = _bytes;
    _image = null;
    _bytes = null;
    if (img != null) unawaited(img.evict());
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    if (b != null) wipe(b);
  }

  @override
  void dispose() {
    widget.room.removeListener(_check);
    _timer.cancel();
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final m = _message;
    final now = widget.room.clock.now().millisecondsSinceEpoch;
    final alive = m != null && m.expiresAt > now && !_closed;
    final img = alive ? _image : null;
    final fraction = m == null ? 0.0 : widget.room.fractionOf(m);
    final remaining = m == null ? null : m.expiresAt - now;
    final time = m == null
        ? ''
        : DateFormat.jm(
            l10n.localeName,
          ).format(DateTime.fromMillisecondsSinceEpoch(m.sortAt));
    return Scaffold(
      backgroundColor: AppColors.photoBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
              child: Row(
                children: [
                  PhotoCloseButton(
                    key: const Key('photoView.close'),
                    label: l10n.photoClose,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          // 내 사진에 상대 이름이 보이면 상대가 보낸 것처럼 읽혀 비운다 (제안).
                          (m?.fromMe ?? false)
                              ? ''
                              : widget.room.room?.name ?? '',
                          key: const Key('photoView.name'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.heading.copyWith(
                            color: AppColors.onInk,
                          ),
                        ),
                        Text(
                          time,
                          key: const Key('photoView.time'),
                          maxLines: 1,
                          style: AppText.caption.copyWith(
                            color: AppColors.gray2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox.square(
                    dimension: AppShape.minTap,
                    child: Center(
                      child: RemainingRing(
                        key: const Key('photoView.ring'),
                        size: AppShape.headerRingSize,
                        fraction: fraction,
                        onDark: true,
                        semanticsLabel: l10n.ringLabel,
                        semanticsValue: remaining == null || remaining <= 0
                            ? null
                            : remainingText(remaining, l10n),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: img == null
                  ? const SizedBox.expand()
                  : InteractiveViewer(
                      minScale: 1,
                      maxScale: 4,
                      child: Center(
                        child: Image(
                          key: const Key('photoView.image'),
                          image: img,
                          fit: BoxFit.contain,
                          width: double.infinity,
                          gaplessPlayback: true,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.screenH,
                vertical: AppSpace.s32,
              ),
              child: Text(
                l10n.photoViewNotice,
                key: const Key('photoView.notice'),
                textAlign: TextAlign.center,
                style: AppText.caption.copyWith(color: AppColors.gray2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 보기 화면 디코드 크기의 최대(px). 받은 사진은 긴 변 4,000 이하만 받아들인다.
const int photoViewMaxDecodeSide = 4000;

/// 보기 화면에서 사진을 풀 크기(긴 변, px): 화면 긴 변(실제 화소) × 2(확대 여유), 최대 [photoViewMaxDecodeSide].
int photoViewDecodeSide(MediaQueryData mq) {
  final longest = mq.size.longestSide * mq.devicePixelRatio * 2;
  final v = longest.round();
  if (v < 1) return photoViewMaxDecodeSide;
  return v > photoViewMaxDecodeSide ? photoViewMaxDecodeSide : v;
}
