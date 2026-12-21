// 화면 4: 친구 연결. 디자인 `contact-v2-1` 네 번째.
//
// 뒤로 → 왼쪽 큰 제목 "친구 연결" → 회색 부제 → 가운데 내 QR(둥근 점·둥근 눈) → 내 이름 → 아래 강조 버튼
// "친구 QR 찍기" → 글자 버튼 "초대 링크 보내기" → (실패하면) 작은 한 줄.
// - QR: 열 때 새 opk·카드를 만든다. opk 를 DB 에 저장한 **뒤에** 그린다. 30분(카드 유효 기한)마다, 그리고 이 QR 의
//   opk 로 새 연결이 생기면 새로 그린다 — 새 연결이면 그 방으로도 간다.
// - 초대 링크: 서버 등록·opk 저장이 끝난 뒤에만 공유 창을 연다. 실패하면 링크를 보이지 않고 한 줄.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/clock.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/back_button_plain.dart';
import '../../ui/widgets/primary_button.dart';
import '../../ui/widgets/text_button_plain.dart';
import 'pairing_scope.dart';
import 'pairing_service.dart';
import 'qr_view.dart';
import 'scan_screen.dart';

/// QR 그림 크기.
const double pairQrSize = 180;

class PairScreen extends StatefulWidget {
  const PairScreen({super.key});

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  MyQr? _qr;
  bool _qrFailed = false;
  bool _inviteBusy = false;
  bool _inviteFailed = false;
  Timer? _refresh;
  StreamSubscription<RoomChange>? _sub;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    final scope = PairingScope.of(context);
    _sub = scope.backend.changes.listen(_onChange);
    unawaited(_makeQr());
  }

  void _onChange(RoomChange c) {
    final qr = _qr;
    if (!mounted || qr == null || !c.connected || c.opkId != qr.opkId) return;
    // 내 QR 이 쓰였다: 새 QR 로 바꾸고 그 방으로 간다.
    unawaited(_makeQr());
    unawaited(openRoom(context, c.roomId));
  }

  Future<void> _makeQr() async {
    final mine = ++_gen;
    _refresh?.cancel();
    final backend = PairingScope.of(context).backend;
    final clock = Provider.of<Clock>(context, listen: false);
    try {
      final qr = await backend.createQr();
      if (!mounted || mine != _gen) return;
      setState(() {
        _qr = qr;
        _qrFailed = false;
      });
      var wait = qr.validUntilMs - clock.now().millisecondsSinceEpoch;
      if (wait < 1000) wait = 1000;
      _refresh = Timer(Duration(milliseconds: wait), () {
        if (mounted) unawaited(_makeQr());
      });
    } catch (_) {
      if (mounted && mine == _gen) {
        setState(() {
          _qr = null;
          _qrFailed = true;
        });
      }
    }
  }

  Future<void> _invite() async {
    if (_inviteBusy) return;
    setState(() {
      _inviteBusy = true;
      _inviteFailed = false;
    });
    final scope = PairingScope.of(context);
    try {
      final link = await scope.backend.createInviteLink();
      if (!mounted) return;
      await scope.plugins.share.shareText(link);
    } catch (_) {
      if (mounted) setState(() => _inviteFailed = true);
    } finally {
      if (mounted) setState(() => _inviteBusy = false);
    }
  }

  @override
  void dispose() {
    _gen++;
    _refresh?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final qr = _qr;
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
                    // 뒤로 버튼의 "<" 가 제목 왼쪽 끝과 맞도록 누르는 영역 여백(12)만큼 왼쪽으로.
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.only(top: AppSpace.s4),
                        child: FractionalTranslation(
                          translation: Offset(-0.25, 0),
                          child: BackButtonPlain(),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s8),
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.pairTitle,
                        key: const Key('pair.title'),
                        style: AppText.title,
                      ),
                    ),
                    const SizedBox(height: AppSpace.s4),
                    Text(l10n.pairSubtitle, style: AppText.sub),
                    const SizedBox(height: AppSpace.s32),
                    Center(
                      child: SizedBox.square(
                        dimension: pairQrSize,
                        child: qr != null
                            ? Semantics(
                                image: true,
                                label: l10n.myQrCode,
                                child: QrView(
                                  key: ValueKey('pair.qr.${qr.opkId}'),
                                  text: qr.text,
                                  size: pairQrSize,
                                ),
                              )
                            : Center(
                                child: Text(
                                  _qrFailed ? l10n.qrFailed : '',
                                  key: const Key('pair.qrError'),
                                  textAlign: TextAlign.center,
                                  style: AppText.error,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s12),
                    Text(
                      qr?.name ?? '',
                      key: const Key('pair.name'),
                      textAlign: TextAlign.center,
                      style: AppText.bodyStrong,
                    ),
                    const Spacer(),
                    const SizedBox(height: AppSpace.s24),
                    PrimaryButton(
                      key: const Key('pair.scan'),
                      label: l10n.scanFriendQr,
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ScanScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s8),
                    Center(
                      child: TextButtonPlain(
                        key: const Key('pair.invite'),
                        label: l10n.sendInviteLink,
                        onPressed: _inviteBusy ? null : _invite,
                      ),
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpace.s12,
                        ),
                        child: Text(
                          _inviteFailed ? l10n.inviteFailed : '',
                          key: const Key('pair.error'),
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
