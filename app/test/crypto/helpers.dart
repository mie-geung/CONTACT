// 암호 테스트가 함께 쓰는 도우미.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';

/// 16진수 → 바이트.
Uint8List hex(String s) {
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// 바이트 → 16진수.
String toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// 시험 벡터 JSON 읽기(flutter test 는 app/ 에서 돈다).
Map<String, dynamic> loadVectors(String name) =>
    jsonDecode(File('test/crypto/vectors/$name').readAsStringSync())
        as Map<String, dynamic>;

/// X25519 작은 부분군 점(결과가 0이 되는 공개 열쇠). Go x/crypto curve25519 테스트와 같은 목록.
final List<Uint8List> lowOrderPoints = [
  hex('0000000000000000000000000000000000000000000000000000000000000000'),
  hex('0100000000000000000000000000000000000000000000000000000000000000'),
  hex('e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800'),
  hex('5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157'),
  hex('ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
  hex('eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f'),
];

/// 테스트용 웹 주소.
const String testWebBase = 'https://mie-geung.github.io/contact';

/// 기준 시각(ms).
const int t0 = 1766300000000;

/// 무작위 메시지 ID.
String newMsgId() => b64uEncode(randomBytes(16));

/// R 이 카드를 만들 때 필요한 것들.
class CardFixture {
  CardFixture(this.r, this.opk, this.opkId, this.card, this.bytes);

  final IdentityKeys r;
  final DhKeyPair opk;
  final Uint8List opkId;
  final ContactCard card;
  final Uint8List bytes;
}

/// R 의 카드를 만든다.
Future<CardFixture> makeCard({
  IdentityKeys? r,
  String name = '민지',
  int ttl = 86400,
  CardKind kind = CardKind.qr,
}) async {
  final me = r ?? await IdentityKeys.generate();
  final opk = await x25519NewKeyPair();
  final opkId = randomBytes(16);
  final bytes = await buildCard(
    me: me,
    kind: kind,
    opkId: opkId,
    opkPub: opk.publicKey,
    token: newDeliveryToken(),
    ttl: ttl,
    issuedMs: t0,
    name: name,
  );
  return CardFixture(me, opk, opkId, await parseCard(bytes), bytes);
}

/// hello payload.
HelloPayload hello({int ttl = 86400, String name = '지수'}) => HelloPayload(
  id: newMsgId(),
  at: t0,
  ttl: ttl,
  name: name,
  token: b64uEncode(randomBytes(32)),
);

/// text payload.
TextPayload text(String body, {int ttl = 86400}) =>
    TextPayload(id: newMsgId(), at: t0, ttl: ttl, ep: 0, body: body);
