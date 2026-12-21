// 앱 링크 받기(S5): app_links 로 들어온 주소(원문 문자열) → 카드 해석 → 화면(I2·I3)이 꺼내 쓴다.
//
// - 세 형식(https 링크, miecontact 링크, QR 글자)을 S2 `cardBytesFromAddress` 하나로 읽는다. 문자열을 `Uri` 로
//   바꾸지 않는다(정규화로 글자가 바뀌면 해석이 어긋날 수 있음).
// - 남의 링크는 무시한다. 다만 우리 링크처럼 시작하는데(`<웹 주소>/i`, `miecontact:` — 대소문자 무시) 해석에
//   실패한 주소(메신저가 조금 바꿔 넘긴 링크 등)는 카드 없는 링크로 들고 있어 "쓸 수 없는 코드예요" 한 줄을
//   보이게 한다 — 앱이 열리기만 하고 아무 일도 없는 일을 막는다(S5 넓은 검정 5번).
// - 들고 있는 링크는 **메모리에만** 하나(디스크에 저장하지 않음). 새 링크가 오면 바꾼다.
// - 부팅 중·이름 화면에서는 들고 있다가 이름 화면이면 I2, 준비가 끝나면(대화 목록) I3 으로 연다. 시작 실패면 버린다
//   (그 판단은 AppRoot 가 한다).
// - 링크·카드·토큰은 로그에 찍지 않는다.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../crypto/card.dart';
import '../../crypto/crypto_failure.dart';
import 'plugins.dart';

/// 들고 있는 링크 하나.
class PendingLink {
  const PendingLink({required this.text, required this.card});

  /// 받은 원문(판정 때 그대로 다시 넘김).
  final String text;

  /// 서명까지 확인한 카드. 우리 링크 모양이지만 카드가 틀리면 null("쓸 수 없는 코드예요").
  final ContactCard? card;

  @override
  String toString() => 'PendingLink(…)';
}

class LinkRouter extends ChangeNotifier {
  LinkRouter({required AppLinkSource source, required String? webBase})
    : _source = source,
      _webBase = webBase;

  final AppLinkSource _source;
  final String? _webBase;
  StreamSubscription<String>? _sub;
  PendingLink? _pending;
  int _seq = 0;
  bool _disposed = false;

  /// 지금 들고 있는 링크(없으면 null).
  PendingLink? get pending => _pending;

  /// 링크 받기를 시작한다(앱을 연 링크 + 켜져 있는 동안의 링크).
  Future<void> start() async {
    _sub ??= _source.links.listen(
      (t) => unawaited(handle(t)),
      onError: (Object _) {},
    );
    try {
      final first = await _source.initialLink();
      if (first != null) await handle(first);
    } catch (_) {
      // 플러그인 오류는 무시(링크 없이 켠 것과 같음).
    }
  }

  /// 주소 하나를 받는다. 우리 링크가 아니면 무시.
  Future<void> handle(String text) async {
    final base = _webBase;
    if (base == null || _disposed) return;
    final bytes = cardBytesFromAddress(text, base);
    if (bytes == null && !_looksOurs(text, base)) return;
    final mine = ++_seq;
    ContactCard? card;
    if (bytes != null) {
      try {
        card = await parseCard(bytes);
      } on CryptoFailure {
        card = null;
      }
    }
    // 그사이 더 새 링크가 왔으면 이 결과는 버린다.
    if (_disposed || mine != _seq) {
      card?.token.destroy();
      return;
    }
    _pending?.card?.token.destroy();
    _pending = PendingLink(text: text, card: card);
    notifyListeners();
  }

  /// 우리 링크처럼 시작하는지(대소문자·앞뒤 공백 무시). 해석은 하지 않는다.
  static bool _looksOurs(String text, String webBase) {
    if (text.length > 4096) return false;
    final t = text.trim().toLowerCase();
    var b = webBase.toLowerCase();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    return t.startsWith('$b/i') || t.startsWith('miecontact:');
  }

  /// 들고 있는 링크를 꺼낸다(꺼내면 비움).
  PendingLink? take() {
    final p = _pending;
    _pending = null;
    return p;
  }

  /// 들고 있는 링크를 버린다(시작 실패 등).
  void discard() {
    _pending?.card?.token.destroy();
    _pending = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    discard();
    super.dispose();
  }
}
