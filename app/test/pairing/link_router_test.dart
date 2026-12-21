// 앱 링크 받기(LinkRouter) 시험: 세 형식, 원문 그대로, 남의 링크 무시, 새 링크가 이김, 버리기.

import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/features/pairing/link_router.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screen_fakes.dart';

const _web = 'https://contact.example/contact';

void main() {
  late TestCard card;
  late TestCard other;

  setUpAll(() async {
    card = await makeTestCard(kind: CardKind.invite, name: 'Jiwoo');
    other = await makeTestCard(kind: CardKind.qr, name: 'Bo');
  });

  test('link_router_parses_three_forms', () async {
    final forms = [
      card.link(_web), // https 초대 링크
      cardAppLink(card.bytes), // miecontact://i?c=
      cardQrText(card.bytes, _web), // QR 글자(초대 링크와 같은 모양)
    ];
    for (final f in forms) {
      final r = LinkRouter(source: FakeLinks(), webBase: _web);
      await r.handle(f);
      final p = r.take();
      expect(p, isNotNull, reason: f);
      expect(p!.card!.name, 'Jiwoo');
      expect(r.take(), isNull, reason: '꺼내면 비어야 함');
      r.dispose();
    }
  });

  test('link_router_uses_raw_string', () async {
    final links = FakeLinks(initial: card.link(_web));
    final r = LinkRouter(source: links, webBase: _web);
    var notified = 0;
    r.addListener(() => notified++);
    await r.start();
    expect(notified, 1);
    // 받은 글자를 바꾸지 않고 그대로 들고 있다(판정 때 그대로 다시 넘김).
    expect(r.pending!.text, card.link(_web));
    expect(r.pending.toString(), isNot(contains('#')));
    r.dispose();
  });

  test('link_router_ignores_foreign_links', () async {
    final r = LinkRouter(source: FakeLinks(), webBase: _web);
    final b64 = card.link(_web).split('#').last;
    for (final t in [
      'https://evil.example/contact/i/#$b64',
      'https://contact.example/other/i/#$b64',
      'hello',
      '',
    ]) {
      await r.handle(t);
      expect(r.pending, isNull, reason: t);
    }
    // 웹 주소 설정이 없으면 모두 무시.
    final none = LinkRouter(source: FakeLinks(), webBase: null);
    await none.handle(card.link(_web));
    expect(none.pending, isNull);
    r.dispose();
    none.dispose();
  });

  // S5 넓은 검정 5번: 우리 링크처럼 시작하지만 조금 바뀐 주소는 무시하지 않고 카드 없는 링크로 들고 있다
  // ("쓸 수 없는 코드예요" 한 줄).
  test('link_router_mangled_own_link_shows_invalid', () async {
    final b64 = card.link(_web).split('#').last;
    for (final t in [
      'https://CONTACT.example/contact/i/#$b64',
      'https://contact.example/contact/i/?x=1#$b64',
      'https://contact.example/contact/i#$b64',
      'https://contact.example/contact/i/#$b64 ',
      'https://contact.example/contact/i/#${b64}x',
      'miecontact://other?c=$b64',
      'MIECONTACT://i?c=$b64',
    ]) {
      final r = LinkRouter(source: FakeLinks(), webBase: _web);
      await r.handle(t);
      expect(r.pending, isNotNull, reason: t);
      expect(r.pending!.card, isNull, reason: t);
      r.dispose();
    }
  });

  test('link_router_broken_card_keeps_null_card', () async {
    final r = LinkRouter(source: FakeLinks(), webBase: _web);
    final bad = List<int>.of(card.bytes);
    bad[10] ^= 1;
    await r.handle(cardWebLink(bad, _web));
    expect(r.pending, isNotNull);
    expect(r.pending!.card, isNull);
    r.dispose();
  });

  test('link_router_newest_link_wins_and_discard', () async {
    final links = FakeLinks();
    final r = LinkRouter(source: links, webBase: _web);
    await r.start();
    // 앞의 해석이 끝나기 전에 새 링크가 와도 새 것이 남는다.
    final a = r.handle(card.link(_web));
    final b = r.handle(cardAppLink(other.bytes));
    await Future.wait([a, b]);
    expect(r.pending!.card!.name, 'Bo');
    // 켜져 있는 동안 들어오는 링크.
    links.controller.add(card.link(_web));
    await pumpEventQueue(times: 50);
    for (var i = 0; i < 50 && r.pending!.card!.name != 'Jiwoo'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(r.pending!.card!.name, 'Jiwoo');
    r.discard();
    expect(r.pending, isNull);
    r.dispose();
    await r.handle(card.link(_web));
    expect(r.pending, isNull, reason: '닫은 뒤에는 받지 않음');
  });
}
