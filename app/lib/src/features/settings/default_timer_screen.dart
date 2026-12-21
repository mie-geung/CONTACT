// "새 대화 기본 시간"(S8). 디자인에는 설정의 한 행("새 대화 기본 시간 · 24시간 >")만 있고 누른 뒤 화면은 없어
// v2 모양으로 만든 (제안) 화면이다: 뒤로 + 제목 + 세 줄(1시간/24시간/7일, 고른 줄 오른쪽에 작은 체크) + 회색 한 줄
// "내 QR·초대 링크로 새로 연결하는 대화에 적용돼요."(친구의 QR 을 찍어 시작한 대화는 친구가 정한 시간 — PROTOCOL
// 5·7장, S8 넓은 검정 8번). 고르면 바로 저장한다(이미 있는 방·이미 만든 카드는 그대로). 빠르게 여러 번 고르면
// 저장을 차례로 하고, 실패하면 실제로 저장된 값을 다시 읽어 보인다(S8 넓은 검정 12번).
// S11 설정 화면이 이 화면을 연결한다. 이 단계는 화면과 저장만.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repos/settings_repo.dart';
import '../../data/storage.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../timer/timer_state.dart';

/// 새 대화 기본 시간이 없을 때(24시간).
const int fallbackDefaultTtl = 86400;

/// 새 대화 기본 시간 저장소(화면 시험은 가짜).
abstract interface class DefaultTimerStore {
  /// 지금 값(초). 없거나 이상하면 [fallbackDefaultTtl].
  Future<int> load();

  /// 저장.
  Future<void> save(int ttl);
}

/// settings 표(`default_ttl`)에 둔다. 친구 연결(카드 만들기)이 같은 키를 읽는다.
class SettingsDefaultTimerStore implements DefaultTimerStore {
  SettingsDefaultTimerStore(this._s);

  final Storage _s;

  @override
  Future<int> load() async {
    final v = await _s.settings.getInt(SettingKeys.defaultTtl);
    return v != null && timerTtls.contains(v) ? v : fallbackDefaultTtl;
  }

  @override
  Future<void> save(int ttl) async {
    if (!timerTtls.contains(ttl)) throw ArgumentError.value(ttl, 'ttl');
    await _s.settings.setInt(SettingKeys.defaultTtl, ttl);
  }
}

class DefaultTimerScreen extends StatefulWidget {
  const DefaultTimerScreen({super.key, required this.store});

  final DefaultTimerStore store;

  @override
  State<DefaultTimerScreen> createState() => _DefaultTimerScreenState();
}

class _DefaultTimerScreenState extends State<DefaultTimerScreen> {
  int? _ttl;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    int v;
    try {
      v = await widget.store.load();
    } catch (_) {
      v = fallbackDefaultTtl;
    }
    if (mounted) setState(() => _ttl = v);
  }

  // 저장을 한 줄로(앞 저장이 늦게 끝나 뒤 값을 덮지 않게).
  Future<void> _saving = Future<void>.value();

  // 마지막으로 고른 차례(늦게 끝난 앞 저장이 화면을 되돌리지 않게).
  int _seq = 0;

  Future<void> _pick(int ttl) {
    final seq = ++_seq;
    setState(() {
      _ttl = ttl;
      _failed = false;
    });
    return _saving = _saving.then((_) => _save(ttl, seq));
  }

  Future<void> _save(int ttl, int seq) async {
    try {
      await widget.store.save(ttl);
      return;
    } catch (_) {}
    // 그 뒤에 또 골랐으면 그 저장이 결과를 정한다.
    if (seq != _seq) return;
    // 실패: 실제로 저장된 값을 다시 읽어 보인다(읽기도 실패하면 기본값).
    int stored;
    try {
      stored = await widget.store.load();
    } catch (_) {
      stored = fallbackDefaultTtl;
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _failed = true;
      _ttl = stored;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ttl = _ttl;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: ListView(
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
                AppSpace.s8,
                AppSpace.screenH,
                AppSpace.s16,
              ),
              child: Text(
                l10n.defaultTimerTitle,
                key: const Key('defaultTimer.title'),
                style: AppText.title,
              ),
            ),
            if (ttl != null)
              for (final t in timerTtls) _row(l10n, t, t == ttl),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screenH,
                AppSpace.s16,
                AppSpace.screenH,
                0,
              ),
              child: Text(
                _failed ? l10n.defaultTimerSaveFailed : l10n.defaultTimerNote,
                key: const Key('defaultTimer.note'),
                style: _failed ? AppText.error : AppText.caption,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(AppLocalizations l10n, int t, bool selected) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        key: Key('defaultTimer.option.$t'),
        behavior: HitTestBehavior.opaque,
        onTap: selected ? null : () => unawaited(_pick(t)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
            child: Row(
              children: [
                Expanded(
                  child: Text(l10n.timerOption(ttlKey(t)), style: AppText.body),
                ),
                if (selected)
                  const Icon(
                    Icons.check,
                    key: Key('defaultTimer.check'),
                    size: 18,
                    color: AppColors.ink,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
