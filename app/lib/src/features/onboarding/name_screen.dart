// 화면 2: 이름 정하기. 디자인 `contact-v2-1` 두 번째·`contact-v2-english` 첫 번째.
//
// 위쪽 왼쪽 큰 제목(두 줄) → 회색 부제 → 밑줄만 있는 큰 입력 칸(자동 포커스) → 맨 아래 넓은 강조
// 버튼 "시작하기". 등록이 실패하면 버튼 아래 작은 한 줄(실패 종류에 따라 문구가 다름).
// 키보드가 올라오거나 글자를 크게 키워 화면이 모자라면 전체가 스크롤된다(버튼이 가려지지 않게).
//
// 이름 규칙(PROTOCOL 8장)은 S2 의 `canonicalizeName`·`isValidName` 을 그대로 쓴다. 버튼은 정리한
// 이름이 규칙에 맞을 때만 눌린다. 입력 한도는 **정리(NFC)한 뒤** 30 코드 포인트·UTF-8 120바이트이며
// Flutter 의 `maxLength`(글자 묶음으로 셈)를 쓰지 않고 [NameInputFormatter] 로 직접 자른다.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../../app_state.dart';
import '../../crypto/payload.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets/primary_button.dart';

/// 이름 입력 거르개: 줄바꿈을 없애고, 정리(NFC)한 길이가 30 코드 포인트·120바이트를 넘지 않게
/// 뒤에서부터 자른다. 분해된 글자(NFD, 예: 자모로 붙여 넣은 한글)는 먼저 NFC 로 합쳐 넣는다
/// (자모 단위로 잘려 음절이 바뀌지 않게).
///
/// 한글 등을 조합하는 중(composing)이면 바꾸지 않는다(조합이 깨짐). 조합이 끝나면 OS 가 한 번 더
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
    final composed = _nfc(value.text);
    if (composed != value.text) {
      value = TextEditingValue(
        text: composed,
        selection: TextSelection.collapsed(offset: composed.length),
      );
    }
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

// NFC 로 합친다. 실패하면(짝 없는 대리 문자 등) 그대로 둔다.
String _nfc(String text) {
  try {
    return unorm.nfc(text);
  } catch (_) {
    return text;
  }
}

// 정리한 이름이 한도(30 코드 포인트·120바이트) 안인지.
bool _fits(String text) {
  final c = canonicalizeName(text);
  return c.runes.length <= maxNameCodePoints &&
      utf8.encode(c).length <= maxNameBytes;
}

/// [text] 를 **정리한 결과**가 30 코드 포인트·UTF-8 120바이트 안에 들도록 뒤에서부터 코드 포인트
/// 단위로 덜어 낸다(대리 쌍을 가르지 않음). 이미 안이면 그대로.
String truncateName(String text) {
  if (_fits(text)) return text;
  // 각 코드 포인트가 끝나는 위치(UTF-16).
  final ends = <int>[];
  var pos = 0;
  for (final r in text.runes) {
    pos += r > 0xFFFF ? 2 : 1;
    ends.add(pos);
  }
  // 맞는 가장 긴 앞부분을 반씩 나눠 찾는다(앞부분이 길수록 정리한 길이도 대체로 김).
  var lo = 0; // 맞는 것으로 아는 코드 포인트 수
  var hi = ends.length; // 맞지 않는 것으로 아는 코드 포인트 수
  while (hi - lo > 1) {
    final mid = (lo + hi) ~/ 2;
    if (_fits(text.substring(0, ends[mid - 1]))) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  // 혹시 앞부분 길이와 정리한 길이가 어긋나도 한도는 반드시 지킨다.
  while (lo > 0 && !_fits(text.substring(0, ends[lo - 1]))) {
    lo--;
  }
  return lo == 0 ? '' : text.substring(0, ends[lo - 1]);
}

class NameScreen extends StatefulWidget {
  const NameScreen({
    super.key,
    this.prefill,
    required this.busy,
    this.error = RegisterError.none,
    required this.onSubmit,
    this.inviterName,
  });

  /// 초대 링크로 처음 켠 경우(I2, S5) 초대한 사람 이름. 있으면 제목 위에 "○○님의 초대" 칩, 부제
  /// "○○님에게 이 이름으로 보여요.", 버튼 "다음"으로 바뀐다(나머지는 같음).
  final String? inviterName;

  /// 미리 채울 이름(등록 전에 꺼졌을 때).
  final String? prefill;

  /// 등록 중이거나 429 로 기다리는 중(버튼 비활성).
  final bool busy;

  /// 마지막 등록 실패의 종류(버튼 아래 한 줄).
  final RegisterError error;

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
    final inviter = widget.inviterName;
    const underline = UnderlineInputBorder(
      borderSide: BorderSide(color: AppColors.line),
    );
    final errorText = switch (widget.error) {
      RegisterError.none => '',
      RegisterError.network => l10n.registerFailed,
      RegisterError.rateLimited => l10n.registerRateLimited,
      RegisterError.storage => l10n.registerSaveFailed,
    };
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        // 화면이 모자라면(키보드·큰 글자) 스크롤. 넉넉하면 버튼은 맨 아래.
        child: CustomScrollView(
          key: const Key('name.scroll'),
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
                    SizedBox(
                      height: inviter == null
                          ? AppSpace.s48 + AppSpace.s24
                          : AppSpace.s48,
                    ),
                    if (inviter != null) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _InviteChip(text: l10n.invitedBy(inviter)),
                      ),
                      const SizedBox(height: AppSpace.s16),
                    ],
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
                      inviter == null
                          ? l10n.nameSubtitle
                          : l10n.inviteNameSubtitle(inviter),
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
                        // 위 4 + 아래 12 여백으로 누르는 높이가 48 이상(Android 기준).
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
                      key: const Key('name.start'),
                      label: inviter == null ? l10n.getStarted : l10n.next,
                      onPressed: _valid && !widget.busy ? _submit : null,
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpace.s12,
                        ),
                        child: Text(
                          errorText,
                          key: const Key('name.error'),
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

/// "○○님의 초대" 칩(링크 아이콘 + 작은 글자, 연한 회색 알약).
class _InviteChip extends StatelessWidget {
  const _InviteChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('name.inviteChip'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.s12,
        vertical: AppSpace.s4,
      ),
      decoration: const ShapeDecoration(
        color: AppColors.fill,
        shape: StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.link, size: 12, color: AppColors.gray1),
          const SizedBox(width: AppSpace.s4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppColors.gray1),
            ),
          ),
        ],
      ),
    );
  }
}
