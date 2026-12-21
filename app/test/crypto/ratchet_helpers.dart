// ratchet 테스트용: X3DH 로 두 쪽 상태를 만든다.

import 'dart:typed_data';

import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:contact/src/crypto/x3dh.dart';

/// 메시지 하나(헤더 + 암호문).
class Msg {
  Msg(this.header, this.ct, this.pt);

  final RatchetHeader header;
  final Uint8List ct;
  final List<int> pt;
}

/// 한 쪽(상태를 들고 있음).
class Party {
  Party(this.state, this.ad);

  RatchetState state;
  final Uint8List ad;

  Future<Msg> send(List<int> pt, int now) async {
    final r = await ratchetEncrypt(state, pt, ad, now);
    state = r.state;
    return Msg(r.header, r.ciphertext, pt);
  }

  Future<List<int>> receive(Msg m, int now) async {
    final r = await ratchetDecrypt(state, m.header, m.ct, ad, now);
    state = r.state;
    return r.plaintext;
  }
}

/// (Alice = 시작자 I, Bob = 응답자 R).
Future<(Party, Party)> makePair() async {
  final alice = await IdentityKeys.generate();
  final bob = await IdentityKeys.generate();
  final opk = await x25519NewKeyPair();
  final init = await x3dhInitiate(
    me: alice,
    responderSignPub: bob.public.signPub,
    responderDhPub: bob.public.dhPub,
    responderOpkPub: opk.publicKey,
  );
  final resp = await x3dhRespond(
    me: bob,
    opk: opk,
    initiatorSignPub: alice.public.signPub,
    initiatorDhPub: alice.public.dhPub,
    ekPub: init.ekPub,
  );
  final a = await ratchetInitInitiator(
    sk: init.secret.sk,
    responderOpkPub: opk.publicKey,
  );
  final b = ratchetInitResponder(sk: resp.sk, opk: opk);
  return (Party(a, init.secret.ad), Party(b, resp.ad));
}

/// 숫자로 만든 평문.
List<int> ptOf(int i) => [i & 0xFF, (i >> 8) & 0xFF, 0x42];
