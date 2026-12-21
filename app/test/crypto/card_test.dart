// 연결 카드·주소·이름 규칙 테스트 (PROTOCOL 5장, 8장 이름 규칙).

import 'dart:convert';
import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

final Matcher _fails = throwsA(isA<CryptoFailure>());

/// 서명까지 다시 만들어 붙인다(형식 검사가 서명 검사와 따로 동작하는지 보려고).
Future<Uint8List> _resign(IdentityKeys r, List<int> body) async {
  final sig = await ed25519Sign(
    r.sign,
    concatBytes([ascii.encode('CONTACT-v1-card'), body]),
  );
  return concatBytes([body, sig]);
}

/// 카드 본문(서명 앞)을 직접 만든다.
Uint8List _rawBody({
  required IdentityKeys r,
  int ver = 1,
  int kind = 1,
  int ttl = 86400,
  required List<int> nameBytes,
  int? nameLen,
}) {
  return concatBytes([
    [ver, kind],
    r.public.signPub,
    r.public.dhPub,
    Uint8List(16),
    Uint8List(32)..[0] = 9,
    Uint8List(32),
    u32be(ttl),
    u64be(t0),
    [nameLen ?? nameBytes.length],
    nameBytes,
  ]);
}

void main() {
  test('card_roundtrip', () async {
    final r = await IdentityKeys.generate();
    final opk = await x25519NewKeyPair();
    final opkId = randomBytes(16);
    final token = newDeliveryToken();
    for (final kind in CardKind.values) {
      final bytes = await buildCard(
        me: r,
        kind: kind,
        opkId: opkId,
        opkPub: opk.publicKey,
        token: token,
        ttl: 604800,
        issuedMs: t0,
        name: '  민지 ',
      );
      final card = await parseCard(bytes);
      expect(card.kind, kind);
      expect(card.signPub, r.public.signPub);
      expect(card.dhPub, r.public.dhPub);
      expect(card.opkId, opkId);
      expect(card.opkPub, opk.publicKey);
      expect(card.token.bytes, token.bytes);
      expect(card.ttl, 604800);
      expect(card.issuedMs, t0);
      // 만드는 쪽이 정리한 이름(앞뒤 공백 제거)을 넣는다.
      expect(card.name, '민지');
      expect(card.bytes, bytes);
      expect(bytes.length, 223 + utf8.encode('민지').length);
      expect(card.toString(), isNot(contains(toHex(token.bytes))));
    }
    // 가장 긴 카드 343바이트.
    final long = await buildCard(
      me: r,
      kind: CardKind.invite,
      opkId: opkId,
      opkPub: opk.publicKey,
      token: token,
      ttl: 3600,
      issuedMs: t0,
      name: '가' * 30 + '',
    );
    expect(long.length, 223 + 90);
    final longest = await buildCard(
      me: r,
      kind: CardKind.invite,
      opkId: opkId,
      opkPub: opk.publicKey,
      token: token,
      ttl: 3600,
      issuedMs: t0,
      name: '😀' * 30,
    );
    expect(longest.length, cardMaxLength);
    expect((await parseCard(longest)).name, '😀' * 30);
  });

  test('card_bad_signature_rejected', () async {
    final f = await makeCard();
    // 바이트 하나하나를 바꿔 본다(서명 부분 포함). 모두 거부.
    for (final i in [0, 1, 2, 40, 70, 90, 120, 150, 200, f.bytes.length - 1]) {
      final bad = Uint8List.fromList(f.bytes)..[i] ^= 0x01;
      await expectLater(parseCard(bad), _fails, reason: 'byte $i');
    }
    // 다른 사람의 열쇠로 서명.
    final other = await IdentityKeys.generate();
    final body = f.bytes.sublist(0, f.bytes.length - 64);
    final forged = await _resign(other, body);
    await expectLater(parseCard(forged), _fails);
    // 길이 틀림.
    await expectLater(parseCard(f.bytes.sublist(1)), _fails);
    await expectLater(parseCard([...f.bytes, 0]), _fails);
    await expectLater(parseCard(Uint8List(400)), _fails);
  });

  test('card_bad_ttl_rejected', () async {
    final r = await IdentityKeys.generate();
    for (final ttl in [0, 60, 3601, 86399, 1209600]) {
      final bytes = await _resign(
        r,
        _rawBody(r: r, ttl: ttl, nameBytes: utf8.encode('민지')),
      );
      await expectLater(parseCard(bytes), _fails, reason: 'ttl $ttl');
    }
    // 만들 때도 거부.
    await expectLater(
      buildCard(
        me: r,
        kind: CardKind.qr,
        opkId: randomBytes(16),
        opkPub: randomBytes(32),
        token: newDeliveryToken(),
        ttl: 7200,
        issuedMs: t0,
        name: '민지',
      ),
      _fails,
    );
    // 올바른 ttl 은 통과(바이트를 직접 만든 것이 맞는지 확인).
    final ok = await _resign(
      r,
      _rawBody(r: r, ttl: 3600, nameBytes: utf8.encode('민지')),
    );
    expect((await parseCard(ok)).ttl, 3600);
    // ver·kind 가 틀림.
    for (final (ver, kind) in [(2, 1), (0, 1), (1, 0), (1, 3)]) {
      final bad = await _resign(
        r,
        _rawBody(r: r, ver: ver, kind: kind, nameBytes: utf8.encode('민지')),
      );
      await expectLater(parseCard(bad), _fails, reason: 'ver $ver kind $kind');
    }
  });

  test('card_name_rules', () async {
    // 정리: NFC → 금지 문자 제거 → 앞뒤 공백 제거 → NFC.
    expect(canonicalizeName('  민지\n'), '민지');
    expect(canonicalizeName('a\u0000b\u007fc\u0085d'), 'abcd');
    expect(canonicalizeName('\u202Eevil\u202C'), 'evil');
    expect(canonicalizeName('a\u200Eb\u200Fc\u2066d\u2069'), 'abcd');
    expect(canonicalizeName('a\u2028b'), 'ab');
    // 분해형 한글(ᄆ+ᅵ ...)은 NFC 로 합쳐진다.
    expect(canonicalizeName('\u1106\u1175\u11ab'), '민');
    // 짝 없는 서로게이트는 빠진다.
    expect(canonicalizeName('a\ud800b'), 'ab');

    expect(isValidName('민지'), isTrue);
    expect(isValidName('a' * 30), isTrue);
    expect(isValidName('a' * 31), isFalse); // 31글자
    expect(isValidName('😀' * 30), isTrue); // 120바이트
    expect(isValidName('${'😀' * 30}a'), isFalse); // 121바이트(31글자)
    expect(isValidName(''), isFalse);
    expect(isValidName('   '), isFalse);
    expect(isValidName(' 민지'), isFalse);
    expect(isValidName('민\n지'), isFalse); // 제어 문자
    expect(isValidName('\u202E민지'), isFalse); // 방향 문자
    expect(isValidName('a\u0007'), isFalse);

    // 카드: 만들 때 규칙에 어긋나면 거부.
    final r = await IdentityKeys.generate();
    for (final bad in ['', '   ', 'a' * 31, '\u202E']) {
      await expectLater(
        buildCard(
          me: r,
          kind: CardKind.qr,
          opkId: randomBytes(16),
          opkPub: randomBytes(32),
          token: newDeliveryToken(),
          ttl: 3600,
          issuedMs: t0,
          name: bad,
        ),
        _fails,
        reason: bad,
      );
    }
    // 카드: 받을 때 제어·방향 문자·31글자·121바이트·name_len 0 거부(서명은 맞음).
    for (final name in ['민\n지', '\u202E민지', 'a' * 31, '${'😀' * 30}a']) {
      // name_len 은 1바이트라 121 도 넣을 수 있지만 120 을 넘으면 거부.
      final bad = await _resign(
        r,
        _rawBody(r: r, nameBytes: utf8.encode(name)),
      );
      await expectLater(parseCard(bad), _fails, reason: name);
    }
    final empty = await _resign(r, _rawBody(r: r, nameBytes: const []));
    await expectLater(parseCard(empty), _fails);
    // 잘못된 UTF-8.
    final badUtf8 = await _resign(
      r,
      _rawBody(r: r, nameBytes: const [0xff, 0xfe]),
    );
    await expectLater(parseCard(badUtf8), _fails);
  });

  test('card_name_noncanonical_rejected', () async {
    final r = await IdentityKeys.generate();
    // NFD(분해형), 앞뒤 공백 — 정리하면 달라지므로 서명이 맞아도 거부.
    for (final name in ['\u1106\u1175\u11ab', ' 민지', '민지 ', 'e\u0301']) {
      final bad = await _resign(
        r,
        _rawBody(r: r, nameBytes: utf8.encode(name)),
      );
      await expectLater(parseCard(bad), _fails, reason: name);
    }
    // 정규형은 통과.
    final ok = await _resign(r, _rawBody(r: r, nameBytes: utf8.encode('é')));
    expect((await parseCard(ok)).name, 'é');
  });

  test('card_url_three_forms', () async {
    final f = await makeCard();
    final web = cardWebLink(f.bytes, testWebBase);
    final app = cardAppLink(f.bytes);
    final qr = cardQrText(f.bytes, testWebBase);
    expect(web, startsWith('https://mie-geung.github.io/contact/i/#'));
    expect(app, startsWith('miecontact://i?c='));
    expect(qr, web);
    for (final text in [web, app, qr]) {
      expect(text.length, lessThanOrEqualTo(cardAddressMaxLength));
      final bytes = cardBytesFromAddress(text, testWebBase);
      expect(bytes, f.bytes, reason: text);
      final card = await parseCard(bytes!);
      expect(card.name, '민지');
    }
    // 웹 주소 끝의 / 는 같은 주소로 본다.
    expect(cardWebLink(f.bytes, '$testWebBase/'), web);
    expect(cardBytesFromAddress(web, '$testWebBase/'), f.bytes);
    // 가장 긴 카드도 600글자 안.
    final longest = await makeCard(name: '😀' * 30);
    expect(cardWebLink(longest.bytes, testWebBase).length, lessThan(600));
  });

  test('card_url_unknown_host_rejected', () async {
    final f = await makeCard();
    final enc = b64uEncode(f.bytes);
    final bad = [
      'https://evil.example/contact/i/#$enc',
      'https://mie-geung.github.io.evil.example/contact/i/#$enc',
      'https://evil@mie-geung.github.io/contact/i/#$enc',
      'http://mie-geung.github.io/contact/i/#$enc',
      'https://mie-geung.github.io/other/i/#$enc',
      'https://mie-geung.github.io/contact/i#$enc',
      'https://mie-geung.github.io/contact/i/?c=$enc',
      'https://mie-geung.github.io:444/contact/i/#$enc',
      'https://MIE-GEUNG.github.io/contact/i/#$enc',
      'miecontact://x?c=$enc',
      'miecontact://i?d=$enc',
      'miecontact://i?c=$enc&x=1',
      'miecontact://i?c=$enc=',
      'intent://i?c=$enc#Intent;scheme=miecontact;end',
      'javascript:alert(1)',
      ' miecontact://i?c=$enc',
      'miecontact://i?c=',
      'miecontact://i?c=${enc.substring(0, 100)}',
      'miecontact://i?c=$enc${'A' * 200}',
      '',
    ];
    for (final text in bad) {
      expect(cardBytesFromAddress(text, testWebBase), isNull, reason: text);
    }
    // 600글자 넘으면 읽지 않음.
    expect(
      cardBytesFromAddress('miecontact://i?c=${'A' * 600}', testWebBase),
      isNull,
    );
    // 웹 주소 설정이 https 가 아니면 쓰지 않는다.
    expect(() => cardWebLink(f.bytes, 'http://x.example'), throwsArgumentError);
  });
}
