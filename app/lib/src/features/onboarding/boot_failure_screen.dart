// (제안) 시작 실패 화면. 디자인에 없는 작은 화면이라 v2 스타일로 만들고 docs/USER_TODO.md 확인
// 목록에 올렸다.
//
// - 저장 오류(비밀 보관함·DB 를 열지 못함): 회색 한 줄 + 강조 버튼 "다시 시도" + 작은 글자 버튼
//   "처음부터 다시"(확인 대화상자를 거쳐 기기 안 CONTACT 데이터를 모두 지우고 새로 시작).
//   지우기가 실패하면 같은 화면에 작은 한 줄.
// - 설정 오류(서버 주소가 없거나 잘못된 빌드): 회색 한 줄만. 지워도 다시 시도해도 고쳐지지 않는다.
// 오류 내용은 보이지 않는다(종류만).

import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';
import '../../ui/widgets/text_button_plain.dart';

class BootFailureScreen extends StatelessWidget {
  const BootFailureScreen({
    super.key,
    required this.kind,
    required this.busy,
    required this.wipeFailed,
    required this.onRetry,
    required this.onStartOver,
  });

  final BootFailureKind kind;

  /// 지우는 중(버튼 비활성).
  final bool busy;

  /// 처음부터 다시 지우기가 실패.
  final bool wipeFailed;
  final VoidCallback onRetry;

  /// 확인 대화상자에서 "지우기"를 고른 뒤 부른다.
  final VoidCallback onStartOver;

  Future<void> _confirm(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(l10n.startOverConfirmTitle, style: AppText.heading),
        content: Text(l10n.startOverConfirmBody, style: AppText.sub),
        actions: [
          TextButtonPlain(
            key: const Key('bootFailure.confirm.cancel'),
            label: l10n.cancel,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          TextButtonPlain(
            key: const Key('bootFailure.confirm.delete'),
            label: l10n.startOverConfirmAction,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (yes == true) onStartOver();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final storage = kind == BootFailureKind.storage;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Center(
                  child: Text(
                    storage ? l10n.bootFailed : l10n.configError,
                    key: const Key('bootFailure.message'),
                    textAlign: TextAlign.center,
                    style: AppText.sub,
                  ),
                ),
              ),
              if (storage) ...[
                PrimaryButton(
                  key: const Key('bootFailure.retry'),
                  label: l10n.tryAgain,
                  onPressed: busy ? null : onRetry,
                ),
                const SizedBox(height: AppSpace.s8),
                Center(
                  child: TextButtonPlain(
                    key: const Key('bootFailure.startOver'),
                    label: l10n.startOver,
                    onPressed: busy ? null : () => _confirm(context),
                  ),
                ),
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.s8),
                    child: Text(
                      wipeFailed ? l10n.startOverFailed : '',
                      key: const Key('bootFailure.wipeError'),
                      textAlign: TextAlign.center,
                      style: AppText.caption,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
