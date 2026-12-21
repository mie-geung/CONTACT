// 녹화 가림(S9a, (제안) 화면 — USER_TODO 1).
//
// iPhone 에서 화면 녹화·미러링·AirPlay 가 켜져 있는 동안 앱 전체를 흰 화면 + 가운데 회색 작은 한 줄로
// 가린다. 앱 전체를 감싸므로(MaterialApp.builder) 어느 화면에서든 같다.
//
// - 아래 화면은 그리지 않을 뿐 그대로 살아 있다(입력 중인 글·스크롤 위치가 녹화가 끝난 뒤에도 남음).
//   트리에서 빼지 않고 Offstage(그리지 않음) + ExcludeSemantics(화면 읽기에서 뺌)
//   + TickerMode(움직임 멈춤)로 감싼다.
// - 시작할 때 한 번, 그리고 앱이 앞으로 돌아올 때마다 "지금 녹화 중인가"를 다시 묻는다
//   (이벤트를 놓친 경우, iOS 18 에서 녹화를 켠 채 앱을 시작하면 상태가 틀리게 나오는 버그 대비).
// - 한계: 앱이 켜진 동안 녹화가 시작되면 알림이 오기 전 몇 프레임은 녹화될 수 있다. 1차 방어는
//   iOS 의 보안 칸 방식(ScreenGuard.swift)이고, 이 덮개는 그것이 통하지 않는 OS 에서의 2차 방어다.
// - Android 는 FLAG_SECURE 로 녹화가 검게 나오므로 이 덮개가 켜질 일이 없다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../platform/screen_guard.dart';
import '../tokens.dart';

class CaptureCover extends StatefulWidget {
  const CaptureCover({super.key, required this.guard, required this.child});

  /// 캡처·녹화 감시(테스트는 FakeScreenGuard).
  final ScreenGuard guard;

  /// 앱 전체 화면.
  final Widget child;

  @override
  State<CaptureCover> createState() => _CaptureCoverState();
}

class _CaptureCoverState extends State<CaptureCover>
    with WidgetsBindingObserver {
  bool _captured = false;
  StreamSubscription<ScreenGuardEvent>? _sub;

  /// 묻기 순번. 물음이 돌아오기 전에 더 새로운 이벤트가 오면 옛 답을 버린다.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
    unawaited(_recheck());
  }

  @override
  void didUpdateWidget(CaptureCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.guard, widget.guard)) {
      unawaited(_sub?.cancel());
      _listen();
      unawaited(_recheck());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_recheck());
  }

  void _listen() {
    _sub = widget.guard.events.listen(
      (event) {
        if (event case CaptureChanged(:final captured)) {
          _generation++;
          _set(captured);
        }
      },
      // 오류는 무시하고 계속 듣는다(가림 상태는 다음 이벤트·다시 묻기로 맞춰진다).
      onError: (Object _) {},
    );
  }

  Future<void> _recheck() async {
    final generation = ++_generation;
    bool value;
    try {
      value = await widget.guard.isCaptured();
    } catch (_) {
      return;
    }
    if (!mounted || generation != _generation) return;
    _set(value);
  }

  void _set(bool captured) {
    if (!mounted || captured == _captured) return;
    if (captured) {
      // 키보드는 iOS 가 따로 띄우는 창이라 가림 위로 계속 보이고, 키 누름 확대 표시가 녹화에
      // 찍힐 수 있다. 그래서 가릴 때 초점만 빼 키보드를 내린다(입력한 글은 칸에 그대로 남는다).
      FocusManager.instance.primaryFocus?.unfocus();
    }
    setState(() => _captured = captured);
  }

  @override
  Widget build(BuildContext context) {
    // 첫 자식의 모양(Offstage → ExcludeSemantics → TickerMode → 앱)은 늘 같아서
    // 가림이 켜지고 꺼져도 앱 화면의 상태가 그대로 남는다.
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _captured,
          child: ExcludeSemantics(
            excluding: _captured,
            child: TickerMode(enabled: !_captured, child: widget.child),
          ),
        ),
        if (_captured) const _CoverView(),
      ],
    );
  }
}

/// 흰 화면 + 가운데 회색 작은 한 줄. 장식·버튼 없음(v2 스타일).
class _CoverView extends StatelessWidget {
  const _CoverView();

  @override
  Widget build(BuildContext context) {
    // Material: 앱 테마의 글꼴(Inter)·기본 글자 모양을 받기 위함(이 덮개는 화면 길 바깥에 있다).
    return Material(
      key: const Key('captureCover'),
      color: AppColors.bg,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
            child: Text(
              AppLocalizations.of(context).captureCoverText,
              key: const Key('captureCover.text'),
              style: AppText.caption,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
