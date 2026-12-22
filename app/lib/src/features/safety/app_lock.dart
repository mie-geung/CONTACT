// (제안) 앱 잠금(S11b, docs/stages/S11.md): 켜 두면 앱이 앞으로 올 때마다 Face ID·지문·기기 암호를 묻는다.
//
// 세 부분:
// - [AppLockStore]: 켜짐 여부. 기기 DB settings 표의 `app_lock`("1"). "모두 지우기"는 DB 파일째 지우므로 함께 사라진다.
// - [AppLockController]: 언제 잠그고 언제 푸는지(앱 생명주기 + 인증). 화면이 없는 순수 상태라 시험하기 쉽다.
// - [AppLockCover]: 잠긴 동안 앱 전체를 흰 화면으로 덮는 위젯. Navigator 바깥(MaterialApp.builder)에 둔다.
//
// 잠그는 때(제안):
// - 준비(Ready)되어 처음 보일 때(켜져 있으면).
// - 앱이 `hidden`·`paused`(뒤로 감)가 될 때. 뒤에 있던 시간과 상관없이.
// - `inactive`(알림 센터·제어 센터·앱 전환 화면·전화 배너)에서는 **덮개만** 보인다. 곧바로 `resumed` 로 돌아오면
//   인증 없이 걷는다. 마지막으로 그린 화면이 덮개라 앱 전환 미리보기·돌아오는 순간에 내용이 비치지 않는다.
// - 인증 창이 떠 있는 동안의 생명주기 변화는 무시한다(iOS Face ID 창은 inactive 를, Android 기기 암호 화면은
//   paused 를 만든다 — 무시하지 않으면 인증 → 잠금 → 인증이 되풀이된다).
// 푸는 때: 잠긴 채 `resumed` 가 되면 인증을 한 번 자동으로 띄운다. 실패·취소면 "잠금 풀기" 버튼(누르면 다시).
//   실패한 뒤 진짜로 뒤로 갔다(hidden·paused) 돌아오면 다시 한 번 자동으로 띄운다(S11b 넓은 검정 5번).
// - 인증이 성공했는데 그 순간 앱이 앞에 있지 않으면(홈으로 넘김) 바로 풀지 않는다. [resumeGrace] 안에 `resumed`
//   가 오면 그때 풀고(Android 기기 암호 화면·iOS Face ID 창에서 돌아오는 길), 오지 않으면 잠긴 채 두어 다음에
//   돌아올 때 다시 묻는다(넓은 검정 4번).
// - 인증이 실패하면 기기에 화면 잠금이 있는지 다시 본다. 없으면 덮개에 회색 한 줄 "화면 잠금을 먼저 설정해
//   주세요"를 보인다(넓은 검정 3번). 화면 잠금을 설정하고 돌아오면 자동 인증이 다시 떠서 풀 수 있다.
// - 덮개가 가리는 동안 Android 뒤로 버튼·뒤로 몸짓은 덮개가 받아 버린다(아래 화면이 닫히지 않게, 7번).
//
// 잠긴 동안에도 실시간·가져오기·만료·알림 지우기는 그대로 돈다(화면만 가림).
// 아무것도 로그에 찍지 않는다.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;

import '../../data/repos/settings_repo.dart';
import '../../data/storage.dart';
import '../../l10n/app_localizations.dart';
import '../../platform/app_lock_auth.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';

/// 앱 잠금 켜짐 여부 저장.
abstract interface class AppLockStore {
  Future<bool> load();
  Future<void> save(bool on);
}

/// 실제 구현: 기기 DB settings 표.
class SettingsAppLockStore implements AppLockStore {
  SettingsAppLockStore(this._s);

  final Storage _s;

  @override
  Future<bool> load() async =>
      await _s.settings.getString(SettingKeys.appLock) == '1';

  @override
  Future<void> save(bool on) async {
    if (on) {
      await _s.settings.setString(SettingKeys.appLock, '1');
    } else {
      await _s.settings.delete(SettingKeys.appLock);
    }
  }
}

/// 메모리 저장(시험·가짜 백엔드).
class MemoryAppLockStore implements AppLockStore {
  MemoryAppLockStore({this.on = false});

  bool on;

  @override
  Future<bool> load() async => on;

  @override
  Future<void> save(bool value) async => on = value;
}

/// 켜기·끄기 결과.
enum AppLockChange {
  /// 바뀜.
  done,

  /// 이 기기에서 인증할 수 없음(화면 잠금 없음).
  unavailable,

  /// 인증 실패·취소, 또는 저장 실패(그대로 둠).
  failed,
}

class AppLockController extends ChangeNotifier with WidgetsBindingObserver {
  AppLockController({
    required AppLockAuth auth,
    AppLifecycleState? Function()? lifecycle,
    this.resumeGrace = const Duration(seconds: 2),
  }) : _auth = auth,
       _lifecycle =
           lifecycle ?? (() => WidgetsBinding.instance.lifecycleState) {
    WidgetsBinding.instance.addObserver(this);
  }

  final AppLockAuth _auth;
  final AppLifecycleState? Function() _lifecycle;

  /// 인증이 성공했을 때 앱이 아직 앞에 있지 않으면, 이 시간 안에 `resumed` 가 와야 푼다(넓은 검정 4번).
  final Duration resumeGrace;

  // 인증은 성공했지만 앞으로 오기를 기다리는 중(이 동안에도 잠겨 있음).
  Timer? _grant;

  // 잠긴 채 인증이 실패했고, 확인해 보니 기기에 화면 잠금이 없음.
  bool _unavailable = false;

  /// 인증 창에 넘길 글. 덮개 위젯이 언어에 맞춰 채운다. 글이 오기 전에 자동 인증할 때가 되었으면 그때 띄운다.
  AppLockTexts Function()? get texts => _texts;
  set texts(AppLockTexts Function()? value) {
    _texts = value;
    if (value != null && _autoWaiting) {
      _autoWaiting = false;
      // 덮개의 build 중에 불릴 수 있으므로 다음 차례에.
      scheduleMicrotask(_autoUnlock);
    }
  }

  AppLockTexts Function()? _texts;

  // 자동 인증을 하려 했는데 아직 글(덮개)이 없었음.
  bool _autoWaiting = false;

  AppLockStore? _store;
  int _generation = 0;
  bool _loaded = false;
  bool _enabled = false;
  bool _locked = false;
  bool _inactiveCover = false;
  bool _authenticating = false;

  // 이번 잠금에서 자동 인증을 이미 띄웠는지(실패하면 버튼으로만 다시).
  bool _autoPrompted = false;
  bool _disposed = false;

  /// 앱 잠금이 켜져 있는지.
  bool get enabled => _enabled;

  /// 잠겨 있는지(인증해야 풀림).
  bool get locked => _locked;

  /// 인증 창이 떠 있는지.
  bool get authenticating => _authenticating;

  /// 지금 덮개가 앱을 가리는지(잠김, inactive 덮개, 켜짐 여부를 읽는 중). 캡처 알림도 이 동안 보내지 않는다.
  bool get covering =>
      _store != null && (!_loaded || _locked || _inactiveCover);

  /// 덮개에 "잠금 풀기" 버튼을 보일지.
  bool get showUnlockButton =>
      _loaded && _locked && !_authenticating && _grant == null;

  /// 덮개의 버튼 아래에 "화면 잠금을 먼저 설정해 주세요" 한 줄을 보일지(인증이 실패했고 화면 잠금이 없음).
  bool get showUnavailableHint => showUnlockButton && _unavailable;

  /// 이 기기에서 인증할 수 있는지(설정 행).
  Future<bool> canAuthenticate() => _auth.canAuthenticate();

  /// 준비된 저장소를 붙인다(준비가 끝났을 때), 또는 떼어 낸다(null — 시작 전·모두 지우기·처음부터 다시).
  /// 같은 저장소면 아무것도 하지 않는다. 바뀌면 메모리 상태를 모두 꺼짐으로 되돌리고 다시 읽는다.
  void attach(AppLockStore? store) {
    if (identical(store, _store)) return;
    _store = store;
    final gen = ++_generation;
    _loaded = false;
    _enabled = false;
    _locked = false;
    _inactiveCover = false;
    _autoPrompted = false;
    _autoWaiting = false;
    _unavailable = false;
    _cancelGrant();
    _notify();
    if (store != null) unawaited(_load(store, gen));
  }

  Future<void> _load(AppLockStore store, int gen) async {
    bool on;
    try {
      on = await store.load();
    } catch (_) {
      // 읽지 못하면 잠근 것으로 본다(켜 둔 사람의 내용이 보이지 않게). 인증하면 풀린다.
      on = true;
    }
    if (_disposed || gen != _generation) return;
    _loaded = true;
    _enabled = on;
    _locked = on;
    _notify();
    if (on && _lifecycle() == AppLifecycleState.resumed) _autoUnlock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_store == null || !_loaded || !_enabled) return;
    // 인증 창이 만든 생명주기 변화는 무시한다.
    if (_authenticating) return;
    switch (state) {
      case AppLifecycleState.inactive:
        if (!_locked && !_inactiveCover) {
          _inactiveCover = true;
          _notify();
        }
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        // 이미 잠겨 있어도(실패한 뒤) 돌아오면 다시 한 번 자동으로 묻는다.
        _autoPrompted = false;
        if (!_locked) {
          _locked = true;
          _inactiveCover = false;
          _notify();
        }
      case AppLifecycleState.resumed:
        if (_inactiveCover) {
          _inactiveCover = false;
          _notify();
        }
        if (_locked && _grant != null) {
          // 앞으로 오기 전에 성공한 인증 — 지금 푼다.
          _cancelGrant();
          _setUnlocked();
          return;
        }
        if (_locked) _autoUnlock();
      case AppLifecycleState.detached:
        break;
    }
  }

  void _autoUnlock() {
    if (_disposed || _autoPrompted || !_locked) return;
    if (_texts == null) {
      _autoWaiting = true;
      return;
    }
    _autoPrompted = true;
    unawaited(unlock());
  }

  /// 인증해서 잠금을 푼다("잠금 풀기" 버튼). 한 번에 하나만.
  Future<bool> unlock() async {
    if (!_locked) return true;
    if (_authenticating || _grant != null) return false;
    final gen = _generation;
    final ok = await _runAuth();
    if (_disposed || gen != _generation) return false;
    if (ok && _locked) {
      final now = _lifecycle();
      if (now == null || now == AppLifecycleState.resumed) {
        _setUnlocked();
        return true;
      }
      // 성공했지만 앱이 앞에 있지 않다: 잠긴 채 [resumeGrace] 동안 `resumed` 를 기다린다.
      _grant = Timer(resumeGrace, () {
        _grant = null;
        // 오지 않았다 — 다음에 돌아오면 다시 묻는다.
        _autoPrompted = false;
        _notify();
      });
      _notify();
      return ok;
    }
    if (!ok && _locked) {
      // 왜 안 풀리는지 알 수 있게: 화면 잠금이 없으면 덮개에 한 줄.
      bool can;
      try {
        can = await _auth.canAuthenticate();
      } catch (_) {
        can = false;
      }
      if (_disposed || gen != _generation) return false;
      _unavailable = !can;
    }
    _notify();
    return ok;
  }

  void _setUnlocked() {
    _locked = false;
    _inactiveCover = false;
    _unavailable = false;
    _notify();
  }

  void _cancelGrant() {
    _grant?.cancel();
    _grant = null;
  }

  // 덮개가 가리는 동안 Android 뒤로 버튼을 받아 버린다(아래 Navigator 가 방·시트를 닫지 않게).
  // 이 관찰자는 MaterialApp 보다 먼저 등록되므로(ContactApp 상태가 만들 때) 먼저 불린다.
  @override
  Future<bool> didPopRoute() async => covering;

  // Android 14+ 뒤로 몸짓(predictive back)도 같은 이유로 받아 버린다.
  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => covering;

  Future<bool> _runAuth() async {
    final t = texts?.call();
    if (t == null) return false;
    _authenticating = true;
    _notify();
    bool ok;
    try {
      ok = await _auth.authenticate(t);
    } catch (_) {
      ok = false;
    }
    _authenticating = false;
    return ok;
  }

  /// 켜기(한 번 인증에 성공해야 켜짐)·끄기(인증 없음).
  Future<AppLockChange> setEnabled(bool on) async {
    final store = _store;
    if (store == null || _authenticating) return AppLockChange.failed;
    if (on == _enabled) return AppLockChange.done;
    final gen = _generation;
    if (on) {
      if (!await canAuthenticate()) return AppLockChange.unavailable;
      final ok = await _runAuth();
      _notify();
      if (!ok || _disposed || gen != _generation) return AppLockChange.failed;
    }
    try {
      await store.save(on);
    } catch (_) {
      return AppLockChange.failed;
    }
    if (_disposed || gen != _generation) return AppLockChange.failed;
    _enabled = on;
    if (!on) {
      _locked = false;
      _inactiveCover = false;
    }
    _notify();
    return AppLockChange.done;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelGrant();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// 잠긴 동안 앱 전체를 덮는다. 아래 화면은 트리에서 빼지 않고 그리지 않을 뿐이라(Offstage) 입력 중인 글·
/// 열린 대화 상자·방 화면 상태가 그대로 남는다(녹화 가림 [CaptureCover] 와 같은 방식).
class AppLockCover extends StatefulWidget {
  const AppLockCover({
    super.key,
    required this.controller,
    required this.child,
  });

  final AppLockController controller;
  final Widget child;

  @override
  State<AppLockCover> createState() => _AppLockCoverState();
}

class _AppLockCoverState extends State<AppLockCover> {
  bool _covering = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _covering = widget.controller.covering;
  }

  @override
  void didUpdateWidget(AppLockCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _changed();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setTexts();
  }

  void _setTexts() {
    final l10n = AppLocalizations.of(context);
    widget.controller.texts = () => AppLockTexts(
      reason: l10n.appLockReason,
      androidTitle: l10n.appLockTitle,
      androidHint: l10n.appLockHint,
      androidCancel: l10n.cancel,
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final c = widget.controller.covering;
    if (c && !_covering) {
      // 키보드는 덮개 위에 따로 뜨므로 입력 칸 초점을 뺀다(글은 칸에 남음).
      FocusManager.instance.primaryFocus?.unfocus();
    }
    setState(() => _covering = c);
  }

  @override
  Widget build(BuildContext context) {
    _setTexts();
    final c = widget.controller;
    // 첫 자식 모양은 늘 같아서 덮개가 켜지고 꺼져도 앱 화면 상태가 남는다.
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _covering,
          child: ExcludeSemantics(
            excluding: _covering,
            child: TickerMode(enabled: !_covering, child: widget.child),
          ),
        ),
        if (_covering)
          Material(
            key: const Key('appLockCover'),
            color: AppColors.bg,
            child: SafeArea(
              child: c.showUnlockButton
                  ? Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.screenH,
                          0,
                          AppSpace.screenH,
                          AppSpace.s24,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PrimaryButton(
                              key: const Key('appLockCover.unlock'),
                              label: AppLocalizations.of(context).appLockUnlock,
                              onPressed: () => unawaited(c.unlock()),
                            ),
                            if (c.showUnavailableHint)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpace.s12,
                                ),
                                child: Text(
                                  AppLocalizations.of(
                                    context,
                                  ).appLockUnavailable,
                                  key: const Key('appLockCover.unavailable'),
                                  textAlign: TextAlign.center,
                                  style: AppText.sub.copyWith(
                                    color: AppColors.gray2,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}
