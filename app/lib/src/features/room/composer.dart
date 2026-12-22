// 대화방 아래 입력 줄(디자인 화면 5): 가운데 회색 입력 칸 + 오른쪽 검은 보내기 원.
// 왼쪽 + (사진 고르기, S7)는 [Composer.onPhoto] 가 있을 때만 보인다(사진 기능이 없으면 자리도 두지 않음).
// 보낼 글이 없어도 보내기 원은 그대로 검은 원이다(디자인). 글이 공백뿐이면 눌러도 아무 일 없고, 화면 읽기에는
// 비활성으로 알린다.
// 입력 칸 글은 최대 4,000 **코드 포인트**([CodePointLimitFormatter]). 글자 수 표시는 없다.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../crypto/payload.dart' show maxTextCodePoints;
import '../../ui/tokens.dart';

/// 글을 코드 포인트 [max] 개로 자르는 입력 거르개.
///
/// Flutter 의 `maxLength`·`LengthLimitingTextInputFormatter` 는 글자 묶음(grapheme)으로 세어 이모지 조합이
/// 많은 글이 4,000 코드 포인트를 넘을 수 있어 쓰지 않는다.
/// 넘으면 **새로 넣은 부분만** 남는 만큼 자른다(가운데에 입력·붙여넣기해도 이미 쓴 글의 끝은 그대로, S6b
/// 넓은 검정 4번). 이미 한도에 찬 글에 더 넣으면 입력을 받지 않는다. 이모지 조합이 중간에서 잘려도 한도를
/// 넘지 않는 쪽을 택한다.
/// 한글처럼 글자를 **조합하는 중**(`composing` 이 있음)에는 자르지 않는다(조합 중에 자르면 글자가 깨짐) —
/// 조합이 끝난 값에서 자르고, 그래도 넘는 글은 보내기가 "너무 길어요"로 막는다.
class CodePointLimitFormatter extends TextInputFormatter {
  const CodePointLimitFormatter(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    // UTF-16 길이가 한도 이하면 코드 포인트도 한도 이하.
    if (text.length <= max) return newValue;
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    final now = text.runes.toList();
    if (now.length <= max) return newValue;
    final before = oldValue.text.runes.toList();
    if (before.length > max) return _cutTail(now, newValue.selection);
    // 바뀌지 않은 앞부분·뒷부분을 뺀 가운데가 새로 넣은 부분이다.
    var head = 0;
    final shorter = before.length < now.length ? before.length : now.length;
    while (head < shorter && before[head] == now[head]) {
      head++;
    }
    var tail = 0;
    while (tail < shorter - head &&
        before[before.length - 1 - tail] == now[now.length - 1 - tail]) {
      tail++;
    }
    final room = max - head - tail;
    if (room <= 0) return oldValue;
    final inserted = now.sublist(head, now.length - tail);
    final keep = inserted.length < room ? inserted.length : room;
    final left = String.fromCharCodes([
      ...now.sublist(0, head),
      ...inserted.take(keep),
    ]);
    final right = String.fromCharCodes(now.sublist(now.length - tail));
    return TextEditingValue(
      text: left + right,
      selection: TextSelection.collapsed(offset: left.length),
    );
  }

  // 앞 값도 한도를 넘었을 때(조합이 끝난 순간 등): 끝에서 자른다.
  TextEditingValue _cutTail(List<int> runes, TextSelection sel) {
    final cut = String.fromCharCodes(runes.take(max));
    int clampOffset(int o) => o < 0 ? o : (o > cut.length ? cut.length : o);
    return TextEditingValue(
      text: cut,
      selection: sel.copyWith(
        baseOffset: clampOffset(sel.baseOffset),
        extentOffset: clampOffset(sel.extentOffset),
      ),
    );
  }
}

class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.sendLabel,
    required this.onSend,
    this.onPhoto,
    this.photoLabel,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// 입력 칸 회색 안내 글자("Message").
  final String hint;

  /// 보내기 원 이름표(화면 읽기).
  final String sendLabel;

  final VoidCallback onSend;

  /// + 를 누르면(사진 고르기, S7). null 이면 + 를 숨긴다.
  final VoidCallback? onPhoto;

  /// + 이름표(화면 읽기, "Photo").
  final String? photoLabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.s12,
        vertical: AppSpace.s8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (onPhoto != null)
            Semantics(
              button: true,
              label: photoLabel,
              child: GestureDetector(
                key: const Key('room.photo'),
                behavior: HitTestBehavior.opaque,
                onTap: onPhoto,
                child: const SizedBox.square(
                  dimension: AppShape.minTap,
                  child: Center(
                    child: ExcludeSemantics(
                      child: Icon(Icons.add, size: 24, color: AppColors.ink),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: Padding(
              // 보내기 원(48 누르는 영역) 아래쪽과 입력 칸 아래쪽을 맞춘다.
              padding: const EdgeInsets.only(
                bottom: (AppShape.minTap - AppShape.inputHeight) / 2,
              ),
              child: Container(
                key: const Key('room.input.box'),
                constraints: const BoxConstraints(
                  minHeight: AppShape.inputHeight,
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
                decoration: BoxDecoration(
                  color: AppColors.fill,
                  borderRadius: BorderRadius.circular(AppShape.inputRadius),
                ),
                child: TextField(
                  key: const Key('room.input'),
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  enableIMEPersonalizedLearning: false,
                  inputFormatters: const [
                    CodePointLimitFormatter(maxTextCodePoints),
                  ],
                  style: AppText.body,
                  cursorColor: AppColors.ink,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: AppSpace.s8,
                    ),
                    hintText: hint,
                    hintStyle: AppText.body.copyWith(color: AppColors.gray2),
                  ),
                ),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final enabled = value.text.trim().isNotEmpty;
              return Semantics(
                button: true,
                enabled: enabled,
                label: sendLabel,
                child: GestureDetector(
                  key: const Key('room.send'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onSend,
                  child: SizedBox.square(
                    dimension: AppShape.minTap,
                    child: Center(
                      child: Container(
                        key: const Key('room.send.circle'),
                        width: AppShape.sendButtonSize,
                        height: AppShape.sendButtonSize,
                        decoration: const BoxDecoration(
                          color: AppColors.ink,
                          shape: BoxShape.circle,
                        ),
                        child: const ExcludeSemantics(
                          child: Icon(
                            Icons.arrow_upward,
                            size: AppShape.sendIconSize,
                            color: AppColors.onInk,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
