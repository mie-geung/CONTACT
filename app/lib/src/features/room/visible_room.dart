// 지금 맨 위에 보이는 화면이 어느 방인지(S9b 캡처 알림).
//
// 캡처 알림은 "방 화면 또는 그 방의 사진 보기"가 맨 위일 때만 보낸다(PLAN 2.7 — 대화 목록·설정·친구 연결에서
// 찍은 것은 알리지 않음). 그래서 앱 Navigator 의 **PageRoute(한 화면 전체) 쌓임**만 따라간다:
// - 방 화면·사진 보기는 자기 길(route)과 방 ID 를 [register] 하고, 사라질 때 [unregister] 한다.
// - 시간 바꾸기 시트(S8)·지우기 메뉴·대화 상자는 PopupRoute 라 쌓임에 넣지 않는다. 그래서 시트를 띄운 채
//   찍어도 그 아래 방이 "보이는 방"이다.
// - 맨 위 PageRoute 가 등록된 방이 아니면(대화 목록·사진 보내기 화면 등) 없음.
// - 방 화면이 시스템 사진 고르기 창을 띄운 동안은 그 길을 [suspend] 해 둔다. 그 창은 Navigator 길이 아니라서
//   맨 위는 그대로 방이지만, 그때 찍히는 것은 내 사진 보관함이라 알리지 않는다(사진 보내기 화면과 같은 까닭,
//   S9b 넓은 검정 3번).
// 방 ID 만 메모리에 들고, 아무것도 저장·로그하지 않는다.

import 'package:flutter/widgets.dart';

class VisibleRoom extends NavigatorObserver {
  // 지금 쌓여 있는 PageRoute(아래 → 위).
  final List<Route<dynamic>> _pages = [];

  // 방 화면·사진 보기가 등록한 길 → 방 ID.
  final Map<Route<dynamic>, String> _rooms = {};

  // 잠시 빼 둔 길(사진 고르기 창이 떠 있는 방).
  final Set<Route<dynamic>> _suspended = {};

  /// 지금 맨 위 화면의 방 ID. 방 화면·그 방의 사진 보기가 아니거나, 그 길을 잠시 빼 두었으면 null.
  String? get current {
    if (_pages.isEmpty) return null;
    final top = _pages.last;
    if (_suspended.contains(top)) return null;
    return _rooms[top];
  }

  /// [route] 를 잠시 "보이는 방"에서 뺀다(그 위에 Navigator 밖의 시스템 창이 떠 있음). [resume] 으로 되돌린다.
  void suspend(Route<dynamic> route) => _suspended.add(route);

  /// [suspend] 를 푼다.
  void resume(Route<dynamic> route) => _suspended.remove(route);

  /// [route] 가 방 [roomId] 를 보여 준다.
  void register(Route<dynamic> route, String roomId) {
    _rooms[route] = roomId;
    // 관찰자가 붙기 전에 쌓인 길(시험에서 home 으로 띄운 방 등)도 맨 위 판단에 넣는다.
    if (route is PageRoute && !_pages.contains(route) && route.isCurrent) {
      _pages.add(route);
    }
  }

  /// [route] 가 사라졌다(화면 dispose).
  void unregister(Route<dynamic> route) {
    _rooms.remove(route);
    _suspended.remove(route);
  }

  static bool _tracked(Route<dynamic>? r) => r is PageRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_tracked(route) && !_pages.contains(route)) _pages.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _pages.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _pages.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _pages.indexOf(oldRoute);
    if (i >= 0) {
      if (_tracked(newRoute)) {
        _pages[i] = newRoute!;
      } else {
        _pages.removeAt(i);
      }
    } else if (_tracked(newRoute)) {
      _pages.add(newRoute!);
    }
  }
}

/// 화면들이 [VisibleRoom] 을 찾는 곳(앱이 Navigator 바깥에 넣음). 없으면(시험) 등록하지 않는다.
class VisibleRoomScope extends InheritedWidget {
  const VisibleRoomScope({
    super.key,
    required this.visible,
    required super.child,
  });

  final VisibleRoom visible;

  static VisibleRoom? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VisibleRoomScope>()?.visible;

  @override
  bool updateShouldNotify(VisibleRoomScope oldWidget) =>
      !identical(visible, oldWidget.visible);
}

/// 방 화면·사진 보기가 섞어 쓰는 등록 도우미: 처음 의존성이 생길 때 등록, dispose 때 뺌.
mixin VisibleRoomRegistration<T extends StatefulWidget> on State<T> {
  VisibleRoom? _visible;
  Route<dynamic>? _route;

  /// 이 화면이 보여 주는 방 ID.
  String get visibleRoomId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_route != null) return;
    final v = VisibleRoomScope.maybeOf(context);
    final r = ModalRoute.of(context);
    if (v == null || r == null) return;
    _visible = v;
    _route = r;
    v.register(r, visibleRoomId);
  }

  /// 시스템 창(사진 고르기)을 띄우는 동안 [body] 를 부르고, 그동안은 이 화면을 보이는 방에서 뺀다.
  Future<R> whileVisibleRoomSuspended<R>(Future<R> Function() body) async {
    final v = _visible;
    final r = _route;
    if (v == null || r == null) return body();
    v.suspend(r);
    try {
      return await body();
    } finally {
      v.resume(r);
    }
  }

  @override
  void dispose() {
    final r = _route;
    if (r != null) _visible?.unregister(r);
    super.dispose();
  }
}
