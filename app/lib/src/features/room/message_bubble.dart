// 말풍선(디자인 화면 5). 받은 것 = 왼쪽 회색 바탕·진한 글자, 보낸 것 = 오른쪽 진한 바탕·흰 글자.
// 네 모서리 같은 둥글기, 꼬리·이름·시각·체크 없음. 최대 너비는 화면의 75%.
// 흐림은 말풍선 전체(바탕 + 글자)에 불투명도로 준다(읽기에는 영향 없음).
// 글은 선택·복사할 수 없다(Text 만 씀). 받은 말풍선은 길게 눌러도 아무것도 없다.

import 'package:flutter/widgets.dart';

import '../../ui/tokens.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.text,
    required this.fromMe,
    this.opacity = 1.0,
    this.onLongPress,
    this.longPressHint,
  });

  /// 말풍선 글.
  final String text;

  /// 내가 보낸 것(오른쪽·진한 바탕).
  final bool fromMe;

  /// 불투명도(1.0 = 흐림 없음).
  final double opacity;

  /// 길게 누르면 말풍선의 화면 위 사각형을 넘겨준다(내 말풍선만, 지우기 메뉴).
  final ValueChanged<Rect>? onLongPress;

  /// 화면 읽기에 알릴 길게 누르기 동작 이름.
  final String? longPressHint;

  @override
  Widget build(BuildContext context) {
    final maxWidth =
        MediaQuery.sizeOf(context).width * AppShape.bubbleMaxWidthFactor;
    Widget bubble = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fromMe ? AppColors.ink : AppColors.fill,
          borderRadius: BorderRadius.circular(AppShape.bubbleRadius),
        ),
        child: Padding(
          padding: AppShape.bubblePadding,
          child: Text(
            text,
            style: AppText.body.copyWith(
              color: fromMe ? AppColors.onInk : AppColors.ink,
            ),
          ),
        ),
      ),
    );
    if (opacity < 1.0) bubble = Opacity(opacity: opacity, child: bubble);
    final onLong = onLongPress;
    if (onLong == null) return bubble;
    return Builder(
      builder: (context) {
        void open() {
          final box = context.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return;
          onLong(box.localToGlobal(Offset.zero) & box.size);
        }

        // 길게 누르기 동작과 그 이름은 이 Semantics 가 알린다. GestureDetector 의 화면 읽기 정보는 빼야 동작
        // 이름(hint)이 덮어쓰이지 않는다.
        return Semantics(
          container: true,
          onLongPressHint: longPressHint,
          onLongPress: open,
          child: GestureDetector(
            excludeFromSemantics: true,
            onLongPress: open,
            child: bubble,
          ),
        );
      },
    );
  }
}
