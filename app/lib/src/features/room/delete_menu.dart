// (제안) 모두에게서 지우기 메뉴: 내 말풍선을 길게 누르면 말풍선 바로 위(위 공간이 모자라면 아래)에 오른쪽을
// 맞춰 뜨는 작은 한 줄. 디자인에 없는 화면이라 v2 스타일로 만든다: 흰 바탕, 1px 회색 테두리, 둥글기 12,
// 그림자 없음, 높이 48(누르기 쉬운 크기). 확인 창 없음.
// 바깥을 누르거나 뒤로 가기, 또는 그 말풍선이 만료로 사라지면 닫힌다. 고르면 true 를 돌려준다.

import 'package:flutter/material.dart';

import '../../ui/tokens.dart';

/// 메뉴를 띄운다. [anchor] 는 말풍선의 화면 위 사각형, [alive] 가 false 가 되면(말풍선 만료) 닫는다
/// ([watch] 가 바뀔 때마다 확인). 골랐으면 true, 닫혔으면 false/null.
Future<bool?> showDeleteMenu(
  BuildContext context, {
  required Rect anchor,
  required String label,
  required Listenable watch,
  required bool Function() alive,
}) {
  return Navigator.of(context).push<bool>(
    _DeleteMenuRoute(
      anchor: anchor,
      label: label,
      watch: watch,
      alive: alive,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _DeleteMenuRoute extends PopupRoute<bool> {
  _DeleteMenuRoute({
    required this.anchor,
    required this.label,
    required this.watch,
    required this.alive,
    required this.barrierLabel,
  });

  final Rect anchor;
  final String label;
  final Listenable watch;
  final bool Function() alive;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final padding = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: watch,
      builder: (context, child) {
        if (!alive()) {
          // 말풍선이 만료로 사라짐: 메뉴도 닫는다(그리는 중에는 닫을 수 없어 다음 틀에).
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (isActive && isCurrent) navigator?.pop(false);
          });
          return const SizedBox.shrink();
        }
        return child!;
      },
      child: CustomSingleChildLayout(
        delegate: _MenuLayout(anchor: anchor, topLimit: padding.top),
        child: DeleteMenu(
          label: label,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ),
    );
  }
}

// 말풍선 위(모자라면 아래), 오른쪽을 말풍선 오른쪽에 맞춘다. 화면 밖으로 나가지 않게 자른다.
class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.anchor, required this.topLimit});

  final Rect anchor;
  final double topLimit;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    var top = anchor.top - AppSpace.s4 - child.height;
    if (top < topLimit) top = anchor.bottom + AppSpace.s4;
    if (top + child.height > size.height) top = size.height - child.height;
    if (top < 0) top = 0;
    var left = anchor.right - child.width;
    if (left < 0) left = 0;
    if (left + child.width > size.width) left = size.width - child.width;
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_MenuLayout old) =>
      old.anchor != anchor || old.topLimit != topLimit;
}

/// 메뉴 모양(한 줄).
class DeleteMenu extends StatelessWidget {
  const DeleteMenu({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: const Key('room.deleteMenu'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.bg,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(AppSpace.s12),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppShape.minTap),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [Flexible(child: Text(label, style: AppText.body))],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
