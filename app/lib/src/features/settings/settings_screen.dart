// 화면 11: 설정. 디자인 `contact-v2-3` 넷째·`contact-v2-english` 여섯째.
//
// 뒤로 + 큰 제목 "설정" → 묶음 셋(작은 회색 제목): 나(내 이름, 새 대화 기본 시간) · 안전(차단한 사람, 알림 "내용 숨김")
// · 도움(CONNECT 사용법, 개인정보 처리방침). 줄마다 왼쪽 이름, 오른쪽 회색 값 + 작은 ">".
// (제안, S11b) 안전 묶음 맨 아래 "앱 잠금" 행: 값 켬/끔, 누르면 바꿈(켤 때는 인증 한 번). 인증할 수 없는 기기면 행 아래 회색 한 줄.
// (제안) 맨 아래 묶음 하나: "모두 지우기"(확인 대화상자 → 서버 기기·기기 안 전부 지우기, S11a).
// 맨 아래 가운데 작은 회색 "CONNECT <판> · geung".
// 하위 화면에서 돌아오거나 이름·차단이 바뀌면 값을 다시 읽는다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../safety/app_lock.dart';
import '../safety/blocked_list_screen.dart';
import '../timer/timer_state.dart';
import 'default_timer_screen.dart';
import 'delete_all.dart';
import 'how_to_screen.dart';
import 'name_edit_screen.dart';
import 'notifications_screen.dart';
import 'settings_scope.dart';

/// 대화 목록 위에 설정 화면을 연다.
Future<void> openSettings(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  /// 줄 하나의 최소 높이(누르기 쉬운 48 이상, 디자인 줄 간격 약 34 + 여백).
  static const double rowHeight = 52;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final SettingsScope _scope = SettingsScope.of(context);
  StreamSubscription<void>? _sub;

  String? _name;
  int? _ttl;
  int? _blocked;
  String? _version;
  bool _versionRead = false;

  // 앱 잠금(S11b): 이 기기에서 인증할 수 있는지(모르면 null), 바꾸는 중인지.
  bool? _lockAvailable;
  bool _lockBusy = false;

  @override
  void initState() {
    super.initState();
    _sub = _scope.safety.changes.listen((_) => unawaited(_load()));
    _scope.appLock?.addListener(_lockChanged);
    unawaited(_load());
    unawaited(_readVersion());
    unawaited(_checkLock());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _scope.appLock?.removeListener(_lockChanged);
    super.dispose();
  }

  void _lockChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _checkLock() async {
    final lock = _scope.appLock;
    if (lock == null) return;
    bool ok;
    try {
      ok = await lock.canAuthenticate();
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _lockAvailable = ok);
  }

  Future<void> _toggleLock(AppLockController lock) async {
    if (_lockBusy) return;
    setState(() => _lockBusy = true);
    final r = await lock.setEnabled(!lock.enabled);
    if (!mounted) return;
    setState(() {
      _lockBusy = false;
      if (r == AppLockChange.unavailable) _lockAvailable = false;
      if (r == AppLockChange.done) _lockAvailable = true;
    });
  }

  Future<void> _readVersion() async {
    final v = await _scope.version.read();
    if (mounted) {
      setState(() {
        _version = v;
        _versionRead = true;
      });
    }
  }

  Future<void> _load() async {
    final s = _scope.safety;
    String? name;
    int? ttl;
    int? blocked;
    try {
      name = await s.myName();
    } catch (_) {}
    try {
      ttl = await s.defaultTimer.load();
    } catch (_) {}
    try {
      blocked = (await s.blocked()).length;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _name = name;
      _ttl = ttl;
      _blocked = blocked;
    });
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    await _load();
  }

  Future<void> _openPrivacy(AppLocalizations l10n) async {
    final ok = await _scope.links.open(_scope.privacyUri);
    if (!ok && mounted) showNoticeLine(context, l10n.pageOpenFailed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ttl = _ttl;
    final blocked = _blocked;
    final v = _version;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverList.list(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpace.s8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: BackButtonPlain(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.screenH,
                    AppSpace.s4,
                    AppSpace.screenH,
                    AppSpace.s8,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.settingsTitle,
                      key: const Key('settings.title'),
                      style: AppText.display,
                    ),
                  ),
                ),
                _section(l10n.settingsSectionYou),
                _row(
                  key: 'settings.name',
                  label: l10n.settingsName,
                  value: _name ?? '',
                  onTap: () => _push(const NameEditScreen()),
                ),
                _row(
                  key: 'settings.defaultTimer',
                  label: l10n.settingsDefaultTimer,
                  value: ttl == null ? '' : l10n.timerOption(ttlKey(ttl)),
                  onTap: () => _push(
                    DefaultTimerScreen(store: _scope.safety.defaultTimer),
                  ),
                ),
                _section(l10n.settingsSectionSafety),
                _row(
                  key: 'settings.blocked',
                  label: l10n.settingsBlocked,
                  value: blocked == null
                      ? ''
                      : l10n.settingsBlockedCount(blocked),
                  onTap: () => _push(const BlockedListScreen()),
                ),
                _row(
                  key: 'settings.notifications',
                  label: l10n.settingsNotifications,
                  value: l10n.settingsHideContent,
                  onTap: () => _push(const NotificationsScreen()),
                ),
                ..._appLockRows(l10n),
                _section(l10n.settingsSectionHelp),
                _row(
                  key: 'settings.howTo',
                  label: l10n.settingsHowTo,
                  onTap: () => _push(const HowToScreen()),
                ),
                _row(
                  key: 'settings.privacy',
                  label: l10n.settingsPrivacy,
                  onTap: () => _openPrivacy(l10n),
                ),
                // (제안) 맨 아래 묶음: 제목 없이 위와 띄워 한 줄.
                const SizedBox(height: AppSpace.s24),
                _row(
                  key: 'settings.deleteAll',
                  label: l10n.settingsDeleteAll,
                  chevron: false,
                  onTap: () => confirmDeleteEverything(context, _scope),
                ),
              ],
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.screenH,
                    AppSpace.s32,
                    AppSpace.screenH,
                    AppSpace.s24,
                  ),
                  child: Text(
                    !_versionRead
                        ? ''
                        : v == null
                        ? l10n.settingsFooterNoVersion
                        : l10n.settingsFooter(v),
                    key: const Key('settings.footer'),
                    textAlign: TextAlign.center,
                    style: AppText.caption,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _appLockRows(AppLocalizations l10n) {
    final lock = _scope.appLock;
    if (lock == null) return const [];
    return [
      _row(
        key: 'settings.appLock',
        label: l10n.settingsAppLock,
        value: lock.enabled ? l10n.settingsOn : l10n.settingsOff,
        chevron: false,
        onTap: () => unawaited(_toggleLock(lock)),
      ),
      if (_lockAvailable == false && !lock.enabled)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.screenH,
            0,
            AppSpace.screenH,
            AppSpace.s8,
          ),
          child: Text(
            l10n.appLockUnavailable,
            key: const Key('settings.appLock.unavailable'),
            style: AppText.caption,
          ),
        ),
    ];
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.screenH,
      AppSpace.s24,
      AppSpace.screenH,
      AppSpace.s4,
    ),
    child: Semantics(header: true, child: Text(title, style: AppText.caption)),
  );

  Widget _row({
    required String key,
    required String label,
    String value = '',
    bool chevron = true,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: Key(key),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: SettingsScreen.rowHeight,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.screenH,
              vertical: AppSpace.s8,
            ),
            child: Row(
              children: [
                Expanded(child: Text(label, style: AppText.body)),
                if (value.isNotEmpty)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(left: AppSpace.s12),
                      child: Text(
                        value,
                        key: Key('$key.value'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: AppText.sub.copyWith(color: AppColors.gray2),
                      ),
                    ),
                  ),
                if (chevron)
                  const Padding(
                    padding: EdgeInsets.only(left: AppSpace.s4),
                    child: Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: AppColors.gray2,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
