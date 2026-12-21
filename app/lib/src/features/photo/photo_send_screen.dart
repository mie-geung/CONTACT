// 화면 6: 사진 보내기(디자인 `contact-v2-2-대화-사진` 둘째, `contact-v2-english` 넷째).
//
// 검정 바탕, 왼쪽 위 흰 X, 가운데 사진(화면 너비에 맞춤), 아래 작은 회색 한 줄 "Disappears after 24 hours. It can't be
// saved."(방 시간에 따라), 흰 강조 버튼 "Send". 사진에 글 붙이기·자르기·편집 없음(디자인).
// "보내기"를 누르면 올리기가 끝날 때까지 버튼이 꺼지고, 성공하면 닫힌다(true). 실패하면 버튼 위에 한 줄이 보이고 다시
// 누를 수 있다. 보내는 동안은 닫히지 않는다. 화면이 닫히면 준비한 JPEG 를 이미지 캐시에서 빼고 0으로 덮는다(디스크에는 처음부터 쓰지 않음).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../crypto/bytes.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';
import '../room/chat_service.dart' show SendResult;
import '../room/room_screen.dart' show ttlKey;
import 'photo_prepare.dart';

class PhotoSendScreen extends StatefulWidget {
  const PhotoSendScreen({
    super.key,
    required this.photo,
    required this.ttl,
    required this.send,
  });

  /// 준비한 사진(메모리).
  final PreparedPhoto photo;

  /// 방 시간(초) — 안내 한 줄.
  final int ttl;

  /// 보내기(올리기가 끝날 때까지 기다림).
  final Future<SendResult> Function() send;

  @override
  State<PhotoSendScreen> createState() => _PhotoSendScreenState();
}

class _PhotoSendScreenState extends State<PhotoSendScreen> {
  late final MemoryImage _image = MemoryImage(widget.photo.jpeg);
  bool _sending = false;
  SendResult? _failed;

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _failed = null;
    });
    SendResult r;
    try {
      r = await widget.send();
    } catch (_) {
      r = SendResult.unavailable;
    }
    if (!mounted) return;
    if (r == SendResult.queued) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _sending = false;
      _failed = r;
    });
  }

  @override
  void dispose() {
    unawaited(_image.evict());
    wipe(widget.photo.jpeg);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failed = _failed;
    // 보내는 동안은 닫지 않는다(봉하는 중에 사진 바이트를 0으로 덮지 않게).
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        backgroundColor: AppColors.photoBg,
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
                  child: PhotoCloseButton(
                    key: const Key('photoSend.close'),
                    label: l10n.photoClose,
                    onPressed: () {
                      if (!_sending) Navigator.of(context).maybePop();
                    },
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: Image(
                    key: const Key('photoSend.image'),
                    image: _image,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screenH,
                  AppSpace.s24,
                  AppSpace.screenH,
                  AppSpace.s24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (failed != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.s8),
                        child: Text(
                          failed == SendResult.recipientGone
                              ? l10n.roomPeerGone
                              : l10n.roomSendUnavailable,
                          key: const Key('photoSend.error'),
                          textAlign: TextAlign.center,
                          style: AppText.caption.copyWith(
                            color: AppColors.gray2,
                          ),
                        ),
                      ),
                    Text(
                      l10n.photoSendNotice(ttlKey(widget.ttl)),
                      key: const Key('photoSend.notice'),
                      textAlign: TextAlign.center,
                      style: AppText.caption.copyWith(color: AppColors.gray2),
                    ),
                    const SizedBox(height: AppSpace.s24),
                    PrimaryButton(
                      key: const Key('photoSend.send'),
                      label: l10n.photoSend,
                      variant: PrimaryButtonVariant.light,
                      onPressed: _sending || failed == SendResult.recipientGone
                          ? null
                          : () => unawaited(_send()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 검정 바탕 위 흰 X(누르는 영역 48×48, 테두리·물결 없음). 화면 6·7 이 함께 쓴다.
class PhotoCloseButton extends StatelessWidget {
  const PhotoCloseButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: const SizedBox.square(
          dimension: AppShape.minTap,
          child: Center(
            child: Icon(Icons.close, size: 22, color: AppColors.onInk),
          ),
        ),
      ),
    );
  }
}
