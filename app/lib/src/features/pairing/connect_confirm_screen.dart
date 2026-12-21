// 초대 흐름 I3: "○○님과 연결할까요?" 디자인 `contact-invite-flow-english`·`contact-초대흐름-한국어` 세 번째.
//
// 가운데: 두 원(상대 첫 글자 검정 원 — 가는 선 — 내 첫 글자 회색 원) + 큰 글 + 회색 두 줄.
// 아래: 강조 버튼 "연결하기", 글자 버튼 "나중에", 실패하면 그 아래 작은 한 줄.
// - 연결하기: 버튼을 끄고 → (초대 카드면 claim) → X3DH·hello → 저장 → 보내기 → 방(I4).
// - 나중에: 아무것도 보내지 않고(claim 도 안 함) 대화 목록으로. 같은 링크를 24시간 안에 다시 열 수 있다.
// 첫 글자는 이름의 첫 글자 묶음(grapheme)을 그대로(대소문자 바꾸지 않음).
// - 화면을 떠나면(연결했든, "나중에"·뒤로든) 카드의 상대 배달 토큰을 메모리에서 0으로 덮는다(최선 노력,
//   연결 중이면 연결이 끝난 뒤. 연결에 쓴 토큰은 이미 DB 에 저장됨, S5 넓은 검정 11번).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../crypto/card.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';
import '../../ui/widgets/text_button_plain.dart';
import 'pairing_scope.dart';
import 'pairing_service.dart';

/// 이름의 첫 글자 묶음(없으면 빈 글자).
String initialOf(String name) =>
    name.characters.isEmpty ? '' : name.characters.first;

class ConnectConfirmScreen extends StatefulWidget {
  const ConnectConfirmScreen({super.key, required this.card});

  final ContactCard card;

  @override
  State<ConnectConfirmScreen> createState() => _ConnectConfirmScreenState();
}

class _ConnectConfirmScreenState extends State<ConnectConfirmScreen> {
  String _myName = '';
  bool _busy = false;
  PairingError? _error;

  /// 진행 중인 연결(끝나면 완료). 화면을 닫을 때 토큰을 지우기 전에 기다린다.
  Completer<void>? _inFlight;

  @override
  void initState() {
    super.initState();
    PairingScope.of(context).backend.myName().then((n) {
      if (mounted) setState(() => _myName = n);
    }, onError: (Object _) {});
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final backend = PairingScope.of(context).backend;
    final done = _inFlight = Completer<void>();
    try {
      final roomId = await backend.connect(widget.card);
      if (!mounted) return;
      await openRoom(context, roomId, replace: true);
    } on PairingException catch (e) {
      if (mounted) setState(() => _error = e.error);
    } catch (_) {
      if (mounted) setState(() => _error = PairingError.network);
    } finally {
      done.complete();
      if (identical(_inFlight, done)) _inFlight = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    final token = widget.card.token;
    final f = _inFlight;
    if (f == null) {
      token.destroy();
    } else {
      unawaited(f.future.whenComplete(token.destroy));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final err = switch (_error) {
      null => '',
      PairingError.linkUsed => l10n.linkUsed,
      PairingError.network => l10n.registerFailed,
      PairingError.invalid => l10n.codeInvalid,
      PairingError.storage => l10n.registerSaveFailed,
    };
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
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _Initial(
                          key: const Key('confirm.peerInitial'),
                          text: initialOf(widget.card.name),
                          dark: true,
                        ),
                        const SizedBox(width: AppSpace.s8),
                        Container(width: 20, height: 1, color: AppColors.line),
                        const SizedBox(width: AppSpace.s8),
                        _Initial(
                          key: const Key('confirm.myInitial'),
                          text: initialOf(_myName),
                          dark: false,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.s32),
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.connectTitle(widget.card.name),
                        key: const Key('confirm.title'),
                        textAlign: TextAlign.center,
                        style: AppText.title.copyWith(fontSize: 20),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s12),
                    Text(
                      l10n.connectBody,
                      textAlign: TextAlign.center,
                      style: AppText.sub,
                    ),
                    const Spacer(),
                    const SizedBox(height: AppSpace.s24),
                    PrimaryButton(
                      key: const Key('confirm.connect'),
                      label: l10n.connect,
                      onPressed: _busy ? null : _connect,
                    ),
                    const SizedBox(height: AppSpace.s8),
                    Center(
                      child: TextButtonPlain(
                        key: const Key('confirm.notNow'),
                        label: l10n.notNow,
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpace.s12,
                        ),
                        child: Text(
                          err,
                          key: const Key('confirm.error'),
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

class _Initial extends StatelessWidget {
  const _Initial({super.key, required this.text, required this.dark});

  final String text;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: dark ? AppColors.ink : AppColors.fill,
      ),
      child: Text(
        text,
        maxLines: 1,
        style: AppText.bodyStrong.copyWith(
          color: dark ? AppColors.onInk : AppColors.ink,
        ),
      ),
    );
  }
}
