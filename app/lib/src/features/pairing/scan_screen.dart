// (제안) 친구 QR 찍기 화면. 디자인에 없는 꼭 필요한 작은 화면이라 v2 스타일로 최소만:
// 뒤로 + 카메라 미리보기(둥근 모서리) + 아래 회색 한 줄 안내. 결과는 같은 자리의 한 줄로 바꿔 보인다.
// 카메라 권한이 없으면 "설정에서 카메라를 허용해 주세요" 한 줄(설정 바로 열기는 플러그인이 더 필요해 넣지 않음).
//
// 한 번에 코드 하나만 처리한다(처리 중에 들어온 감지는 버림). 결과가 오류면 다시 찍을 수 있다.
// 판정: 쓸 수 없음 → 한 줄 / 내 코드 → 한 줄(아무것도 보내지 않음) / 이미 친구 → 그 방으로 /
// QR 카드(kind 0x01) → 확인 없이 바로 연결 후 방으로("찍으면 바로 연결") / 초대 카드(kind 0x02) → I3 확인.

import 'package:flutter/material.dart';

import '../../crypto/card.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import 'connect_confirm_screen.dart';
import 'pairing_scope.dart';
import 'pairing_service.dart';

enum _Line { hint, invalid, own, denied, linkUsed, failed, saveFailed }

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  bool _busy = false;
  _Line _line = _Line.hint;

  Future<void> _onCode(String text) async {
    if (_busy || !mounted) return;
    _busy = true;
    final backend = PairingScope.of(context).backend;
    try {
      final c = await backend.check(text);
      if (!mounted) return;
      switch (c) {
        case CardInvalid():
          setState(() => _line = _Line.invalid);
        case CardOwn():
          setState(() => _line = _Line.own);
        case CardKnownFriend(:final roomId):
          await openRoom(context, roomId, replace: true);
          return;
        case CardFresh(:final card) when card.kind == CardKind.invite:
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => ConnectConfirmScreen(card: card),
            ),
          );
          return;
        case CardFresh(:final card):
          final roomId = await backend.connect(card);
          if (!mounted) return;
          await openRoom(context, roomId, replace: true);
          return;
      }
    } on PairingException catch (e) {
      if (mounted) {
        setState(
          () => _line = switch (e.error) {
            PairingError.linkUsed => _Line.linkUsed,
            PairingError.invalid => _Line.invalid,
            PairingError.storage => _Line.saveFailed,
            PairingError.network => _Line.failed,
          },
        );
      }
    } catch (_) {
      if (mounted) setState(() => _line = _Line.failed);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = PairingScope.of(context);
    final text = switch (_line) {
      _Line.hint => l10n.scanHint,
      _Line.invalid => l10n.codeInvalid,
      _Line.own => l10n.codeOwn,
      _Line.denied => l10n.cameraDenied,
      _Line.linkUsed => l10n.linkUsed,
      _Line.failed => l10n.registerFailed,
      _Line.saveFailed => l10n.registerSaveFailed,
    };
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(left: AppSpace.s12, top: AppSpace.s4),
                child: BackButtonPlain(),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.screenH),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.sheetTopRadius),
                  child: ColoredBox(
                    color: AppColors.fill,
                    child: _line == _Line.denied
                        ? const SizedBox.expand()
                        : scope.plugins.scanner.build(
                            onCode: _onCode,
                            onDenied: () {
                              if (mounted) {
                                setState(() => _line = _Line.denied);
                              }
                            },
                          ),
                  ),
                ),
              ),
            ),
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screenH,
                  0,
                  AppSpace.screenH,
                  AppSpace.s32,
                ),
                child: Text(
                  text,
                  key: const Key('scan.line'),
                  textAlign: TextAlign.center,
                  style: _line == _Line.hint ? AppText.sub : AppText.error,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
