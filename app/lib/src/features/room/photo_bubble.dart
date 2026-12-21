// 사진 말풍선(S7, 디자인 `contact-v2-2-대화-사진` 첫째 화면).
//
// - 크기(제안): 너비 = 화면의 50%(디자인 약 141/277), 높이 = 너비 × 세로/가로 를 너비의 0.75~1.33배로 자름. 사진은
//   cover 로 채우고 네 모서리는 글 말풍선과 같은 둥글기. 꼬리·테두리 없음.
// - 받기 전·받을 수 없음은 같은 크기의 회색 상자(제안). 누르면 사진 보기(사진이 있을 때만), 내 사진을 길게 누르면 글과
//   같은 지우기 메뉴. 흐림은 글 말풍선과 같다.
// - 사진은 [PhotoService.open] 으로 그때그때 메모리에서 푼다(디스크에 평문 없음). 화면 크기에 맞게 줄여
//   디코드하고(ResizeImage), 말풍선이 사라지면(만료·지우기·방 나가기) 이미지 캐시에서 빼고 바이트를 0으로 덮는다.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../crypto/bytes.dart';
import '../../ui/tokens.dart';
import '../photo/photo_service.dart';
import 'chat_service.dart';

/// 사진 말풍선 너비(화면 너비에 곱함, 제안).
const double photoBubbleWidthFactor = 0.5;

/// 사진 말풍선 높이 ÷ 너비의 범위(제안).
const double photoBubbleMinAspect = 0.75;
const double photoBubbleMaxAspect = 4 / 3;

/// [photo] 를 [width] 너비로 그릴 때의 높이.
double photoBubbleHeight(double width, ChatPhoto? photo) {
  if (photo == null || photo.width <= 0) return width;
  final a = (photo.height / photo.width).clamp(
    photoBubbleMinAspect,
    photoBubbleMaxAspect,
  );
  return width * a;
}

class PhotoBubble extends StatefulWidget {
  const PhotoBubble({
    super.key,
    required this.messageId,
    required this.photo,
    required this.service,
    required this.label,
    this.opacity = 1.0,
    this.onTap,
    this.onLongPress,
    this.longPressHint,
  });

  final String messageId;

  /// 크기·받음 여부. null 이면 메타를 읽지 못한 것(회색 상자).
  final ChatPhoto? photo;

  /// 사진 풀기. null 이면 늘 회색 상자.
  final PhotoService? service;

  /// 화면 읽기 이름표("Photo").
  final String label;
  final double opacity;

  /// 누르면(사진이 있을 때만 부름).
  final VoidCallback? onTap;

  /// 길게 누르면 말풍선 사각형(내 사진만, 지우기 메뉴).
  final ValueChanged<Rect>? onLongPress;
  final String? longPressHint;

  @override
  State<PhotoBubble> createState() => PhotoBubbleState();
}

class PhotoBubbleState extends State<PhotoBubble> {
  Uint8List? _bytes;
  ImageProvider? _provider;
  int _loadGen = 0;
  double _decodeWidth = 0;

  /// 지금 그리는 이미지(시험용: 캐시에서 빠지는지 본다).
  ImageProvider? get provider => _provider;

  bool get _wantImage =>
      (widget.photo?.ready ?? false) && widget.service != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mq = MediaQuery.of(context);
    _decodeWidth = mq.size.width * photoBubbleWidthFactor * mq.devicePixelRatio;
    if (_wantImage && _bytes == null) _load();
  }

  @override
  void didUpdateWidget(PhotoBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId || !_wantImage) _drop();
    if (_wantImage && _bytes == null) _load();
  }

  void _load() {
    final gen = ++_loadGen;
    final service = widget.service;
    if (service == null) return;
    unawaited(
      service.open(widget.messageId).then((b) {
        if (b == null) return;
        if (!mounted || gen != _loadGen || !_wantImage) {
          wipe(b);
          return;
        }
        final w = _decodeWidth.round();
        setState(() {
          _bytes = b;
          _provider = ResizeImage(
            MemoryImage(b),
            width: w < 1 ? null : w,
            policy: ResizeImagePolicy.fit,
          );
        });
      }),
    );
  }

  // 이미지 캐시에서 빼고 바이트를 0으로 덮는다.
  void _drop() {
    _loadGen++;
    final p = _provider;
    final b = _bytes;
    _provider = null;
    _bytes = null;
    if (p != null) unawaited(p.evict());
    if (b != null) wipe(b);
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width * photoBubbleWidthFactor;
    final height = photoBubbleHeight(width, widget.photo);
    final p = _provider;
    Widget box = ClipRRect(
      borderRadius: BorderRadius.circular(AppShape.bubbleRadius),
      child: SizedBox(
        width: width,
        height: height,
        child: p == null
            ? const ColoredBox(color: AppColors.fill)
            : Image(
                image: p,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) =>
                    const ColoredBox(color: AppColors.fill),
              ),
      ),
    );
    if (widget.opacity < 1.0) {
      box = Opacity(opacity: widget.opacity, child: box);
    }
    final tap = p == null ? null : widget.onTap;
    final onLong = widget.onLongPress;
    return Builder(
      builder: (context) {
        void open() {
          if (onLong == null) return;
          final r = context.findRenderObject();
          if (r is! RenderBox || !r.hasSize) return;
          onLong(r.localToGlobal(Offset.zero) & r.size);
        }

        return Semantics(
          container: true,
          image: true,
          button: tap != null,
          label: widget.label,
          onTap: tap,
          onLongPressHint: onLong == null ? null : widget.longPressHint,
          onLongPress: onLong == null ? null : open,
          child: GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            onLongPress: onLong == null ? null : open,
            child: box,
          ),
        );
      },
    );
  }
}
