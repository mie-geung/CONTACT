// 화면 2: 이름 정하기. 디자인 `contact-v2-1` 두 번째·`contact-v2-english` 첫 번째.
//
// 위쪽 왼쪽 큰 제목(두 줄) → 회색 부제 → 밑줄만 있는 큰 입력 칸(자동 포커스) → 맨 아래 넓은 강조
// 버튼 "시작하기". 등록이 실패하면 버튼 아래 작은 회색 한 줄.
//
// 이름 규칙(PROTOCOL 8장)은 S2 의 `canonicalizeName`·`isValidName` 을 그대로 쓴다. 버튼은 정리한
// 이름이 규칙에 맞을 때만 눌린다. 입력 한도는 30 코드 포인트·UTF-8 120바이트이며 Flutter 의
// `maxLength`(글자 묶음으로 셈)를 쓰지 않고 [NameInputFormatter] 로 직접 자른다.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../crypto/payload.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';

/// 이름 입력 거르개: 줄바꿈을 없애고 30 코드 포인트·120바이트에서 자른다.
///
/// 한글 등을 조합하는 중(composing)이면 자르지 않는다(조합이 깨짐). 조합이 끝나면 OS 가 한 번 더
/// 알려 주므로 그때 자른다. 그 사이 넘친 동안은 버튼이 비활성이다(`isValidName` 이 거부).
class NameInputFormatter extends TextInputFormatter {
  const NameInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var value = newValue;
    if (value.text.contains(RegExp(r'[\r\n\u2028\u2029]'))) {
      final text = value.text.replaceAll(RegExp(r'[\r\n\u2028\u2029]'), '');
      value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    final composing = value.composing;
    if (composing.isValid && !composing.isCollapsed) return value;
    final cut = truncateName(value.text);
    if (cut.length == value.text.length) return value;
    final sel = value.selection;
    int clamp(int o) => o < 0 ? o : (o > cut.length ? cut.length : o);
    return TextEditingValue(
      text: cut,
      selection: sel.isValid
          ? TextSelection(
              baseOffset: clamp(sel.baseOffset),
              extentOffset: clamp(sel.extentOffset),
            )
          : TextSelection.collapsed(offset: cut.length),
    );
  }
}

/// [text] 의 앞에서부터 30 코드 포인트·UTF-8 120바이트까지만 남긴다(대리 쌍을 가르지 않음).
String truncateName(String text) {
  var cps = 0;
  var bytes = 0;
  var end = 0;
  for (final r in text.runes) {
    final b = utf8.encode(String.fromCharCode(r)).length;
    if (cps + 1 > maxNameCodePoints || bytes + b > maxNameBytes) break;
    cps++;
    bytes += b;
    end += r > 0xFFFF ? 2 : 1;
  }
  return text.substring(0, end);
}

class NameScreen extends StatefulWidget {
  const NameScreen({
    super.key,
    this.prefill,
    required this.busy,
    required this.failed,
    required this.onSubmit,
  });

  /// 미리 채울 이름(등록 전에 꺼졌을 때).
  final String? prefill;

  /// 등록 중(버튼 비활성).
  final bool busy;

  /// 마지막 등록 실패(한 줄 보이기).
  final bool failed;

  /// 시작하기(입력 그대로 넘김, 정리는 받는 쪽).
  final ValueChanged<String> onSubmit;

  @override
  State<NameScreen> createState() => _NameScreenState();
}

class _NameScreenState extends State<NameScreen> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.prefill == null ? '' : truncateName(widget.prefill!),
  );

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  bool get _valid {
    final v = _controller.value;
    // 조합 중인 글자도 이름의 일부로 본다(보이는 그대로).
    return isValidName(canonicalizeName(v.text));
  }

  void _submit() {
    if (!_valid || widget.busy) return;
    widget.onSubmit(_controller.text);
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
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.screenH),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpace.s48 + AppSpace.s24),
              Semantics(
                header: true,
                child: Text(
                  l10n.nameTitle,
                  key: const Key('name.title'),
                  style: AppText.title,
                ),
              ),
              const SizedBox(height: AppSpace.s12),
              Text(
                l10n.nameSubtitle,
                key: const Key('name.subtitle'),
                style: AppText.sub,
              ),
              const SizedBox(height: AppSpace.s48),
              Semantics(
                label: l10n.nameFieldLabel,
                child: TextField(
                  key: const Key('name.field'),
                  controller: _controller,
                  autofocus: true,
                  maxLines: 1,
                  style: AppText.input,
                  cursorColor: AppColors.ink,
                  cursorWidth: 1.5,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  textCapitalization: TextCapitalization.none,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.done,
                  inputFormatters: const [NameInputFormatter()],
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.only(bottom: AppSpace.s12),
                    border: underline,
                    enabledBorder: underline,
                    focusedBorder: underline,
                    disabledBorder: underline,
                    counterText: '',
                  ),
                ),
              ),
              const Spacer(),
              PrimaryButton(
                key: const Key('name.start'),
                label: l10n.getStarted,
                onPressed: _valid && !widget.busy ? _submit : null,
              ),
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.s12),
                  child: Text(
                    widget.failed ? l10n.registerFailed : '',
                    key: const Key('name.error'),
                    textAlign: TextAlign.center,
                    style: AppText.caption,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
