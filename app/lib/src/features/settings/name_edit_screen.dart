// (제안) 이름 바꾸기(S11a). 디자인에는 설정의 "내 이름 · 지윤 >" 한 줄만 있어 화면 2(이름 정하기)와 같은 모양으로
// 만들었다: 뒤로 + 제목 + 회색 설명 + 밑줄 입력 칸(지금 이름이 채워짐) + 맨 아래 강조 버튼 "저장".
// 이름 규칙·입력 거르개는 화면 2와 같다([NameInputFormatter]). 정리한 값이 규칙에 맞지 않거나 지금 이름과 같으면
// 버튼이 꺼진다. 저장하면 친구들에게 `profile` 을 보내고(차단한 사람·사라진 상대 제외) 설정으로 돌아간다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../crypto/payload.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/primary_button.dart';
import '../onboarding/name_screen.dart' show NameInputFormatter, truncateName;
import '../safety/safety_service.dart';
import 'settings_scope.dart';

class NameEditScreen extends StatefulWidget {
  const NameEditScreen({super.key});

  @override
  State<NameEditScreen> createState() => _NameEditScreenState();
}

class _NameEditScreenState extends State<NameEditScreen> {
  late final SafetyService _safety = SettingsScope.of(context).safety;
  final TextEditingController _controller = TextEditingController();
  String? _current;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    unawaited(_load());
  }

  Future<void> _load() async {
    String name;
    try {
      name = await _safety.myName();
    } catch (_) {
      name = '';
    }
    if (!mounted) return;
    setState(() {
      _current = name;
      _controller.text = truncateName(name);
    });
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  bool get _canSave {
    final cur = _current;
    if (cur == null || _busy) return false;
    final name = canonicalizeName(_controller.text);
    return isValidName(name) && name != cur;
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    NameChangeResult r;
    try {
      r = await _safety.changeName(_controller.text);
    } catch (_) {
      r = NameChangeResult.failed;
    }
    if (!mounted) return;
    if (r == NameChangeResult.saved) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _busy = false;
      _failed = r == NameChangeResult.failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const underline = UnderlineInputBorder(
      borderSide: BorderSide(color: AppColors.line),
    );
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.screenH,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 뒤로 버튼은 다른 화면처럼 왼쪽 가장자리에서 8(바깥 여백 24를 되돌림).
                    Transform.translate(
                      offset: const Offset(AppSpace.s8 - AppSpace.screenH, 0),
                      child: const Align(
                        alignment: Alignment.centerLeft,
                        child: BackButtonPlain(),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s8),
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.nameEditTitle,
                        key: const Key('nameEdit.title'),
                        style: AppText.title,
                      ),
                    ),
                    const SizedBox(height: AppSpace.s12),
                    Text(l10n.nameEditNote, style: AppText.sub),
                    const SizedBox(height: AppSpace.s48),
                    Semantics(
                      label: l10n.nameFieldLabel,
                      child: TextField(
                        key: const Key('nameEdit.field'),
                        controller: _controller,
                        enabled: _current != null,
                        maxLines: 1,
                        style: AppText.input,
                        cursorColor: AppColors.ink,
                        cursorWidth: 1.5,
                        autocorrect: false,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.done,
                        inputFormatters: const [NameInputFormatter()],
                        onSubmitted: (_) => unawaited(_save()),
                        decoration: const InputDecoration(
                          isDense: true,
                          filled: false,
                          contentPadding: EdgeInsets.only(
                            top: AppSpace.s4,
                            bottom: AppSpace.s12,
                          ),
                          border: underline,
                          enabledBorder: underline,
                          focusedBorder: underline,
                          disabledBorder: underline,
                          counterText: '',
                        ),
                      ),
                    ),
                    const Spacer(),
                    const SizedBox(height: AppSpace.s24),
                    PrimaryButton(
                      key: const Key('nameEdit.save'),
                      label: l10n.nameEditSave,
                      onPressed: _canSave ? () => unawaited(_save()) : null,
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpace.s12,
                        ),
                        child: Text(
                          _failed ? l10n.saveFailedLine : '',
                          key: const Key('nameEdit.error'),
                          textAlign: TextAlign.center,
                          style: AppText.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
