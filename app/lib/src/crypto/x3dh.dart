// X3DH 식 시작 (PROTOCOL 6.2).
//
// I(시작자)가 카드를 읽고 새 임시 열쇠 EK 를 만든다.
//   DH1 = X25519(I.dh_priv, R.opk_pub)
//   DH2 = X25519(EK.priv,   R.dh_pub)
//   DH3 = X25519(EK.priv,   R.opk_pub)
//   SK  = HKDF(ikm = 0xFF×32 || DH1 || DH2 || DH3, salt = 0x00×32, info = "CONTACT-v1 X3DH", L = 32)
//   AD  = "CONTACT-v1" || I.sign_pub || I.dh_pub || R.sign_pub || R.dh_pub   (138바이트)
// R 은 같은 값을 자기 열쇠로 계산한다.
//
// 모든 X25519 결과는 0 검사를 거친다(작은 부분군 점 거부, 6.1).
// 계산이 끝나면 EK.priv, DH1~3, ikm 을 지운다(최선 노력).
//
// hello 서명(7장): Ed25519(sender_sign_priv,
//   "CONTACT-v1-hello" || R.sign_pub || sender_dh_pub || ek_pub || opk_id)

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'identity.dart';
import 'primitives.dart';

/// 세션 AD 앞머리.
final Uint8List sessionAdPrefix = ascii.encode('CONTACT-v1');

/// AD 길이(10 + 32×4).
const int sessionAdLength = 138;

final Uint8List _x3dhInfo = ascii.encode('CONTACT-v1 X3DH');
final Uint8List _helloContext = ascii.encode('CONTACT-v1-hello');

/// X3DH 결과: 공유 비밀 SK 와 세션 AD.
final class X3dhSecret {
  X3dhSecret._(this.sk, List<int> ad)
    : ad = Uint8List.fromList(ad).asUnmodifiableView();

  /// 공유 비밀 32바이트(ratchet 첫 루트 열쇠).
  final SecretBytes sk;

  /// 세션 AD 138바이트.
  final Uint8List ad;

  @override
  String toString() => 'X3dhSecret(…)';
}

/// I 쪽 결과: SK·AD 와 보낼 EK 공개 열쇠.
final class X3dhInitiation {
  X3dhInitiation._(this.secret, List<int> ekPub)
    : ekPub = Uint8List.fromList(ekPub).asUnmodifiableView();

  final X3dhSecret secret;

  /// 임시 열쇠 EK 의 공개 열쇠(봉투 inner 의 `ek_pub`).
  final Uint8List ekPub;
}

/// AD = "CONTACT-v1" || I.sign_pub || I.dh_pub || R.sign_pub || R.dh_pub.
Uint8List sessionAd({
  required List<int> initiatorSignPub,
  required List<int> initiatorDhPub,
  required List<int> responderSignPub,
  required List<int> responderDhPub,
}) {
  for (final k in [
    initiatorSignPub,
    initiatorDhPub,
    responderSignPub,
    responderDhPub,
  ]) {
    if (k.length != 32) throw const CryptoFailure('bad_key');
  }
  return concatBytes([
    sessionAdPrefix,
    initiatorSignPub,
    initiatorDhPub,
    responderSignPub,
    responderDhPub,
  ]);
}

Future<SecretBytes> _deriveSk(
  SecretBytes dh1,
  SecretBytes dh2,
  SecretBytes dh3,
) async {
  final ikm = concatBytes([
    List<int>.filled(32, 0xFF),
    dh1.bytes,
    dh2.bytes,
    dh3.bytes,
  ]);
  try {
    return await hkdfSha256(
      ikm: ikm,
      salt: Uint8List(32),
      info: _x3dhInfo,
      length: 32,
    );
  } finally {
    wipe(ikm);
    dh1.destroy();
    dh2.destroy();
    dh3.destroy();
  }
}

/// I 쪽 계산. [responderOpkPub]·[responderDhPub] 는 카드에서 온 값(작은 부분군 점이면
/// [CryptoFailure]('zero_dh')). 임시 열쇠 EK 는 늘 새로 만든다.
Future<X3dhInitiation> x3dhInitiate({
  required IdentityKeys me,
  required List<int> responderSignPub,
  required List<int> responderDhPub,
  required List<int> responderOpkPub,
}) async {
  final ek = await x25519NewKeyPair();
  try {
    return await _initiate(
      me: me,
      responderSignPub: responderSignPub,
      responderDhPub: responderDhPub,
      responderOpkPub: responderOpkPub,
      ek: ek,
    );
  } finally {
    ek.destroy();
  }
}

/// 테스트 전용: EK 를 바깥에서 넣어 결과를 고정한다(시험 벡터·대조용). 앱 코드(lib/)에서
/// 부르면 EK 가 재사용되므로 쓰지 않는다(분석기 경고 + 테스트
/// `test_only_crypto_apis_not_used_in_lib` 가 지킨다).
@visibleForTesting
Future<X3dhInitiation> x3dhInitiateWithEphemeralForTesting({
  required IdentityKeys me,
  required List<int> responderSignPub,
  required List<int> responderDhPub,
  required List<int> responderOpkPub,
  required DhKeyPair ephemeral,
}) async {
  final ek = ephemeral.copy();
  try {
    return await _initiate(
      me: me,
      responderSignPub: responderSignPub,
      responderDhPub: responderDhPub,
      responderOpkPub: responderOpkPub,
      ek: ek,
    );
  } finally {
    ek.destroy();
  }
}

Future<X3dhInitiation> _initiate({
  required IdentityKeys me,
  required List<int> responderSignPub,
  required List<int> responderDhPub,
  required List<int> responderOpkPub,
  required DhKeyPair ek,
}) async {
  // 중간 비밀(DH1~3)은 만든 순서대로 모아 두고, 성공·실패 모두 마지막에 지운다.
  final temps = <SecretBytes>[];
  try {
    final dh1 = await x25519(me.dh.privateKey, responderOpkPub);
    temps.add(dh1);
    final dh2 = await x25519(ek.privateKey, responderDhPub);
    temps.add(dh2);
    final dh3 = await x25519(ek.privateKey, responderOpkPub);
    temps.add(dh3);
    final sk = await _deriveSk(dh1, dh2, dh3);
    final ad = sessionAd(
      initiatorSignPub: me.public.signPub,
      initiatorDhPub: me.public.dhPub,
      responderSignPub: responderSignPub,
      responderDhPub: responderDhPub,
    );
    return X3dhInitiation._(X3dhSecret._(sk, ad), ek.publicKey);
  } finally {
    for (final t in temps) {
      t.destroy();
    }
  }
}

/// R 쪽 계산. [opk] 는 카드에 넣었던 1회용 열쇠쌍. [initiatorDhPub]·[ekPub] 이 작은 부분군
/// 점이면 [CryptoFailure]('zero_dh').
Future<X3dhSecret> x3dhRespond({
  required IdentityKeys me,
  required DhKeyPair opk,
  required List<int> initiatorSignPub,
  required List<int> initiatorDhPub,
  required List<int> ekPub,
}) async {
  final temps = <SecretBytes>[];
  try {
    final dh1 = await x25519(opk.privateKey, initiatorDhPub);
    temps.add(dh1);
    final dh2 = await x25519(me.dh.privateKey, ekPub);
    temps.add(dh2);
    final dh3 = await x25519(opk.privateKey, ekPub);
    temps.add(dh3);
    final sk = await _deriveSk(dh1, dh2, dh3);
    final ad = sessionAd(
      initiatorSignPub: initiatorSignPub,
      initiatorDhPub: initiatorDhPub,
      responderSignPub: me.public.signPub,
      responderDhPub: me.public.dhPub,
    );
    return X3dhSecret._(sk, ad);
  } finally {
    for (final t in temps) {
      t.destroy();
    }
  }
}

Uint8List _helloMessage({
  required List<int> responderSignPub,
  required List<int> senderDhPub,
  required List<int> ekPub,
  required List<int> opkId,
}) {
  if (responderSignPub.length != 32 ||
      senderDhPub.length != 32 ||
      ekPub.length != 32 ||
      opkId.length != 16) {
    throw const CryptoFailure('bad_key');
  }
  return concatBytes([
    _helloContext,
    responderSignPub,
    senderDhPub,
    ekPub,
    opkId,
  ]);
}

/// hello 서명 만들기(I 쪽, PROTOCOL 7장).
Future<Uint8List> signHello({
  required IdentityKeys me,
  required List<int> responderSignPub,
  required List<int> ekPub,
  required List<int> opkId,
}) {
  return ed25519Sign(
    me.sign,
    _helloMessage(
      responderSignPub: responderSignPub,
      senderDhPub: me.public.dhPub,
      ekPub: ekPub,
      opkId: opkId,
    ),
  );
}

/// hello 서명 검증(R 쪽). 틀리면 [CryptoFailure]('bad_signature').
Future<void> verifyHello({
  required List<int> senderSignPub,
  required List<int> responderSignPub,
  required List<int> senderDhPub,
  required List<int> ekPub,
  required List<int> opkId,
  required List<int> signature,
}) {
  return ed25519VerifyOrThrow(
    senderSignPub,
    _helloMessage(
      responderSignPub: responderSignPub,
      senderDhPub: senderDhPub,
      ekPub: ekPub,
      opkId: opkId,
    ),
    signature,
  );
}
